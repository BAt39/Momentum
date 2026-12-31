"""Contextual non-musical foley layered onto user-provided music."""

from pathlib import Path
import math, random, re, wave, struct, subprocess, json, sys
from array import array

RNG = random.SystemRandom()


def scene_type(path):
    """Use explicit reviewed motion/camera relations, not generic object words.
    Ambiguous multi-shot sources stay silent; a parked Ferrari never gets a pass-by."""
    s = Path(path).stem.lower()
    ancient = re.search(r"-?larp-(\d+)(?:$|-)", s)
    if ancient:
        # Multi-shot social clips may jump from a car to a person; no foley unless
        # a separately audited, continuous shot is identified.
        return None
    if "-larppov-" in s:
        return {
            "car-pass": "pass",
            "car-cabin": "cabin",
            "car-rev": "rev",
            "city-jet": "jet",
            "city-sea": "sea",
        }.get(
            next(
                (
                    k
                    for k in (
                        "car-pass",
                        "car-cabin",
                        "car-rev",
                        "city-jet",
                        "city-sea",
                    )
                    if k in s
                ),
                "",
            )
        )
    stock = re.search(r"pexels_(\d+)-", s)
    if stock:
        id = stock.group(1)
        verified = {
            "36275653": "jet",
            "37156486": "jet",
            "7397244": "jet",
            "32604112": "jet-distant",
            "38149598": "jet-distant",
            "5309381": "pass",
            "5309394": "pass",
            "29498801": "pass",
            "17770573": "cabin",
            "41667143": "sea",
        }
        return verified.get(id)
    if re.search(r"(?:^|-)engine-rev$", s):
        return "rev"  # explicit local fixture / user-named scene
    if re.search(r"(?:^|-)meet_raw2$", s):
        return "pass"
    if re.search(r"(?:^|-)(?:la_drive|night_pov)$", s):
        return "cabin"
    if re.search(r"(?:^|-)car-driving-fast$", s):
        return "cabin"
    return None


def category(path):
    scene = scene_type(path)
    if scene in {"rev", "pass", "cabin"}:
        return "car"
    if scene in {"jet", "jet-distant"}:
        return "plane"
    if scene == "sea":
        return "sea"
    # Allow actual user-described filenames for classification/test, not random foley.
    s = Path(path).stem.lower()
    if re.search(r"airplane-taking-off|commercial-airplane-landing", s):
        return "plane"
    if re.search(r"luxury-sports-car-driving", s):
        return "car"
    return None


def best_slice(path, length):
    with wave.open(str(path), "rb") as w:
        rate = w.getframerate()
        channels = w.getnchannels()
        if w.getsampwidth() != 2:
            raise ValueError("unsupported foley format")
        pcm = array("h")
        pcm.frombytes(w.readframes(w.getnframes()))
    step = round(rate * 0.10) * channels
    count = round(length * rate) * channels
    if len(pcm) < count:
        return 0, max(1, max(abs(i) for i in pcm))
    squares = []
    for i in range(0, len(pcm), step):
        ch = pcm[i : i + step]
        squares.append(sum(v * v for v in ch) / max(1, len(ch)))
    window = max(1, math.ceil(count / step))
    best = max(
        range(max(1, len(squares) - window + 1)),
        key=lambda i: sum(squares[i : i + window]),
    )
    offset = min(best * step, len(pcm) - count)
    segment = pcm[offset : offset + count]
    return offset / (rate * channels), max(1, max(abs(i) for i in segment))


