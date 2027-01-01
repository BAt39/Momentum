"""Reproducible, media-free comparison of the two motion detectors."""
from __future__ import annotations

import json
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import motion_quality as mq

np = mq._numpy()
BINARY = Path(__file__).resolve().parent / "bin" / "motion"


def native_events(frames):
    raw = subprocess.check_output([str(BINARY)], input=frames.tobytes(), timeout=20)
    return tuple(int(i) for i in raw.splitlines())


def fixtures():
    rng = np.random.default_rng(20270101)
    shape = (75, mq.HEIGHT, mq.WIDTH, 3)
    still = np.zeros(shape, dtype=np.uint8)
    noise = rng.integers(0, 4, shape, dtype=np.uint8)
    moving = still.copy()
    for i, frame in enumerate(moving):
        x = i * 2 % 160
        frame[42:60, x:x + 24] = 100
    frozen = moving.copy()
    frozen[33:] = frozen[32]
    slow = moving[np.arange(75) // 5 * 5].copy()
    random = rng.integers(0, 256, shape, dtype=np.uint8)
    return {"still": still, "codec_like_noise": noise, "local_motion": moving,
            "frozen_tail": frozen, "low_fps": slow, "random": random}


def measure(fn, data, rounds=5):
    timings = []
    for _ in range(rounds):
        start = time.perf_counter()
        fn(data)
        timings.append(time.perf_counter() - start)
    return statistics.median(timings) * 1000


def main():
    # Warm both paths before timing. Native measurements include process startup
    # and IPC, not just the arithmetic loop.
    cases = fixtures()
    mq.inspect_frames(cases["still"])
    native_events(cases["still"])
    results = []
    for name, frames in cases.items():
        expected = mq.inspect_frames(frames)
        actual = native_events(frames)
        assert actual == expected.events, (name, expected.events, actual)
        py_ms = measure(mq.inspect_frames, frames)
        blood_ms = measure(native_events, frames)
        results.append({"case": name, "frames": len(frames),
                        "moving": expected.moving, "events": len(actual),
                        "python_ms": round(py_ms, 2), "blood_ms": round(blood_ms, 2),
                        "speedup": round(py_ms / blood_ms, 2)})
    print(json.dumps({"machine": platform.machine(), "os": platform.platform(),
                      "rounds": 5, "results": results}, indent=2))


if __name__ == "__main__":
    main()
