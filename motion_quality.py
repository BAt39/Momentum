"""Conservative, crop-aware real-motion QC for Momentum video sources.

Analyze decoded picture data only, before any flash, CCTV noise, captions or other
effects. A fixed camera is not a failure: coherent localized subject movement
counts even when most of the picture is identical. Whole stills and long holds
from baked-in duplicate frames cannot pass just by having the right duration.
"""

from collections import OrderedDict
from dataclasses import dataclass
import math
from pathlib import Path
import subprocess
import threading
import sys
import importlib

_np = None


def _numpy():
    """Server runs system Python; reuse the matching local app venv, as the
    existing beat analyzer does, without installing anything at runtime.
    Lazy loading means ordinary server/Telegram routes do not need NumPy."""
    global _np
    if _np is not None:
        return _np
    try:
        _np = importlib.import_module("numpy")
    except ModuleNotFoundError as exc:
        if exc.name != "numpy":
            raise
        base = Path(__file__).resolve().parent
        local = (
            base
            / ".venv"
            / "lib"
            / f"python{sys.version_info.major}.{sys.version_info.minor}"
            / "site-packages"
        )
        if not (local / "numpy" / "__init__.py").is_file():
            raise RuntimeError(
                "В локальном окружении Momentum отсутствует анализатор движения."
            ) from exc
        # Append only this application-owned, matching-version environment.
        # Do not change interpreter resolution or fetch dependencies.
        if str(local) not in sys.path:
            sys.path.append(str(local))
        _np = importlib.import_module("numpy")
    return _np


FPS = 30
WIDTH, HEIGHT = 192, 108
FRAME_BYTES = WIDTH * HEIGHT * 3
# Exactly the same initial crop/fps contract as the edit render. The last scale
# is for analysis only (area sampling removes codec jitter and sensor speckles).
CROP = (
    "scale=1024:576:force_original_aspect_ratio=increase,crop=1024:576,setsar=1,fps=30"
)
PROBE_FILTER = CROP + f",scale={WIDTH}:{HEIGHT}:flags=area,format=rgb24"
CACHE_LIMIT = 2048
_cache = OrderedDict()
_lock = threading.RLock()


@dataclass(frozen=True)
class MotionReport:
    frames: int
    moving: bool
    events: tuple
    longest_hold: int
    reason: str


def _frame_change(first, last):
    """Meaningful local change rather than global average or camera movement.

    Adjacent changed pixels reject isolated codec artifacts. Coarse tile counts
    still see a small moving subject in a locked-off, mostly dark image.
    """
    np = _numpy()
    diff = np.max(np.abs(first.astype(np.int16) - last.astype(np.int16)), axis=-1)

    def coherent(mask):
        adj = np.zeros_like(mask)
        adj[1:] |= mask[:-1]
        adj[:-1] |= mask[1:]
        adj[:, 1:] |= mask[:, :-1]
        adj[:, :-1] |= mask[:, 1:]
        return mask & adj

    strong = coherent(diff >= 6)
    mild = coherent(diff >= 4)
    # 9x12 rectangular tiles, each 12px high/16px wide.
    st = strong.reshape(9, 12, 12, 16).sum(axis=(1, 3))
    mt = mild.reshape(9, 12, 12, 16).sum(axis=(1, 3))
    avg = diff.reshape(9, 12, 12, 16).mean(axis=(1, 3))
    return bool(np.any((st >= 6) & (avg >= 0.75)) or np.any((mt >= 18) & (avg >= 0.60)))


def inspect_frames(frames):
    np = _numpy()
    n = len(frames)
    if n < 3:
        return MotionReport(n, False, (), max(0, n - 1), "insufficient decoded frames")
    if frames.shape[1:] != (HEIGHT, WIDTH, 3):
        raise ValueError("Unexpected motion probe dimensions")
    # Compare against a retained anchor, not just immediate neighbors. Slow
    # deliberate movement accumulates until detectable; low frame-rate footage
    # can repeat a few frames without falsely becoming a slideshow.
    ids = []
    anchor = 0
    for i in range(1, n):
        if _frame_change(frames[anchor], frames[i]):
            ids.append(i)
            anchor = i
    boundaries = [0] + ids + [n - 1]
    gaps = [b - a for a, b in zip(boundaries, boundaries[1:])]
    hold = max(gaps)
    if not ids:
        return MotionReport(n, False, (), hold, "no coherent motion")
    # A true low-FPS sequence has regular updates, unlike a single frozen tail
    # after movement. Up to 0.37s between evidenced changes is ordinary. Permit
    # longer regular low-FPS cadence (at least three actual updates) rather
    # than rejecting a legitimate static-camera subject.
    cadence = float(np.median(np.diff(ids))) if len(ids) >= 3 else 3.0
    limit = max(12, min(20, round(3 * cadence + 2)))
    if hold >= limit:
        return MotionReport(n, False, tuple(ids), hold, "long frozen hold")
    return MotionReport(n, True, tuple(ids), hold, "moving")