def plan_effects(picks, frames, activities, sfx_root):
    # Correct recording for the actual perspective. Generic propeller sound is retired.
    assets = {
        "rev": [sfx_root / "car-launch-a.wav", sfx_root / "car-rev-b.wav"],
        "pass": [sfx_root / "car-pass-real.wav", sfx_root / "car-rev-b.wav"],
        "cabin": [sfx_root / "car-cabin-bmw.wav"],
        "jet": [sfx_root / "plane-jet-lax.wav", sfx_root / "plane-jet-boeing.wav"],
        "jet-distant": [sfx_root / "plane-jet-lax.wav"],
        "sea": [sfx_root / "sea-waves.wav"],
    }
    possible = []
    qualified = []
    for i, (p, _) in enumerate(picks):
        scene = scene_type(p)
        seconds = (frames[i + 1] - frames[i]) / 30
        pool = [x for x in assets.get(scene, []) if x.is_file()]
        if not scene or not pool or seconds < 0.65:
            continue
        activity = (
            activities[i] if i < len(activities) else {"energy": 0.55, "density": 0.5}
        )
        score = (1 - activity.get("energy", 0.55)) * 0.7 + (
            1 - min(1, activity.get("density", 0.5))
        ) * 0.3
        if activity.get("energy", 0.5) > 0.94 and activity.get("density", 0.5) > 0.65:
            continue
        fg = scene in ("rev", "pass", "jet", "jet-distant")
        candidate = (
            score + (0.12 if fg else 0) + RNG.random() * 0.08,
            i,
            scene,
            seconds,
        )
        if fg and score >= 0.23:
            qualified.append(candidate)
        if RNG.random() > (0.87 if fg else 0.45) * (0.55 + 0.45 * score):
            continue
        possible.append(candidate)
    if not possible and qualified:
        possible = [max(qualified)]
    possible.sort(reverse=True)
    chosen = []
    used = set()
    for _, i, scene, seconds in possible:
        if len(chosen) >= 2 or any(abs(i - j["shot"]) <= 2 for j in chosen):
            continue
        cat = (
            "car"
            if scene in ("rev", "pass", "cabin")
            else "plane"
            if scene.startswith("jet")
            else "sea"
        )
        if cat in used:
            continue
        path = RNG.choice([p for p in assets[scene] if p.is_file()])
        length = min(seconds - 0.04, 2.1 if scene in ("jet", "jet-distant") else 1.65)
        if length < 0.60:
            continue
        try:
            offset, peak = best_slice(path, length)
        except Exception:
            continue
        target = {
            "rev": 0.59,
            "pass": 0.56,
            "jet": 0.58,
            "jet-distant": 0.32,
            "cabin": 0.20,
            "sea": 0.16,
        }[scene]
        gain = min(7.0, target * 32767 / peak)
        chosen.append(
            {
                "shot": i,
                "category": cat,
                "scene": scene,
                "path": str(path),
                "length": round(length, 3),
                "offset": round(offset, 3),
                "at": round(frames[i] / 30 + 0.015, 3),
                "gain": round(gain, 4),
            }
        )
        used.add(cat)
    return sorted(chosen, key=lambda j: j["at"])


def native_audio_paths(data):
    """Only auditable location sound; never infer music-free audio by filename."""
    try:
        rows = json.loads((Path(data) / "footage-provenance.json").read_text())
    except (OSError, ValueError):
        return set()
    return {
        r["file"]
        for r in rows
        if r.get("audio") == "original location sound"
        and r.get("audio_reviewed") is True
    }


def source_levels(path, offset, length):
    raw = subprocess.check_output(
        [
            "ffmpeg",
            "-v",
            "error",
            "-nostdin",
            "-ss",
            f"{offset:.6f}",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            str(path),
            "-map",
            "0:a:0",
            "-t",
            f"{length:.6f}",
            "-ac",
            "1",
            "-ar",
            "16000",
            "-f",
            "s16le",
            "-",
        ],
        stderr=subprocess.DEVNULL,
        timeout=12,
    )
    pcm = array("h")
    pcm.frombytes(raw)
    if sys.byteorder != "little":
        pcm.byteswap()
    if len(pcm) < 16000 * length * 0.8:
        return None
    peak = max(abs(v) for v in pcm) / 32768
    rms = math.sqrt(sum(v * v for v in pcm) / len(pcm)) / 32768
    if rms < 0.004 or peak < 0.015:
        return None
    return peak, rms


