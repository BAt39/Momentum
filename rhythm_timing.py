"""Find measured percussive beat positions; no synthesized or reconstructed music."""

import numpy as np
import math

FPS = 30
STEP = 0.01


def local_maxima(v, threshold=0.12):
    return (
        np.flatnonzero((v[1:-1] >= v[:-2]) & (v[1:-1] > v[2:]) & (v[1:-1] >= threshold))
        + 1
    )


def fit_clock(pulse, accent, lo, hi, reference=None):
    """Fractional tempo and phase over the local phrase, then robust transient refit."""
    y = np.asarray(pulse[lo:hi], float)
    z = y - y.mean()
    ac = np.correlate(z, z, mode="full")[len(z) - 1 :]
    ac /= max(float(ac[0]), 1e-8)
    # The window covers adjacent beats so fast and slow rhythmic accents can coexist.
    smooth = np.maximum.reduce([np.roll(y, k) for k in range(-2, 3)])
    periods = np.arange(32, 106)
    if reference is not None:
        periods = np.arange(reference - 3, reference + 4)
    corr = lambda lag: float(np.interp(lag, np.arange(len(ac)), ac))
    ranked = sorted(periods, key=lambda k: corr(k) + 0.18 * corr(2 * k), reverse=True)[
        :12
    ]
    if reference is None:
        ranked = list(
            set(
                ranked
                + [int(k / 2) for k in ranked if 32 <= k / 2 <= 105]
                + [2 * k for k in ranked if 32 <= 2 * k <= 105]
            )
        )
    best = None
    for lag in ranked:
        # A fractional clock avoids accumulated phase error when the BPM is between integer hops.
        for period in np.arange(lag - 0.65, lag + 0.66, 0.13):
            phases = np.arange(0, period, 1.0)[:, None]
            grid = (
                phases + period * np.arange(max(3, int(len(y) / period) - 1))[None, :]
            )
            values = np.interp(
                grid.ravel(), np.arange(len(y)), smooth, left=0, right=0
            ).reshape(grid.shape)
            avg = values.mean(axis=1)
            coverage = (values > 0.40).mean(axis=1)
            phase_score = avg * 0.46 + coverage * 0.34
            i = int(np.argmax(phase_score))
            tempo_bias = 0.04 if 43 <= period <= 85 else 0
            score = (
                corr(period) * 0.85
                + corr(period * 2) * 0.10
                + float(phase_score[i])
                + tempo_bias
            )
            if best is None or score > best[0]:
                best = (score, float(period), float(phases[i, 0]) + lo, corr(period))
    score, period, phase, confidence = best
    # Refine using stable nearby percussive peaks, not the already snapped start.
    peaks = local_maxima(pulse, 0.22)
    js = []
    ts = []
    weights = []
    for j in range(-1, int((hi - phase) / period) + 1):
        pred = phase + j * period
        pos = int(np.searchsorted(peaks, pred))
        near = peaks[max(0, pos - 3) : pos + 3]
        near = near[np.abs(near - pred) <= 3.8]
        if len(near):
            k = int(max(near, key=lambda q: float(pulse[q]) - 0.13 * abs(q - pred)))
            if pulse[k] > 0.30:
                js.append(j)
                ts.append(k)
                weights.append(min(2, float(pulse[k])))
    if len(js) >= 7:
        xx = np.asarray(js, float)
        yy = np.asarray(ts, float)
        ww = np.sqrt(np.asarray(weights, float))
        slope, intercept = np.polyfit(xx, yy, 1, w=ww)
        if abs(slope - period) < 0.8 and abs(intercept - phase) < 4.0:
            period = float(slope)
            phase = float(intercept)
    return phase, period, max(0.0, float(confidence)), float(score)


