"""One-click local recap montage. Input is only the owner's imported audio and footage.
No generative music, network downloads or automatic scheduled renders."""

from pathlib import Path
from array import array
from datetime import date
import math, json, os, random, re, statistics, subprocess, tempfile, threading, time, sys
import momentum as m
import render_edit as redit
import edit_sound
import editorial_catalog
import motion_quality
import focus_quotes

RATE = 12000
HOP = 240
STEP = HOP / RATE
FPS = 30
LENGTH = 16.0
JOBS = {}
GUARD = threading.Lock()
RNG = random.SystemRandom()
DURATION_CACHE = {}


def audio_envelopes(path):
    # Analyze the user-provided recording, not its melody. Bass transients and full-band
    # energy identify moments in which rhythmic accents become stronger.
    raw = subprocess.check_output(
        [
            "ffmpeg",
            "-v",
            "error",
            "-nostdin",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            str(path),
            "-vn",
            "-t",
            "480",
            "-ac",
            "1",
            "-ar",
            str(RATE),
            "-f",
            "s16le",
            "-",
        ],
        timeout=35,
    )
    return pcm_envelopes(raw)


def pcm_envelopes(raw):
    # Lab-only acceleration; default behavior and the FFT path remain intact.
    if os.environ.get("MOMENTUM_LAB_BLOOD") == "1":
        try:
            from lab.envelope_bridge import try_envelopes
        except ImportError:
            pass  # Release packages do not ship the Lab helper.
        else:
            experimental = try_envelopes(raw)
            if experimental is not None:
                return experimental
    return python_pcm_envelopes(raw)