def plan_original_audio(picks, frames, activities, data):
    allowed = native_audio_paths(data)
    possible = []
    for i, (p, offset) in enumerate(picks):
        if p.name not in allowed:
            continue
        length = (frames[i + 1] - frames[i]) / 30
        if length < 0.45:
            continue
        act = activities[i] if i < len(activities) else {}
        energy = act.get("energy", 0.55)
        density = act.get("density", 0.5)
        if energy > 0.95 and density > 0.7:
            continue
        try:
            levels = source_levels(p, offset, length)
        except (OSError, subprocess.SubprocessError):
            continue
        if not levels:
            continue
        peak, rms = levels
        score = (
            1
            - 0.65 * energy
            - 0.35 * density
            + 0.14 * min(1, rms / 0.13)
            + RNG.random() * 0.06
        )
        gain = min(4.0, 0.13 / rms, 0.54 / peak)
        possible.append(
            (
                score,
                {
                    "shot": i,
                    "category": "car",
                    "scene": "original",
                    "source_audio": True,
                    "path": str(p),
                    "length": length,
                    "offset": offset,
                    "at": frames[i] / 30,
                    "gain": round(gain, 4),
                },
            )
        )
    chosen = []
    for _, effect in sorted(possible, key=lambda x: x[0], reverse=True):
        if len(chosen) >= 3:
            break
        if any(abs(effect["shot"] - x["shot"]) <= 1 for x in chosen):
            continue
        chosen.append(effect)
    return sorted(chosen, key=lambda j: j["at"])


def mix_args(path, start, duration, effects):
    """FFmpeg inputs/filters. Leave the user's music untouched except finite
    entrance/exit fades and gentle headroom for occasional effects."""
    args = [
        "-ss",
        f"{start:.6f}",
        "-protocol_whitelist",
        "file,pipe",
        "-format_whitelist",
        "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
        "-i",
        str(path),
    ]
    for e in effects:
        args += [
            "-ss",
            f"{e['offset']:.6f}",
            "-t",
            f"{e['length']:.6f}",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            e["path"],
        ]
    fadeout = min(0.18, duration / 5)
    # Momentary music duck lets the real motor/flyby read even on a strong mix.
    # A short smooth ramp avoids clicks/noticeable step changes.
    duck = "0.92"
    for e in effects:
        if e["category"] not in ("car", "plane"):
            continue
        a = e["at"]
        b = a + e["length"]
        r = min(0.12, e["length"] / 4)
        depth = (
            0.035
            if e.get("source_audio")
            else 0.065
            if e.get("scene") in ("rev", "pass", "jet")
            else 0.035
        )
        duck += f"-{depth}*max(0,min(1,min((t-{a:.3f})/{r:.3f},({b:.3f}-t)/{r:.3f})))"
    fx = [
        f"[1:a]aresample=48000,atrim=duration={duration},asetpts=PTS-STARTPTS,volume='{duck}':eval=frame,afade=t=in:st=0:d=0.035,afade=t=out:st={duration - fadeout:.4f}:d={fadeout}[music]"
    ]
    labels = ["[music]"]
    for i, e in enumerate(effects, 2):
        l = e["length"]
        f = min(0.06 if e.get("source_audio") else 0.21, l / 3)
        delay = round(e["at"] * 1000)
        fx.append(
            f"[{i}:a]aresample=48000,atrim=duration={l},asetpts=PTS-STARTPTS,volume={e['gain']},afade=t=in:st=0:d={f},afade=t=out:st={l - f:.4f}:d={f},adelay={delay}:all=1[s{i}]"
        )
        labels.append(f"[s{i}]")
    if effects:
        fx.append(
            "".join(labels)
            + f"amix=inputs={len(labels)}:duration=first:normalize=0,alimiter=limit=0.94:level=0:latency=1[mix]"
        )
    else:
        fx.append("[music]alimiter=limit=0.94:level=0:latency=1[mix]")
    return args, ";".join(fx)
