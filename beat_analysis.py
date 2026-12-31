"""Offline beat/transition analysis of the user's imported recording, using NumPy FFT.
No audio generation or network I/O."""

import json, sys, subprocess, math, random
import numpy as np
import rhythm_timing

RATE = 12000
HOP = 120
STEP = HOP / RATE
FPS = 30
RNG = random.SystemRandom()


def analyze(path, name="", previous=None):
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
            path,
            "-vn",
            "-t",
            "480",
            "-ac",
            "1",
            "-ar",
            str(RATE),
            "-f",
            "f32le",
            "-",
        ],
        timeout=35,
    )
    x = np.frombuffer(raw, dtype="<f4")
    if len(x) < RATE * 10 or np.max(np.abs(x)) < 0.001:
        raise ValueError("Трек слишком короткий или без звука.")
    nfft = 1024
    x = np.pad(x, (nfft // 2, nfft // 2))
    n = (len(x) - nfft) // HOP + 1
    window = np.hanning(nfft).astype(np.float32)
    hz = np.fft.rfftfreq(nfft, 1 / RATE)
    low = (hz >= 38) & (hz <= 180)
    mid = (hz > 180) & (hz <= 2200)
    high = hz > 2200
    bass = []
    rms = []
    bright = []
    on = []
    kick = []
    prior = np.zeros(nfft // 2 + 1)
    for begin in range(0, n, 512):
        inds = np.arange(begin, min(begin + 512, n)) * HOP
        frames = x[inds[:, None] + np.arange(nfft)[None, :]]
        mag = np.abs(np.fft.rfft(frames * window, axis=1))
        total = np.sum(mag, axis=1) + 1e-8
        bass.extend(np.log1p(np.sum(mag[:, low], axis=1)))
        rms.extend(np.log1p(np.sqrt(np.mean(frames**2, axis=1)) * 100))
        bright.extend(np.sum(mag[:, high], axis=1) / total)
        log = np.log1p(mag)
        diff = np.maximum(0, log - np.vstack([prior, log[:-1]]))
        on.extend(
            np.mean(diff[:, low], axis=1) * 0.47
            + np.mean(diff[:, mid], axis=1) * 0.28
            + np.mean(diff[:, high], axis=1) * 0.25
        )
        kick.extend(
            np.mean(diff[:, low], axis=1) * 0.75 + np.mean(diff[:, mid], axis=1) * 0.25
        )
        prior = log[-1]
    bass = np.array(bass)
    rms = np.array(rms)
    bright = np.array(bright)
    on = np.array(on)
    on = np.maximum(0, on - np.convolve(on, np.ones(13) / 13, mode="same") * 0.66)
    on /= max(1e-7, float(np.quantile(on, 0.95)))
    pulse = np.asarray(kick)
    pulse = np.maximum(
        0, pulse - np.convolve(pulse, np.ones(13) / 13, mode="same") * 0.66
    )
    pulse /= max(1e-7, float(np.quantile(pulse, 0.95)))

    # Correct for the centered STFT: analysis timestamps correspond to frame centers.
    def av(v, a, b):
        a = max(0, a)
        b = min(len(v), b)
        return float(v[a:b].mean()) if b > a else 0

    # Candidate drop: change in low/full-band energy, sustained energy and rhythmic activity.
    cand = []
    min_i = 320
    max_i = n - 1250
    if max_i < min_i:
        min_i = 180
        max_i = n - 800
    for i in range(min_i, max_i, 20):
        pre = av(bass, i - 220, i - 12)
        post = av(bass, i + 5, i + 260)
        jump = (
            max(0, post - pre) * 1.8
            + max(0, av(rms, i + 5, i + 220) - av(rms, i - 220, i - 12)) * 1.6
        )
        score = (
            jump
            + max(0, post - float(np.median(bass))) * 0.5
            + av(on, i, i + 260) * 1.3
            + float(np.max(on[i - 7 : i + 8])) * 0.22
        )
        cand.append((score, i))
    if not cand:
        raise ValueError("Не хватает музыкального материала для эдита.")
    cand.sort(reverse=True)
    top = []
    for score, i in cand:
        if previous is not None and abs(i * STEP - previous) < 9:
            continue
        if all(abs(i - j) > 850 for _, j in top):
            top.append((score, i))
        if len(top) >= 4:
            break
    if not top:
        top = [cand[0]]
    threshold = top[0][0] * 0.85
    chosen = RNG.choice([t for t in top if t[0] >= threshold] or top)
    drop = chosen[1]
    nm = name.casefold()
    reference_period = (
        83
        if "eyes on fire" in nm
        else 45
        if "poison" in nm and ("rita" in nm or "zdot" in nm)
        else None
    )
    timeline = rhythm_timing.plan_timeline(pulse, on, drop, n, reference_period)
    start = timeline["start"]
    end = timeline["end"]
    frames = timeline["frames"]
    total = frames[-1]
    confidence = timeline["confidence"]
    lag = timeline["period"]
    startbeat = round(start / STEP)
    # Music activity relative to this phrase, for optional diegetic sounds.
    phrase_rms = rms[max(0, startbeat) : min(n, int(end / STEP))]
    qlo, qhi = np.quantile(phrase_rms, [0.15, 0.85])
    activities = []
    for a_f, b_f in zip(frames, frames[1:]):
        ia = int((start + a_f / FPS) / STEP)
        ib = int((start + b_f / FPS) / STEP)
        energy = av(rms, ia, ib)
        density = av(on, ia, ib)
        activity = float(np.clip((energy - qlo) / max(0.04, qhi - qlo), 0, 1))
        activities.append({"energy": round(activity, 3), "density": round(density, 3)})
    sl = slice(max(0, startbeat), min(n, int(end / STEP)))
    transient_density = float(np.mean(on[sl] > 1.0))
    brightness = float(np.mean(bright[sl]))
    bass_contrast = float(np.quantile(bass[sl], 0.9) - np.quantile(bass[sl], 0.2))
    tempo = 60 / (lag * STEP)
    # Artistic policy grounded in observed dynamics, not a random coin flip.
    # Known user-approved reference tracks keep their approved palette.
    nm = name.casefold()
    if "eyes on fire" in nm:
        mono = False
        reason = "approved atmospheric reference"
    elif "poison" in nm and ("rita" in nm or "zdot" in nm):
        mono = True
        reason = "approved high-contrast reference"
    else:
        hard = (bass_contrast > 1.25 and brightness < 0.235 and confidence > 0.10) or (
            transient_density > 0.073 and brightness < 0.20
        )
        # Dense dark bass plus hard rhythmic contrast favors high-contrast black and white.
        # Brighter, airy or melodic material preserves natural color.
        mono = bool(hard)
        reason = (
            "sharp rhythmic / bass accents"
            if mono
            else "atmospheric / color-preserving"
        )
    impact = None
    de = next((e for e in timeline["cut_events"] if e["kind"] == "drop"), None)
    if de:
        di = round(timeline["drop"] / STEP)
        bass_jump = av(bass, di + 5, di + 95) - av(bass, di - 95, di - 5)
        rms_jump = av(rms, di + 5, di + 95) - av(rms, di - 95, di - 5)
        attack = float(on[di])
        low_attack = float(pulse[di])
        # Only a strong percussive entrance with an audible energy increase.
        # One 4-frame exposure peak, no full-second blackout or strobe.
        if (
            attack >= 0.82
            and low_attack >= 0.60
            and (bass_jump >= 0.38 or rms_jump >= 0.28)
        ):
            impact = {
                "frame": de["frame"],
                "frames": 4,
                "bass_jump": round(bass_jump, 3),
                "rms_jump": round(rms_jump, 3),
                "attack": round(attack, 3),
            }
    return {
        "drop_flash": impact,
        "start": round(start, 5),
        "duration": total / FPS,
        "drop": round(timeline["drop"], 5),
        "frames": frames,
        "beat_times": timeline["beat_times"],
        "cut_events": timeline["cut_events"],
        "bpm": round(tempo, 1),
        "confidence": round(confidence, 3),
        "monochrome": mono,
        "style_reason": reason,
        "features": {
            "brightness": round(brightness, 3),
            "transient_density": round(transient_density, 3),
            "bass_contrast": round(bass_contrast, 3),
        },
        "activities": activities,
    }


if __name__ == "__main__":
    try:
        print(
            json.dumps(
                analyze(
                    sys.argv[1],
                    sys.argv[2] if len(sys.argv) > 2 else "",
                    float(sys.argv[3]) if len(sys.argv) > 3 and sys.argv[3] else None,
                )
            )
        )
    except Exception as e:
        print(json.dumps({"error": str(e)}))
        sys.exit(1)