def python_pcm_envelopes(raw):
    pcm = array("h")
    pcm.frombytes(raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    bass = []
    wide = []
    low = 0.0
    for start in range(0, len(pcm) - HOP + 1, HOP):
        lo = hi = 0.0
        for value in pcm[start : start + HOP]:
            low += 0.074 * (value - low)
            lo += low * low
            hi += value * value
        bass.append(math.log1p(math.sqrt(lo / HOP)))
        wide.append(math.log1p(math.sqrt(hi / HOP)))
    onset = [0.0] * len(bass)
    for i in range(4, len(bass)):
        a = max(0, bass[i] - sum(bass[i - 4 : i]) / 4)
        b = max(0, wide[i] - sum(wide[i - 4 : i]) / 4)
        onset[i] = a * 0.70 + b * 0.30
    return bass, wide, onset


def prefix(values):
    out = [0.0]
    for v in values:
        out.append(out[-1] + v)
    return out


def mean(p, a, b):
    a = max(0, a)
    b = min(len(p) - 1, b)
    return (p[b] - p[a]) / max(1, b - a)


def find_moment(bass, wide, onset, previous=None):
    n = len(onset)
    duration = n * STEP
    if not wide or max(wide) < 1:
        raise ValueError("Аудиофайл не содержит слышимого сигнала.")
    length = min(LENGTH, duration - 0.3)
    if length < 10:
        raise ValueError("Трек должен быть длиннее 10 секунд.")
    lead = min(2.6, length * 0.22)
    lead_i = round(lead / STEP)
    min_i = lead_i + int(0.1 / STEP)
    max_i = n - round((length - lead) / STEP) - 3
    if max_i < min_i:
        raise ValueError("Не хватает звукового материала для монтажа.")
    bp, wp, op = map(prefix, (bass, wide, onset))
    bass_m = statistics.median(bass)
    wide_m = statistics.median(wide)
    # Candidates are not hardcoded timestamps. Rank the before/after energy increase,
    # strength of the pulse near the boundary and sustained post-transition intensity.
    candidates = []
    for i in range(min_i, max_i + 1, 8):
        pre = mean(bp, i - 120, i - 8)
        post = mean(bp, i, i + 185)
        pre_w = mean(wp, i - 120, i - 8)
        post_w = mean(wp, i, i + 185)
        jump = max(0, post - pre) * 2.1 + max(0, post_w - pre_w) * 1.5
        strength = max(0, post - bass_m) * 0.6 + max(0, post_w - wide_m) * 0.4
        accents = mean(op, i, i + 185)
        near = max(onset[max(0, i - 5) : i + 8], default=0)
        score = jump + strength + accents * 2.7 + near * 0.5
        candidates.append((score, i))
    if not candidates:
        raise ValueError("Не удалось найти пригодный участок аудио.")
    candidates.sort(reverse=True)
    top = []
    for score, i in candidates:
        if previous is not None and abs(i * STEP - previous) < 7:
            continue
        if all(abs(i - j) > round(6 / STEP) for _, j in top):
            top.append((score, i))
        if len(top) >= 4:
            break
    if not top:
        top = [candidates[0]]
    # Randomly rotate among strong, distinct candidates (not low-scoring quiet segments).
    threshold = top[0][0] * 0.78
    strong = [x for x in top if x[0] >= threshold]
    _, i = RNG.choice(strong or top)
    # Snap the transition to the nearest real transient.
    i = max(range(max(min_i, i - 6), min(max_i, i + 7) + 1), key=lambda j: onset[j])
    start = round((i * STEP - lead) * FPS) / FPS
    return max(0, start), length, i * STEP


def beat_cuts(onset, start, length, drop):
    n = len(onset)
    a = max(0, int(start / STEP))
    b = min(n, int((start + length) / STEP))
    segment = onset[a:b]
    if len(segment) < 200:
        raise ValueError("Не удалось проанализировать ритм.")
    # Rank candidate rhythmic periods by actual envelope autocorrelation.
    avg = sum(segment) / len(segment)
    centered = [x - avg for x in segment]
    energy = sum(x * x for x in centered)

    def corr(lag):
        return sum(
            centered[i] * centered[i - lag] for i in range(lag, len(centered))
        ) / max(1e-9, energy)

    # 75–165 BPM corresponds to 18–40 analysis frames.
    ranked = sorted([(corr(lag), lag) for lag in range(18, 42)], reverse=True)
    score, lag = ranked[0]
    period = lag * STEP
    if score < 0.055:
        # Weak periodicity (intro, irregular flow): cut on actual strong local accents.
        end = round(length * FPS)
        frames = [0, end]
        peaks = [
            i
            for i in range(a + 20, b - 20)
            if onset[i] > 0 and onset[i] == max(onset[i - 4 : i + 5])
        ]
        for i in sorted(peaks, key=lambda i: onset[i], reverse=True):
            f = round((i * STEP - start) * FPS)
            if all(abs(f - v) >= 15 for v in frames):
                frames.append(f)
            if len(frames) >= 20:
                break
        frames.sort()
        if len(frames) < 7:
            raise ValueError("Не удалось найти достаточно ритмических акцентов.")
        return frames, None, round(score, 3)
    # Fit phase to transients near the detected energetic transition.
    d = int(drop / STEP)
    phase = max(
        range(lag),
        key=lambda p: sum(
            segment[min(len(segment) - 1, k + p)]
            for k in range(0, len(segment) - lag, lag)
        ),
    )
    anchor = (a + phase) * STEP
    while anchor + period < drop:
        anchor += period
    # Accent-snapped cuts. The build-up has longer shots; after the drop use
    # a mix of one/two beats, not a random constant-duration slideshow.
    frames = [0]
    end = round(length * FPS)

    def snap(t):
        j = round(t / STEP)
        lo = max(a + 1, j - 4)
        hi = min(b - 1, j + 4)
        if lo > hi:
            return t
        k = max(range(lo, hi + 1), key=lambda q: onset[q] - 0.045 * abs(q - j))
        return k * STEP

    base = anchor
    while base - period >= start:
        base -= period
    t = base
    idx = 0
    while t < start + length - 0.42:
        if t >= start + 0.40:
            in_build = t < drop - 0.20
            if not in_build or idx % 2 == 0:
                frame = round((snap(t) - start) * FPS)
                if frame - frames[-1] >= 11 and end - frame >= 12:
                    frames.append(frame)
        t += period
        idx += 1
        if t > drop and idx % 4 == 0:
            t += period  # let some shots breathe
    drop_frame = round((drop - start) * FPS)
    if 12 < drop_frame < end - 12 and all(abs(drop_frame - v) >= 11 for v in frames):
        frames.append(drop_frame)
    frames = sorted(set(frames + [end]))
    # Avoid an edit with too many tiny cuts; retain stronger, clearly separated accents.
    while len(frames) > 22:
        choices = range(1, len(frames) - 1)
        remove = min(
            choices,
            key=lambda j: (
                onset[min(n - 1, max(0, round((start + frames[j] / FPS) / STEP)))]
                + (10 if abs(frames[j] - drop_frame) < 2 else 0)
            ),
        )
        frames.pop(remove)
    if len(frames) < 7:
        raise ValueError("Не удалось найти достаточно ритмических акцентов.")
    return frames, round(60 / period, 1), round(score, 3)


# Hand-reviewed stills: retain only luxury/city/POV imagery which supports the LARP aesthetic.
# Generic office parties, musicians, random faces, daytime sailboats and filler stay out of automatic edits.
STOCK_APPROVED = set(
    """29470443 32604112 36275653 37156486 7397244 10809162 11095144 17770573 29498801 29498823 29498826 29498827 32516192 34678429 34678716 36282645 4213090 4281149 5309379 5309381 5309394 6872069 6872087 6872095 10235325 11284796 11504707 11553331 11680323 12890562 17245278 19038332 19787809 29821232 30670827 30711463 31794713 33421810 34282158 37180740 4281279 4914011 5057528 6266255 6266423 6872081 7277163 8782861 8782912 8782951 8783001 9699836 9699837 9700464 9702207 11329290 11667737 11965317 12560234 12976045 12976047 17197593 30825550 34324889 36988214 6266426 9699500 11400591 29743154 31387522 32131896 32438232 34796768 37446305 37534781 38921923 29186857 30628325 3403227 35234123 4043975 28656839 29845200 30272609 31873241 31873242 33937357 35419038 36200422 36200425 36311947 36738315 36926081 37375907 41667143 7597882""".split()
)
LARP_CATEGORIES = {
    1: "detail",
    2: "detail",
    3: "city",
    4: "car",
    5: "car",
    6: "yacht",
    8: "car",
    9: "city",
    10: "city",
    11: "nightlife",
    12: "aircraft",
    13: "car",
    14: "car",
    15: "city",
    16: "car",
    17: "estate",
    18: "car",
    19: "detail",
    20: "car",
    21: "detail",
    22: "estate",
    23: "car",
    24: "car",
    25: "estate",
    26: "car",
    27: "detail",
    29: "car",
    30: "car",
    31: "car",
    32: "detail",
    33: "car",
    34: "street",
    35: "detail",
    37: "estate",
    38: "car",
    39: "nightlife",
    40: "city",
    41: "estate",
    42: "car",
    43: "nightlife",
    44: "car",
    45: "car",
    46: "car",
    47: "detail",
    48: "car",
}
STOCK_CATEGORY = {
    "9699500": "city",
    "6872081": "car",
    "30825550": "car",
    "6266255": "detail",
    "6266423": "detail",
    "29186857": "estate",
    "4281279": "car",
}


def stock_id(p):
    found = re.search(r"pexels_(\d+)-", p.name.lower())
    return found.group(1) if found else None


def larp_id(p):
    found = re.search(r"(?:^|-)larp-(\d+)(?:\.|-|$)", p.name.lower())
    return int(found.group(1)) if found else None


def shot_category(p):
    catalog = editorial_catalog.entries(m.DATA)
    if catalog is not None and p.name in catalog:
        return catalog[p.name]["category"]
    if "-fashion-" in p.name.lower():
        return "fashion"
    if "-nightdrive-" in p.name.lower():
        return "car"
    pov = re.search(
        r"-larppov-(car|detail|city|estate|yacht|nightlife|aircraft)-", p.name.lower()
    )
    if pov:
        return pov.group(1)
    lid = larp_id(p)
    if lid is not None:
        return LARP_CATEGORIES.get(lid, "detail")
    sid = stock_id(p)
    if sid in STOCK_CATEGORY:
        return STOCK_CATEGORY[sid]
    match = re.search(
        r"pexels_\d+-(city|car|yacht|aircraft|nightlife|detail|estate)-", p.name
    )
    if match:
        return match.group(1)
    n = p.name.lower()
    if re.search(r"ferrari|lambo|silver|meet_raw|engine|aventador|rolls|night_pov", n):
        return "car"
    if re.search(r"-la_|-rodeo|-dubai", n):
        return "city"
    if "-jet" in n:
        return "aircraft"
    if "-yacht" in n:
        return "yacht"
    return edit_sound.category(p) or "detail"


def tier(p):
    catalog = editorial_catalog.entries(m.DATA)
    if catalog is not None and p.name in catalog:
        return catalog[p.name]["tier"]
    if "-nightdrive-" in p.name.lower() or "-fashion-" in p.name.lower():
        return "raw"
    if larp_id(p) is not None or "-larppov-" in p.name.lower():
        return "larp"
    return "stock" if stock_id(p) else "raw"


def editorial_allowed(p):
    catalog = editorial_catalog.entries(m.DATA)
    if catalog is not None:
        return p.name in catalog
    if "-nightdrive-" in p.name.lower() or "-fashion-" in p.name.lower():
        return True
    sid = stock_id(p)
    return sid is None or (
        sid in STOCK_APPROVED
        and sid
        not in {
            "6266423",
            "11329290",
            "29743154",
            "4281279",
            "32201483",
            "3403227",
            "4043975",
        }
    )


MOTION_SOURCE_LIMIT = 32
MOTION_INSUFFICIENT = "Недостаточно динамичных исходников для выбранного ритма. Добавь видео с настоящим движением или выбери более короткий трек. Предыдущий эдит сохранён."


def _moving_pick(ranked, frame_count, intervals_for, validate=None):
    """Preserve ranked editorial preferences; commit only a decoded moving crop.
    Bounded lazy sampling leaves the library and rotation history untouched on failure."""
    seen = set()
    for p in ranked:
        if p in seen:
            continue
        if len(seen) >= MOTION_SOURCE_LIMIT:
            break
        seen.add(p)
        try:
            offset = motion_quality.moving_offset(
                p,
                intervals_for(p),
                frame_count,
                RNG,
                validate=(lambda off: validate(p, off)) if validate else None,
            )
        except (OSError, ValueError, TypeError):
            continue
        if offset is not None:
            return p, offset
    raise ValueError(MOTION_INSUFFICIENT)


def choose_footage(
    files, frames, last, recent=None, monochrome=None, render_probe=None
):
    catalog = editorial_catalog.entries(m.DATA)
    if catalog is not None:
        return choose_reviewed(
            files, frames, last, recent or [], catalog, monochrome, render_probe
        )
    durations = {}
    source_start = {}
    try:
        safe = json.loads((m.DATA / "editorial-ranges.json").read_text())
    except Exception:
        safe = {}
    try:
        records = json.loads((m.DATA / "footage-provenance.json").read_text())
        known = {r["file"]: float(r["duration"]) for r in records}
        groups = {r["file"]: r.get("source_group", r["file"]) for r in records}
        subjects = {r["file"]: r.get("subject", "group") for r in records}
    except Exception:
        known = {}
        groups = {}
        subjects = {}
    for path in files:
        if not editorial_allowed(path):
            continue
        try:
            st = path.stat()
            key = (str(path.resolve()), st.st_size, st.st_mtime_ns)
            if key not in DURATION_CACHE:
                DURATION_CACHE[key] = known.get(path.name) or redit.duration(path)
            d = DURATION_CACHE[key]
            if path.name in safe:
                lo, hi = safe[path.name]
                source_start[path] = max(0, lo)
                d = max(0, min(d, hi) - source_start[path])
            if math.isfinite(d) and d >= 0.32:
                durations[path] = d
        except Exception:
            continue
    needed = [(frames[i + 1] - frames[i]) / FPS for i in range(len(frames) - 1)]
    picks = [None] * len(needed)
    used = set()
    counts = {}
    tiers = {}
    recent = recent or []
    rank = {name: i for i, group in enumerate(recent) for name in group}
    last_groups = {groups.get(Path(v).name, Path(v).name) for v in last} | {
        groups.get(name, name) for name in (recent[-1] if recent else [])
    }
    used_groups = set()
    # Real free LARP pack is the backbone. Older raw POV footage complements it;
    # curated stock is atmosphere, not the main attraction. Relax only if a pool runs out.
    n = len(needed)
    native = edit_sound.native_audio_paths(m.DATA)
    night_count = 0
    native_count = 0
    night_target = min(3, max(1, round(n * 0.18)))
    fashion_target = min(3, max(1, round(n * 0.14)))
    fashion_count = 0
    fashion_subjects = set()
    quota = {
        "larp": math.ceil(n * 0.65),
        "raw": math.ceil(n * 0.20),
        "stock": max(1, n - math.ceil(n * 0.65) - math.ceil(n * 0.20)),
    }
    for i in sorted(range(n), key=lambda i: -needed[i]):
        eligible = [
            p for p, d in durations.items() if p not in used and d >= needed[i] + 0.07
        ]
        if not eligible:
            raise ValueError("Недостаточно подходящих уникальных LARP-исходников.")
        not_last = [
            p
            for p in eligible
            if p.name not in last
            and str(p.resolve()) not in last
            and (not recent or p.name not in recent[-1])
        ]
        pool = not_last if not_last else eligible
        remaining = {k: quota[k] - tiers.get(k, 0) for k in quota}
        want = max(remaining, key=lambda k: remaining[k])
        preferred = [p for p in pool if tier(p) == want]
        if preferred:
            pool = preferred
        else:
            alt = [p for p in pool if tier(p) != "stock"]
            if alt:
                pool = alt
        fresh = [p for p in pool if p.name not in rank]
        if fresh:
            pool = fresh
        else:
            least = min(rank.get(p.name, -1) for p in pool)
            pool = [p for p in pool if rank.get(p.name, -1) <= least + 1]
        # Keep fashion and night-drive mixed into the LARP/luxury backbone
        # rather than making an entire generic portrait or highway reel.
        base_pool = not_last or eligible

        def diverse(items):
            distinct = [
                p for p in items if groups.get(p.name, p.name) not in used_groups
            ]
            if distinct:
                items = distinct
            new_group = [
                p for p in items if groups.get(p.name, p.name) not in last_groups
            ]
            if new_group:
                items = new_group
            fresh_items = [p for p in items if p.name not in rank]
            return fresh_items or items

        drive = (
            diverse([p for p in base_pool if "-nightdrive-" in p.name.lower()])
            if night_count < night_target
            else []
        )
        fashion = (
            diverse([p for p in base_pool if "-fashion-" in p.name.lower()])
            if fashion_count < fashion_target
            else []
        )
        if fashion:
            opposite = [
                p
                for p in fashion
                if subjects.get(p.name) in {"male", "female"} - fashion_subjects
            ]
            if opposite:
                fashion = opposite
        if drive and native_count < 2:
            with_audio = [p for p in drive if p.name in native]
            if with_audio:
                drive = with_audio
        if i != 0 and fashion and (i % 3 == 2 or not drive):
            pool = fashion
        elif i != 0 and drive:
            pool = drive
        elif i != 0 and fashion:
            pool = fashion
        else:
            regular = [
                p
                for p in pool
                if "-nightdrive-" not in p.name.lower()
                and "-fashion-" not in p.name.lower()
            ]
            if regular:
                pool = regular
        if i == 0:
            night = [p for p in pool if shot_category(p) == "city"]
            if night:
                pool = night
        neighbors = {
            shot_category(picks[j][0])
            for j in (i - 1, i + 1)
            if 0 <= j < n and picks[j]
        }
        nonrepeat = [p for p in pool if shot_category(p) not in neighbors]
        if nonrepeat:
            pool = nonrepeat
        least = min(counts.get(shot_category(p), 0) for p in pool)
        varied = [p for p in pool if counts.get(shot_category(p), 0) <= least + 1]
        ranked = []
        for group in (varied or pool, pool, base_pool, eligible):
            group = list(group)
            RNG.shuffle(group)
            ranked.extend(group)
        frame_count = frames[i + 1] - frames[i]
        p, offset = _moving_pick(
            ranked,
            frame_count,
            lambda x: source_intervals(
                m.DATA, x, source_start.get(x, 0) + durations[x]
            ),
            (lambda path, off: render_probe(i, path, off)) if render_probe else None,
        )
        cat = shot_category(p)
        counts[cat] = counts.get(cat, 0) + 1
        tiers[tier(p)] = tiers.get(tier(p), 0) + 1
        picks[i] = (p, offset)
        used.add(p)
        night_count += int("-nightdrive-" in p.name.lower())
        native_count += int(p.name in native)
        used_groups.add(groups.get(p.name, p.name))
        if "-fashion-" in p.name.lower():
            fashion_count += 1
            fashion_subjects.add(subjects.get(p.name, "group"))
    return picks


def rotation_history(data, theme="recap"):
    """Read only the chosen theme's actual completed edits and ledger.
    Old untyped manifests belong to recap, preserving its existing rotation."""
    data = Path(data)
    recent = []
    try:
        paths = sorted(
            (data / "edit-manifests").glob("*.json"),
            key=lambda p: p.stat().st_mtime,
            reverse=True,
        )
        for path in paths:
            try:
                doc = json.loads(path.read_text())
                if doc.get("theme", "recap") != theme:
                    continue
                recent.append([Path(str(x["file"])).name for x in doc["sources"]])
                if len(recent) >= 42:
                    break
            except (OSError, ValueError, KeyError, TypeError):
                continue
        recent.reverse()
    except OSError:
        pass
    try:
        name = "focus-render-ledger.json" if theme == "focus" else "render-ledger.json"
        ledger = json.loads((data / name).read_text())
        for entry in ledger.get("recent", []):
            names = [Path(str(x)).name for x in entry]
            if names and names not in recent:
                recent.append(names)
        last = [Path(str(x)).name for x in ledger.get("last", [])]
        if last and (not recent or set(last) != set(recent[-1])):
            recent.append(last)
    except (OSError, ValueError, TypeError):
        pass
    return set(recent[-1] if recent else []), recent[-40:]


def save_rotation(data, picks, recent, theme="recap"):
    name = "focus-render-ledger.json" if theme == "focus" else "render-ledger.json"
    ledger = Path(data) / name
    stage = ledger.with_suffix(".tmp")
    names = [p.name for p, _ in picks]
    stage.write_text(
        json.dumps(
            {
                "last": [str(p.resolve()) for p, _ in picks],
                "recent": (recent + [names])[-40:],
            },
            indent=2,
        )
    )
    stage.replace(ledger)


def source_intervals(data, p, hi):
    try:
        safe = json.loads((Path(data) / "editorial-ranges.json").read_text())
    except Exception:
        safe = {}
    try:
        windows = json.loads((Path(data) / "shot-windows.json").read_text())
    except Exception:
        windows = {}
    lo, cap = safe.get(p.name, [0, hi])
    lo = max(0, float(lo))
    hi = min(hi, float(cap))
    return [
        (max(lo, float(a)), min(hi, float(b)))
        for a, b in windows.get(p.name, [[lo, hi]])
        if min(hi, float(b)) - max(lo, float(a)) >= 0.325
    ]


def choose_reviewed(
    files, frames, last, recent, catalog, monochrome=None, render_probe=None
):
    """Duration-aware fair rotation of real source groups, never rejected stock."""
    from collections import Counter

    try:
        safe = json.loads((m.DATA / "editorial-ranges.json").read_text())
    except Exception:
        safe = {}
    try:
        windows = json.loads((m.DATA / "shot-windows.json").read_text())
    except Exception:
        windows = {}
    try:
        metadata = {
            x["file"]: x
            for x in json.loads((m.DATA / "footage-provenance.json").read_text())
        }
    except Exception:
        metadata = {}
    native = edit_sound.native_audio_paths(m.DATA)
    available = {}
    for p in files:
        if p.name not in catalog:
            continue
        row = catalog[p.name]
        meta = metadata.get(p.name, {})
        if monochrome is False and row.get("native_mono"):
            continue
        try:
            k = (str(p.resolve()), p.stat().st_size, p.stat().st_mtime_ns)
            if k not in DURATION_CACHE:
                DURATION_CACHE[k] = float(meta.get("duration") or redit.duration(p))
            hi = DURATION_CACHE[k]
            lo = 0
            if p.name in safe:
                lo, cap = safe[p.name]
                lo = max(0, float(lo))
                hi = min(hi, float(cap))
            ints = [
                (max(lo, float(a)), min(hi, float(b)))
                for a, b in windows.get(p.name, [[lo, hi]])
                if min(hi, float(b)) - max(lo, float(a)) >= 0.325
            ]
            if ints:
                available[p] = (ints, row)
        except Exception:
            continue
    n = len(frames) - 1
    needed = [(frames[i + 1] - frames[i]) / FPS for i in range(n)]
    picks = [None] * n
    used = set()
    groups = set()
    counts = Counter()
    roles = Counter()
    hist = [[Path(str(v)).name for v in group] for group in recent[-40:]]
    last_names = {Path(str(v)).name for v in last}
    if last_names and (not hist or set(hist[-1]) != last_names):
        hist.append(list(last_names))
    # Rebuild most-recent age without resolving paths. Usage penalizes repetition across the whole rotation.
    age = {}
    group_age = {}
    file_freq = Counter()
    group_freq = Counter()
    for i, entry in enumerate(reversed(hist)):
        f = set(entry)
        gs = {catalog.get(name, {}).get("source_group", name) for name in f}
        file_freq.update(f)
        group_freq.update(gs)
        for name in f:
            age.setdefault(name, i)
        for group in gs:
            group_age.setdefault(group, i)
    # Restore the reference-led mix. Rotation is a tiebreaker between strong
    # scenes, not permission to promote every weak/unused stock shot.
    profile = {
        "car": 0.29,
        "roller": 0.22,
        "city": 0.14,
        "nightlife": 0.13,
        "fashion": 0.12,
        "detail": 0.06,
        "estate": 0.04,
    }
    if RNG.random() < 0.30:
        profile[RNG.choice(("aircraft", "yacht"))] = 0.045
    targets = {k: max(1, round(n * v)) for k, v in profile.items()}
    personal_target = max(2, round(n * 0.55))
    personal_used = 0
    native_used = 0
    stock_used = 0
    woman_group = "personal-reference:v15044gf0000dcfqhkvog65kli532afg.MP4"
    for i in sorted(range(n), key=lambda j: -needed[j]):
        choices = [
            p
            for p, (ints, row) in available.items()
            if p not in used and any(b - a >= needed[i] + 0.014 for a, b in ints)
        ]
        choices = [
            p for p in choices if available[p][1]["role"] != "pov" or roles["pov"] < 2
        ]
        # Actual source, not cut name. The frequently recurring girl has a strict
        # four-completed-edit cooldown; other fashion source groups wait two.
        choices = [
            p
            for p in choices
            if not (
                available[p][1]["source_group"] == woman_group
                and group_age.get(woman_group, 999) < 4
            )
            and not (
                available[p][1]["category"] == "fashion"
                and group_age.get(available[p][1]["source_group"], 999) < 2
            )
        ]
        if not choices:
            raise ValueError(MOTION_INSUFFICIENT)
        hard_choices = list(
            choices
        )  # uniqueness, POV cap and source cooldown are never bypassed
        # Never force an unrelated money or watch shot just to meet a quota.
        capped = [
            p
            for p in choices
            if (
                available[p][1]["category"] != "detail"
                or counts["detail"] < max(1, round(n * 0.08))
            )
            and (
                available[p][1]["category"] not in {"aircraft", "yacht"}
                or counts["aircraft"] + counts["yacht"] < 1
            )
            and (
                available[p][1]["tier"] != "stock"
                or stock_used < max(1, round(n * 0.12))
            )
        ]
        if capped:
            choices = capped
        distinct = [p for p in choices if available[p][1]["source_group"] not in groups]
        if distinct:
            choices = distinct
        fresh = [p for p in choices if age.get(p.name, 999) >= 1]
        if fresh:
            choices = fresh
        if i == 0:
            intro = [
                p
                for p in choices
                if available[p][1]["category"] in {"city", "roller", "car", "nightlife"}
                and available[p][1]["role"] != "pov"
            ]
            if intro:
                choices = intro
        neighbors = {
            available[picks[j][0]][1]["category"]
            for j in (i - 1, i + 1)
            if 0 <= j < n and picks[j]
        }

        def score(p):
            ints, row = available[p]
            category = row["category"]
            role = row["role"]
            group = row["source_group"]
            target = targets.get(category, 0)
            value = (
                3.0 * (target - counts[category]) / max(1, target) if target else -2.0
            )
            if counts[category] >= target and category in {
                "fashion",
                "estate",
                "aircraft",
                "yacht",
                "detail",
            }:
                value -= 3
            if counts["car"] + counts["roller"] >= round(n * 0.58) and category in {
                "car",
                "roller",
            }:
                value -= 1.6
            if category in neighbors:
                value -= 1.15
            if i == 0 and category in {"city", "roller", "car"}:
                value += 1.5
            # The old selection favored personal LARP and authentic street scenes.
            grade = row.get(
                "visual_grade", "signature" if row.get("debug_import") else "reserve"
            )
            value += 1.35 if grade == "signature" else -0.05
            value -= 1.05 * math.sqrt(file_freq[p.name]) + 0.38 * math.sqrt(
                group_freq[group]
            )
            if age.get(p.name, 999) < 3:
                value -= 0.72 * (3 - age[p.name])
            if group_age.get(group, 999) < 2:
                value -= 0.40
            if row["tier"] == "larp":
                value += 0.50
            if row.get("personal_reference") and personal_used < personal_target:
                value += 1.05
            if row.get("debug_import") and file_freq[p.name] == 0:
                value += 0.60
            if p.name in native and native_used < 2:
                value += 0.50
            if role == "pov":
                value -= 1.20
            if row["tier"] == "stock":
                value -= 0.65
            return value + RNG.uniform(0, 0.50)

        preferred = sorted(choices, key=score, reverse=True)
        preferred_set = set(preferred)
        ranked = preferred + sorted(
            (p for p in hard_choices if p not in preferred_set), key=score, reverse=True
        )
        p, offset = _moving_pick(
            ranked,
            frames[i + 1] - frames[i],
            lambda x: available[x][0],
            (lambda path, off: render_probe(i, path, off)) if render_probe else None,
        )
        ints, row = available[p]
        c = row["category"]
        role = row["role"]
        used.add(p)
        groups.add(row["source_group"])
        counts[c] += 1
        roles[role] += 1
        native_used += int(p.name in native)
        personal_used += int(bool(row.get("personal_reference")))
        stock_used += int(row["tier"] == "stock")
        picks[i] = (p, offset)
    return picks


def camera_styles(picks, mono, metadata, force=None):
    """Treat the analog camera as an occasional deliberate accent, not an overlay on everything."""
    rows = {r.get("file"): r for r in metadata}
    styles = {}
    eligible = [
        i
        for i, (p, _) in enumerate(picks)
        if rows.get(p.name, {}).get("camera_fit") is True
    ]
    if eligible and (force or RNG.random() < 0.78):
        i = RNG.choice(eligible)
        styles[i] = force or (
            "cctv"
            if mono
            else RNG.choice(("green-nightvision", "green-nightvision", "cctv"))
        )
    return styles


def video_transform(monochrome, style=None):
    base = "scale=1024:576:force_original_aspect_ratio=increase,crop=1024:576,setsar=1,fps=30"
    if style in {"green-nightvision", "cctv"}:
        # Keep a continuous full 16:9 image. Low-resolution sensor texture,
        # luminance response, restrained scanlines and light phosphor green.
        base += ",scale=640:360:flags=area,scale=1024:576:flags=bilinear,hue=s=0,eq=contrast=1.20:brightness=0.025:gamma=1.08,noise=alls=6:allf=t+u,drawgrid=w=1024:h=4:t=1:c=black@0.10"
        if style == "green-nightvision" and not monochrome:
            base += ",format=rgb24,colorchannelmixer=rr=.29:rg=.11:rb=.04:gr=.24:gg=.64:gb=.10:br=.06:bg=.22:bb=.12,format=yuv420p"
        return base
    return base + (",hue=s=0" if monochrome else "")


def analyze_track(track, path, theme="recap"):
    py = m.ROOT / ".venv" / "bin" / "python"
    prev = m.config(
        ("focus_track_moment:" if theme == "focus" else "recap_track_moment:")
        + track["id"],
        "",
    )
    if py.is_file():
        try:
            result = subprocess.check_output(
                [
                    str(py),
                    str(m.ROOT / "beat_analysis.py"),
                    str(path),
                    track["name"],
                    prev,
                ],
                timeout=45,
                text=True,
            )
            plan = json.loads(result)
            if "frames" in plan and len(plan["frames"]) >= 7:
                return plan
        except (ValueError, subprocess.SubprocessError, OSError):
            pass
    # Fallback still uses the original user's audio, never random cut timings.
    env = audio_envelopes(path)
    st, duration, drop = find_moment(*env, float(prev) if prev else None)
    frames, bpm, confidence = beat_cuts(env[2], st, duration, drop)
    nm = track["name"].casefold()
    hard = bool(bpm and bpm >= 110 and confidence > 0.10)
    mono = ("poison" in nm and ("rita" in nm or "zdot" in nm)) or (
        hard and "eyes on fire" not in nm
    )
    return {
        "start": st,
        "drop": drop,
        "frames": frames,
        "bpm": bpm,
        "confidence": confidence,
        "monochrome": mono,
        "style_reason": "rhythm fallback",
        "features": {},
        "activities": [],
    }


def update(job, **fields):
    with GUARD:
        if job in JOBS:
            JOBS[job].update(fields)


def status(id, theme=None):
    with GUARD:
        if (
            id not in JOBS
            or theme is not None
            and JOBS[id].get("theme", "recap") != theme
        ):
            raise ValueError("Генерация не найдена. Возможно, сервер был перезапущен.")
        return dict(JOBS[id])


def active_clip(day):
    return m.config("recap_active:" + day, "") or None


def _quote_key(day, clip_id):
    return "recap_clip_quote:" + day + ":" + clip_id


def _stored_quote(c, day, clip_id):
    row = c.execute(
        "SELECT value FROM config WHERE key=?", (_quote_key(day, clip_id),)
    ).fetchone()
    return row[0] if row and row[0] else None


def _assign_quote(c, day, clip_id, advance=False, legacy_offset=0):
    """Persist a phrase per day and video. Only a genuinely new edit advances it."""
    from daily_report import quote_for

    if existing := _stored_quote(c, day, clip_id):
        return existing
    key = "recap_quote_step:" + day
    row = c.execute("SELECT value FROM config WHERE key=?", (key,)).fetchone()
    step = int(row[0]) if row else 0
    if advance:
        previous = c.execute(
            "SELECT value FROM config WHERE key=?", ("recap_active:" + day,)
        ).fetchone()
        old_quote = (
            _stored_quote(c, day, previous[0]) if previous and previous[0] else None
        )
        old_quote = old_quote or quote_for(day, step)
        step += 1
        phrase = quote_for(day, step)
        if phrase == old_quote:
            step += 1
            phrase = quote_for(day, step)
        c.execute(
            "INSERT INTO config(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, str(step)),
        )
    else:
        # Legacy migration: capture the currently displayed phrase once, never
        # use changing task counts again after the first association.
        phrase = quote_for(day, step + int(legacy_offset))
    c.execute(
        "INSERT INTO config(key,value) VALUES(?,?) ON CONFLICT(key) DO NOTHING",
        (_quote_key(day, clip_id), phrase),
    )
    return _stored_quote(c, day, clip_id) or phrase


def report_with_quotes(snapshot, day=None):
    from daily_report import build_report

    r = build_report(snapshot, day)
    d = r["date"]
    r["active_clip_id"] = None
    if not r["reward_unlocked"] or not r["clips"]:
        return r
    with m.db() as c:
        c.execute("BEGIN IMMEDIATE")
        row = c.execute(
            "SELECT value FROM config WHERE key=?", ("recap_active:" + d,)
        ).fetchone()
        active = next(
            (x for x in r["clips"] if row and x["id"] == row[0]), r["clips"][0]
        )
        r["active_clip_id"] = active["id"]
        # For a legacy clip, preserve the pre-update phrase as seen today.
        r["quote"] = _assign_quote(
            c,
            d,
            active["id"],
            legacy_offset=r["done"] + r["session_count"] + r["captured"],
        )
        for clip in r["clips"]:
            q = _stored_quote(c, d, clip["id"])
            if q:
                clip["quote"] = q
    return r


def set_active(day, clip_id):
    day = date.fromisoformat(str(day)).isoformat()
    if day > m.today():
        raise ValueError("Нельзя выбрать фон будущего дня.")
    with m.db() as c:
        row = c.execute(
            "SELECT * FROM media WHERE id=? AND theme='recap'", (clip_id,)
        ).fetchone()
        if not row or not (m.DATA / "media" / row["path"]).is_file():
            raise ValueError("Видео не найдено в библиотеке итогов.")
        previous = c.execute(
            "SELECT value FROM config WHERE key=?", ("recap_active:" + day,)
        ).fetchone()
        phrase = _assign_quote(
            c, day, clip_id, advance=not previous or previous[0] != clip_id
        )
        c.execute(
            "INSERT INTO config(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            ("recap_active:" + day, clip_id),
        )
        result = dict(row)
        result["quote"] = phrase
        return result


def start(day, track_id=None):
    day = date.fromisoformat(str(day)).isoformat()
    if day > m.today():
        raise ValueError("Нельзя создать итоги будущего дня.")
    # An explicit selection never substitutes a different track, even after a queued job or failure.
    if track_id is not None and (not isinstance(track_id, str) or not track_id):
        raise ValueError("Выбери локальный аудиофайл из библиотеки.")
    with GUARD:
        for j in JOBS.values():
            if j["status"] == "running":
                if (
                    j.get("theme", "recap") == "recap"
                    and j["date"] == day
                    and j.get("requested_track_id") == track_id
                ):
                    return dict(j)
                raise ValueError("Уже создаётся эдит. Дождись его завершения.")
        tracks = _requested_tracks(track_id)
        if sum(1 for p in (m.DATA / "footage").iterdir() if p.is_file()) < 8:
            raise ValueError("Добавь больше исходников в библиотеку.")
        id = m.uid()
        j = {
            "id": id,
            "date": day,
            "theme": "recap",
            "status": "running",
            "progress": 0.0,
            "stage": "Анализирую выбранный трек"
            if track_id is not None
            else "Выбираю музыку",
            "clip": None,
            "track": tracks[0]["name"] if track_id is not None else None,
            "error": None,
            "requested_track_id": track_id,
        }
        JOBS[id] = j
        # Bound retained status records; completed media remains in the library.
        for key in list(JOBS)[:-30]:
            if JOBS[key]["status"] != "running":
                JOBS.pop(key, None)
    threading.Thread(
        target=worker,
        args=(id, day, track_id),
        daemon=True,
        name="momentum-recap-" + id,
    ).start()
    return dict(j)


def start_focus():
    """No reward gate. One asynchronous focus job shares the existing render
    lock, and duplicate clicks while it runs always return the same job."""
    day = m.today()
    with GUARD:
        for j in JOBS.values():
            if j["status"] == "running":
                if j.get("theme", "recap") == "focus":
                    return dict(j)
                raise ValueError(
                    "Сейчас создаётся эдит итогов дня. Дождись его завершения."
                )
        _requested_tracks()
        if sum(1 for p in (m.DATA / "footage").iterdir() if p.is_file()) < 8:
            raise ValueError("Добавь больше исходников в библиотеку.")
        quote_id, quote = focus_quotes.choose(
            m.config("focus_quote_history", "[]"), RNG
        )
        id = m.uid()
        j = {
            "id": id,
            "date": day,
            "theme": "focus",
            "status": "running",
            "progress": 0.0,
            "stage": "Выбираю музыку",
            "clip": None,
            "track": None,
            "error": None,
            "requested_track_id": None,
            "quote": quote,
            "quote_id": quote_id,
        }
        JOBS[id] = j
        for key in list(JOBS)[:-30]:
            if JOBS[key]["status"] != "running":
                JOBS.pop(key, None)
    threading.Thread(
        target=worker,
        args=(id, day, None, "focus"),
        daemon=True,
        name="momentum-focus-" + id,
    ).start()
    return dict(j)


def _tracks():
    with m.db() as c:
        rows = m.rows(
            c,
            "SELECT * FROM music_tracks WHERE kind='local' AND path IS NOT NULL AND archived_at IS NULL",
        )
    return [
        t
        for t in rows
        if re.fullmatch(r"[a-f0-9]{32}\.[a-z0-9]{1,8}", t["path"])
        and (m.DATA / "music" / t["path"]).is_file()
    ]


def _requested_tracks(track_id=None):
    tracks = _tracks()
    if track_id is not None:
        tracks = [t for t in tracks if t["id"] == track_id]
        if not tracks:
            raise ValueError(
                "Выбранный трек недоступен. Выбери локальный аудиофайл из библиотеки."
            )
    elif not tracks:
        raise ValueError("В библиотеке нет локальных аудиофайлов.")
    return tracks


def _ordered_tracks(track_id=None):
    tracks = _requested_tracks(track_id)
    if track_id is not None:
        return tracks
    previous = m.config("recap_last_track", "")
    fresh = [t for t in tracks if t["id"] != previous]
    RNG.shuffle(fresh)
    return fresh + [t for t in tracks if t["id"] == previous]


def _focus_ordered_tracks():
    tracks = _requested_tracks()
    previous = m.config("focus_last_track", "")
    fresh = [t for t in tracks if t["id"] != previous]
    RNG.shuffle(fresh)
    return fresh + [t for t in tracks if t["id"] == previous]


def video_frame_count(path):
    """Use structured metadata: ffprobe CSV may emit trailing side-data columns.
    An empty MP4 has no video stream and must be treated as zero frames, not int('')."""
    args = [
        "ffprobe",
        "-v",
        "error",
        "-protocol_whitelist",
        "file,pipe",
        "-format_whitelist",
        "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
        "-select_streams",
        "v:0",
    ]

    def probe(extra, field):
        data = json.loads(
            subprocess.check_output(
                [
                    *args,
                    *extra,
                    "-show_entries",
                    "stream=" + field,
                    "-of",
                    "json",
                    str(path),
                ],
                text=True,
                timeout=20,
            )
        )
        streams = data.get("streams", [])
        if not streams:
            return 0
        n = streams[0].get(field)
        return int(n) if str(n).isdigit() else None

    n = probe([], "nb_frames")
    return n if n is not None else (probe(["-count_frames"], "nb_read_frames") or 0)


def worker(job, day, track_id=None, theme="recap"):
    is_focus = theme == "focus"
    try:
        focus_job = status(job, "focus") if is_focus else None
        quote = focus_job["quote"] if is_focus else None
        quote_id = focus_job["quote_id"] if is_focus else None
        # Keep the existing previous edit active until the verified new one is ready.
        with redit.RENDER_LOCK:
            update(job, stage="Анализирую музыку", progress=0.06)
            ordered = _focus_ordered_tracks() if is_focus else _ordered_tracks(track_id)
            selected = None
            for track in ordered:
                try:
                    path = m.DATA / "music" / track["path"]
                    plan = (
                        analyze_track(track, path, "focus")
                        if is_focus
                        else analyze_track(track, path)
                    )
                    selected = (track, path, plan)
                    break
                except (ValueError, subprocess.SubprocessError, OSError):
                    continue
            if selected is None:
                if track_id is not None:
                    raise ValueError(
                        "Не удалось подобрать пригодный участок выбранного трека. Выбери другой аудиофайл."
                    )
                raise ValueError(
                    "Не удалось подобрать пригодный участок в локальных треках."
                )
            track, path, plan = selected
            start_at, drop, frames, bpm, confidence = (
                plan["start"],
                plan["drop"],
                plan["frames"],
                plan["bpm"],
                plan["confidence"],
            )
            update(job, track=track["name"], stage="Подбираю кадры", progress=0.16)
            files = [
                p
                for p in (m.DATA / "footage").iterdir()
                if p.is_file() and p.suffix.lower() in {".mp4", ".mov", ".webm", ".mkv"}
            ]
            last, recent = rotation_history(m.DATA, theme)
            mono = bool(plan["monochrome"])
            with tempfile.TemporaryDirectory(prefix="momentum-reroll-") as td:
                tmp = Path(td)
                parts = [tmp / f"{i:03}.mp4" for i in range(len(frames) - 1)]
                verified = {}

                def render_shot(i, p, at, target, style=None, flash=None):
                    frame_count = frames[i + 1] - frames[i]
                    transform = video_transform(mono, style)
                    if flash:
                        transform += f",fade=t=in:s=0:n={min(frame_count - 1, flash['frames'])}:color=white"
                    try:
                        redit.ff(
                            "-ss",
                            at,
                            "-protocol_whitelist",
                            "file,pipe",
                            "-format_whitelist",
                            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                            "-i",
                            p,
                            "-an",
                            "-vf",
                            transform,
                            "-frames:v",
                            frame_count,
                            "-c:v",
                            "libx264",
                            "-preset",
                            "fast",
                            "-crf",
                            20,
                            "-pix_fmt",
                            "yuv420p",
                            "-video_track_timescale",
                            90000,
                            target,
                        )
                        if video_frame_count(target) != frame_count:
                            return False
                        # Effects never count as proof of movement: only an actual
                        # pre-effect rendered picture can qualify the source.
                        return (
                            bool(style or flash)
                            or motion_quality.probe_window(
                                target, 0.0, frame_count
                            ).moving
                        )
                    except (subprocess.SubprocessError, OSError, ValueError):
                        return False

                def render_probe(i, p, at):
                    key = (p, at)
                    if verified.get(i) == key and parts[i].is_file():
                        return True
                    # The exact encoded crop (including monochrome) must pass
                    # before committing the source. If it fails, choose through
                    # the same approved editorial pool, not only the same file.
                    if not render_shot(i, p, at, parts[i]):
                        verified.pop(i, None)
                        return False
                    verified[i] = key
                    update(
                        job,
                        stage=f"Монтирую кадры · {len(verified)}/{len(parts)}",
                        progress=0.20 + 0.59 * len(verified) / len(parts),
                    )
                    return True

                picks = choose_footage(
                    files,
                    frames,
                    last,
                    recent,
                    monochrome=mono,
                    render_probe=render_probe,
                )
                if is_focus and last and {p.name for p, _ in picks} == last:
                    # A tiny library must not replay exactly the same montage.
                    remove = RNG.choice(list(last))
                    picks = choose_footage(
                        [p for p in files if p.name != remove],
                        frames,
                        last,
                        recent,
                        monochrome=mono,
                        render_probe=render_probe,
                    )
                    if {p.name for p, _ in picks} == last:
                        raise ValueError(
                            "Добавь разные движущиеся исходники, чтобы новый эдит отличался от предыдущего."
                        )
                try:
                    metadata = json.loads(
                        (m.DATA / "footage-provenance.json").read_text()
                    )
                except Exception:
                    metadata = []
                styles = camera_styles(picks, mono, metadata)
                update(job, style="Ч/Б" if mono else "Цвет", sound_count=0)
                for i, (p, offset) in enumerate(picks):
                    flash = plan.get("drop_flash")
                    flash = flash if flash and frames[i] == flash["frame"] else None
                    style = styles.get(i)
                    if flash or style:
                        # Keep the already verified natural crop if an optional
                        # effect fails; never replace it with a short or bad shot.
                        effect_target = tmp / f"effect-{i:03}.mp4"
                        if render_shot(i, p, offset, effect_target, style, flash):
                            effect_target.replace(parts[i])
                        else:
                            styles.pop(i, None)
                concat = tmp / "concat.txt"
                concat.write_text("".join(f"file '{p}'\n" for p in parts))
                output = tmp / "result.mp4"
                update(job, stage="Синхронизирую музыку", progress=0.84)
                # Build sound after video offsets are final, including any re-seek.
                effects = edit_sound.plan_original_audio(
                    picks, frames, plan.get("activities", []), m.DATA
                )
                update(job, sound_count=len(effects))
                inputs, graph = edit_sound.mix_args(
                    path, start_at, frames[-1] / FPS, effects
                )
                # Both variants are intentionally clean footage. A focus
                # phrase belongs to the client overlay, not the encoded pixels.
                redit.ff(
                    "-f",
                    "concat",
                    "-safe",
                    "0",
                    "-protocol_whitelist",
                    "file,pipe",
                    "-format_whitelist",
                    "concat,mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                    "-i",
                    concat,
                    *inputs,
                    "-filter_complex",
                    graph,
                    "-t",
                    frames[-1] / FPS,
                    "-map",
                    "0:v:0",
                    "-map",
                    "[mix]",
                    "-c:v",
                    "copy",
                    "-c:a",
                    "aac",
                    "-b:a",
                    "192k",
                    "-movflags",
                    "+faststart",
                    output,
                )
                meta = json.loads(
                    subprocess.check_output(
                        [
                            "ffprobe",
                            "-v",
                            "error",
                            "-protocol_whitelist",
                            "file,pipe",
                            "-format_whitelist",
                            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                            "-show_streams",
                            "-show_format",
                            "-of",
                            "json",
                            str(output),
                        ],
                        timeout=15,
                    )
                )
                vs = [x for x in meta["streams"] if x["codec_type"] == "video"]
                au = [x for x in meta["streams"] if x["codec_type"] == "audio"]
                if (
                    len(vs) != 1
                    or len(au) != 1
                    or [vs[0]["width"], vs[0]["height"]] != [1024, 576]
                    or video_frame_count(output) != frames[-1]
                    or abs(float(meta["format"]["duration"]) - frames[-1] / FPS) > 0.25
                ):
                    raise ValueError("Готовый эдит не прошёл проверку формата.")
                update(job, stage="Проверяю видео", progress=0.93)
                subprocess.run(
                    [
                        "ffmpeg",
                        "-v",
                        "error",
                        "-nostdin",
                        "-xerror",
                        "-protocol_whitelist",
                        "file,pipe",
                        "-format_whitelist",
                        "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                        "-i",
                        str(output),
                        "-f",
                        "null",
                        "-",
                    ],
                    check=True,
                    timeout=60,
                )
                name = (
                    ("Focus Edit · " if is_focus else "Daily Edit · ")
                    + day
                    + " · "
                    + m.now()[11:19].replace(":", "-")
                    + ".mp4"
                )
                # Commit the new clip and selected background together, only after decoding.
                staged = m.attach_bytes(output.read_bytes(), name, "video/mp4", "media")
                clip = {
                    "id": m.uid(),
                    "name": staged["attachment_name"],
                    "path": staged["attachment"],
                    "theme": theme,
                    "created": m.now(),
                }
            manifest = {
                "clip": clip["id"],
                "theme": theme,
                "track": track["id"],
                "start": start_at,
                "drop_candidate": drop,
                "bpm_estimate": bpm,
                "rhythm_confidence": confidence,
                "frames": frames,
                "sources": [
                    {
                        "file": p.name,
                        "offset": o,
                        "editorial_tier": tier(p),
                        "camera_style": styles.get(i, "natural"),
                        "motion": {
                            "verified": motion_quality.probe_window(
                                p, o, frames[i + 1] - frames[i]
                            ).moving,
                            "longest_hold_frames": motion_quality.probe_window(
                                p, o, frames[i + 1] - frames[i]
                            ).longest_hold,
                        },
                    }
                    for i, (p, o) in enumerate(picks)
                ],
                "monochrome": mono,
                "style_reason": plan.get("style_reason"),
                "music_features": plan.get("features", {}),
                "beat_times": plan.get("beat_times", []),
                "cut_events": plan.get("cut_events", []),
                "drop_flash": plan.get("drop_flash"),
                "sound_effects": [{**e, "path": Path(e["path"]).name} for e in effects],
            }
            if is_focus:
                manifest.update(
                    quote=quote,
                    quote_id=quote_id,
                    caption_baked=False,
                    quote_overlay=True,
                )
            archive = m.DATA / "edit-manifests"
            manifest_file = archive / (clip["id"] + ".json")
            try:
                archive.mkdir(exist_ok=True)
                manifest_file.write_text(
                    json.dumps(manifest, ensure_ascii=False, indent=2)
                )
                with m.db() as c:
                    c.execute(
                        "INSERT INTO media VALUES(:id,:name,:path,:theme,:created)",
                        clip,
                    )
                    __import__("render_cache").mark(c, clip["id"])
                    if is_focus:
                        previous = c.execute(
                            "SELECT value FROM config WHERE key='focus_quote_history'"
                        ).fetchone()
                        quote_history = focus_quotes.next_history(
                            previous[0] if previous else "[]", quote_id
                        )
                        c.executemany(
                            "INSERT INTO config(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                            [
                                ("focus_last_track", track["id"]),
                                ("focus_track_moment:" + track["id"], str(drop)),
                                ("focus_quote_history", quote_history),
                            ],
                        )
                    else:
                        phrase = _assign_quote(c, day, clip["id"], advance=True)
                        c.executemany(
                            "INSERT INTO config(key,value) VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
                            [
                                ("recap_last_track", track["id"]),
                                ("recap_track_moment:" + track["id"], str(drop)),
                                ("recap_active:" + day, clip["id"]),
                            ],
                        )
            except Exception:
                (m.DATA / "media" / clip["path"]).unlink(missing_ok=True)
                manifest_file.unlink(missing_ok=True)
                raise
            try:
                save_rotation(m.DATA, picks, recent, theme)
            except OSError:
                pass  # a ready clip remains valid even when optional rotation metadata cannot be saved
            clip["temporary"] = True
            clip["quote"] = quote if is_focus else phrase
            try:
                __import__("render_cache").prune()
            except Exception:
                pass  # a failed cleanup cannot invalidate a successful edit
            update(job, status="complete", progress=1.0, stage="Готово", clip=clip)
    except ValueError as ex:
        update(job, status="failed", stage="Не удалось создать эдит", error=str(ex))
    except Exception:
        update(
            job,
            status="failed",
            stage="Не удалось создать эдит",
            error="Ошибка локального монтажа. Предыдущий эдит сохранён.",
        )