def event_at(pred, pulse, accent, peaks, radius=4):
    # Only a measured attack can authorize a cut. A silent predicted beat may
    # sustain the previous image instead of inventing an edit point.
    pos = int(np.searchsorted(peaks, pred))
    near = peaks[max(0, pos - 5) : pos + 5]
    near = near[np.abs(near - pred) <= radius]
    if not len(near):
        return dict(index=float(pred), strength=0.0, observed=False, error=None)
    k = int(
        max(
            near,
            key=lambda q: (
                float(accent[q]) + 0.4 * float(pulse[q]) - 0.10 * abs(q - pred)
            ),
        )
    )
    strength = float(accent[k])
    return dict(
        index=float(k),
        strength=strength,
        observed=strength >= 0.18,
        error=round((k - pred) * STEP, 4),
    )


def plan_timeline(pulse, accent, drop, n, reference=None):
    lo = max(0, drop - 550)
    hi = min(n, drop + 1900)
    phase, period, confidence, fit = fit_clock(pulse, accent, lo, hi, reference)
    peaks = local_maxima(accent, 0.16)
    j = round((drop - phase) / period)
    anchors = []
    for k in range(j - 2, j + 3):
        ev = event_at(phase + k * period, pulse, accent, peaks, 5)
        if ev["observed"]:
            anchors.append(
                (
                    ev["strength"]
                    + 0.45 * float(pulse[int(ev["index"])])
                    - 0.19 * abs(k - j),
                    k,
                    ev,
                )
            )
    if anchors:
        _, j, drop_ev = max(anchors, key=lambda s: s[0])
    else:
        drop_ev = event_at(phase + j * period, pulse, accent, peaks, 9)
    lead = 4
    while phase + (j - lead) * period < 0 and lead > 1:
        lead -= 1
    firstj = j - lead
    first = event_at(phase + firstj * period, pulse, accent, peaks, 4)
    start = max(
        0.0,
        first["index"] * STEP
        if first["observed"]
        else (phase + firstj * period) * STEP,
    )
    numbeats = min(range(12, 53, 4), key=lambda k: abs(k * period * STEP - 16.0))
    while phase + (firstj + numbeats) * period >= n - 8 and numbeats > 12:
        numbeats -= 4
    end_pred = phase + (firstj + numbeats) * period
    if end_pred >= n - 4:
        raise ValueError("Не хватает музыкальной фразы")
    endev = event_at(end_pred, pulse, accent, peaks, 4)
    end = endev["index"] * STEP if endev["observed"] else end_pred * STEP
    if not 9.5 <= end - start <= 23:
        raise ValueError("Неудачная длина музыкальной фразы")
    beat_events = [
        event_at(phase + (firstj + k) * period, pulse, accent, peaks, 4)
        for k in range(numbeats + 1)
    ]
    # Real beat strength; the phase remains independent of start snapping.
    values = [e["strength"] for e in beat_events if e["observed"]]
    threshold = max(0.21, float(np.quantile(values, 0.30)) * 0.72 if values else 0.25)
    end_frame = round((end - start) * FPS)
    dframe = round((drop_ev["index"] * STEP - start) * FPS)
    candidate = []
    for k in range(1, numbeats):
        e = beat_events[k]
        if not e["observed"]:
            continue
        pos = round((e["index"] * STEP - start) * FPS)
        if pos < 10 or end_frame - pos < 10:
            continue
        # Calm lead-in, measured post-drop accents. No manufactured grid cuts.
        if k < lead and k % 2 != 0:
            continue
        if e["strength"] < threshold and k != lead:
            continue
        candidate.append(
            dict(
                frame=pos,
                beat=k,
                strength=e["strength"],
                kind="beat",
                attack=e["index"] * STEP,
                phase_error=e["error"],
            )
        )
    # Only strong actual subdivisions, especially in sections with a slower beat.
    # Up to six half-beats across the phrase preserve the approved rapid edit vibe.
    half = []
    if period >= 42:
        for k in range(lead, numbeats - 1):
            ev = event_at(phase + (firstj + k + 0.5) * period, pulse, accent, peaks, 3)
            if ev["observed"] and ev["strength"] >= max(0.55, threshold * 1.25):
                f = round((ev["index"] * STEP - start) * FPS)
                if f >= 8 and end_frame - f >= 8:
                    half.append(
                        dict(
                            frame=f,
                            beat=k + 0.5,
                            strength=ev["strength"],
                            kind="subdivision",
                            attack=ev["index"] * STEP,
                            phase_error=ev["error"],
                        )
                    )
        half = sorted(half, key=lambda x: x["strength"], reverse=True)[:12]
    candidate.extend(half)
    if drop_ev["observed"] and 10 <= dframe <= end_frame - 10:
        candidate.append(
            dict(
                frame=dframe,
                beat=lead,
                strength=drop_ev["strength"] + 2,
                kind="drop",
                attack=drop_ev["index"] * STEP,
                phase_error=drop_ev["error"],
            )
        )
    # Fast cuts cluster around the drop, not randomly throughout a calm track.
    # Require nearby measured strong onsets even when they are off the beat grid.
    fast_end = dframe + round(min(4.0, period * STEP * 8) * FPS)
    for k in peaks:
        f = round((k * STEP - start) * FPS)
        if dframe + 6 <= f <= min(end_frame - 8, fast_end) and accent[k] >= max(
            0.86, threshold * 1.65
        ):
            candidate.append(
                dict(
                    frame=f,
                    beat=None,
                    strength=float(accent[k]),
                    kind="drop-accent",
                    attack=k * STEP,
                    phase_error=None,
                )
            )
    # Select strongest actual events with minimum frame spacing. Favor one- and
    # two-beat holds; prune brief strobing sequences and preserve the drop.
    selected = []
    for e in sorted(
        candidate, key=lambda e: (e["kind"] == "drop", e["strength"]), reverse=True
    ):
        if all(
            abs(e["frame"] - q["frame"])
            >= (
                6
                if dframe <= min(e["frame"], q["frame"]) <= fast_end
                and max(e["frame"], q["frame"]) <= fast_end
                and e["strength"] >= 0.55
                and q["strength"] >= 0.55
                else 10
            )
            for q in selected
        ):
            selected.append(e)
    selected.sort(key=lambda e: e["frame"])
    # For low-certainty rhythm or missing percussion, fill long holds only with
    # independently measured real accents (not arbitrary interpolated beats).
    if len(selected) < 8 or confidence < 0.07:
        fallback = []
        for k in peaks:
            f = round((k * STEP - start) * FPS)
            if (
                12 <= f <= end_frame - 12
                and accent[k] >= max(0.26, threshold)
                and all(abs(f - e["frame"]) >= 12 for e in selected)
            ):
                fallback.append(
                    dict(
                        frame=f,
                        beat=None,
                        strength=float(accent[k]),
                        kind="local-accent",
                        attack=k * STEP,
                        phase_error=None,
                    )
                )
        for e in sorted(fallback, key=lambda e: e["strength"], reverse=True):
            if all(abs(e["frame"] - q["frame"]) >= 12 for q in selected):
                selected.append(e)
            if len(selected) >= 16:
                break
        selected.sort(key=lambda e: e["frame"])
    while len(selected) > 28:
        opts = [i for i, e in enumerate(selected) if e["kind"] != "drop"]

        def removal(i):
            e = selected[i]
            a = selected[i - 1]["frame"] if i else 0
            b = selected[i + 1]["frame"] if i < len(selected) - 1 else end_frame
            return e["strength"] + 0.002 * (b - a)

        selected.pop(min(opts, key=removal))
    if len(selected) < 6:
        raise ValueError("Недостаточно реальных музыкальных акцентов")
    frames = [0] + [e["frame"] for e in selected] + [end_frame]
    for e in selected:
        e["sync_error_ms"] = round(
            abs(start + e["frame"] / FPS - e["attack"]) * 1000, 2
        )
    return dict(
        start=float(start),
        end=float(end),
        drop=float(drop_ev["index"] * STEP),
        frames=frames,
        beat_times=[round(e["index"] * STEP - start, 5) for e in beat_events],
        cut_events=selected,
        period=float(period),
        confidence=float(confidence),
        fit=float(fit),
    )