def decode_frames(path, start, frame_count):
    np = _numpy()
    if not math.isfinite(float(start)) or start < 0 or int(frame_count) < 1:
        raise ValueError("Invalid motion probe range")
    args = [
        "ffmpeg",
        "-v",
        "error",
        "-nostdin",
        "-threads",
        "2",
        "-ss",
        f"{float(start):.6f}",
        "-protocol_whitelist",
        "file,pipe",
        "-format_whitelist",
        "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
        "-i",
        str(path),
        "-map",
        "0:v:0",
        "-an",
        "-sn",
        "-dn",
        "-vf",
        PROBE_FILTER,
        "-frames:v",
        str(int(frame_count)),
        "-f",
        "rawvideo",
        "-pix_fmt",
        "rgb24",
        "-",
    ]
    raw = subprocess.check_output(args, stderr=subprocess.PIPE, timeout=18)
    if len(raw) % FRAME_BYTES:
        raise ValueError("Incomplete motion probe frame")
    return np.frombuffer(raw, dtype=np.uint8).reshape((-1, HEIGHT, WIDTH, 3))


def probe_window(path, start, frame_count):
    """Memoize bounded exact windows by actual local file identity, not filename."""
    p = Path(path)
    s = p.stat()
    start = float(f"{float(start):.6f}")
    n = int(frame_count)
    key = (str(p.resolve()), s.st_size, s.st_mtime_ns, start, n)
    with _lock:
        if key in _cache:
            _cache.move_to_end(key)
            return _cache[key]
    try:
        frames = decode_frames(p, start, n)
        result = (
            inspect_frames(frames)
            if len(frames) == n
            else MotionReport(len(frames), False, (), 0, "short decode")
        )
    except (subprocess.SubprocessError, OSError, ValueError):
        result = MotionReport(0, False, (), 0, "decode failed")
    with _lock:
        _cache[key] = result
        while len(_cache) > CACHE_LIMIT:
            _cache.popitem(last=False)
    return result


def moving_offset(
    path, intervals, frame_count, rng, *, preferred=None, exclude=None, validate=None
):
    """Try the chosen edit offset first, then other clean ranges on this source.
    Never change target shot length or invent movement by zooming a still.
    """
    seconds = frame_count / FPS
    fitting = [
        (max(0.0, float(a)), float(b))
        for a, b in intervals
        if math.isfinite(float(a))
        and math.isfinite(float(b))
        and b - max(0.0, a) >= seconds + 0.014
    ]
    if not fitting:
        return None
    shuffled = list(fitting)
    rng.shuffle(shuffled)
    proposals = []
    if preferred is not None and any(
        a <= preferred <= b - seconds - 0.006 for a, b in fitting
    ):
        proposals.append(float(preferred))
    # Sample actual randomly placed cuts first, then well-separated alternatives.
    for a, b in shuffled[:3]:
        room = max(0.0, b - a - seconds - 0.033)
        proposals.append(a + rng.uniform(0, room))
    for a, b in shuffled[:2]:
        room = max(0.0, b - a - seconds - 0.033)
        proposals.extend([a + room * 0.50, a, a + room])
    seen = set()
    if exclude is not None:
        seen.add(round(float(exclude), 6))
    rejected = 0
    for off in proposals:
        off = round(max(0, off), 6)
        if off in seen:
            continue
        seen.add(off)
        if probe_window(path, off, frame_count).moving:
            if validate is None or validate(off):
                return off
            rejected += 1
            # A source can pass the raw probe but fail the actual transformed
            # encode. Try distinct windows, then let the editorial selector
            # fall back to another approved source instead of stalling.
            if rejected >= 3:
                break
    return None


def approved_ranges(path, duration):
    """For a newly normalized imported clip only: retain actual motion ranges
    without deleting source or cutting a second copy. Mixed shots keep usable
    moving portions and the source file remains in the personal archive.
    """
    n = max(1, int(round(duration * FPS)))
    frames = decode_frames(path, 0.0, n)
    report = inspect_frames(frames)
    if report.moving:
        return [[0.0, min(float(duration), len(frames) / FPS)]]
    if not report.events:
        return []
    chunks = []
    start = report.events[0]
    last = start
    for i in report.events[1:]:
        if i - last >= 12:
            chunks.append((start, last))
            start = i
        last = i
    chunks.append((start, last))
    result = []
    for first, last in chunks:
        # Keep a few actual decoded frames around moving groups; do not extend
        # through a frozen leader/tail just to reach minimum duration.
        a = max(0, first - 3)
        b = min(len(frames), last + 4)
        if b - a < 10:
            continue
        r = inspect_frames(frames[a:b])
        if r.moving and b - a >= 10:
            result.append([round(a / FPS, 6), min(float(duration), round(b / FPS, 6))])
    return result
