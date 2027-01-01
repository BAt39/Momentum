"""Same numerical output, real process overhead, no private media."""
from pathlib import Path
from array import array
import json
import math
import os
import platform
import random
import statistics
import subprocess
import sys
import time
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import recap_reroll as recap
from lab import envelope_bridge


def fixture(seconds, seed=7):
    rng = random.Random(seed)
    pcm = array("h", (rng.randrange(-32768, 32768) for _ in range(seconds * 12000)))
    if sys.byteorder != "little":
        pcm.byteswap()
    return pcm.tobytes()


def assert_equal(expected, actual):
    assert [len(x) for x in expected] == [len(x) for x in actual]
    error = max((abs(a-b) for xs, ys in zip(expected, actual)
                 for a, b in zip(xs, ys)), default=0.0)
    assert error <= 1e-10, error
    return error


def measure(fn, data, rounds=5):
    timings = []
    for _ in range(rounds):
        start = time.perf_counter()
        fn(data)
        timings.append(time.perf_counter() - start)
    return statistics.median(timings) * 1000


def main():
    raw = fixture(1)
    for data in (b"", bytes(480 * 7), raw[:-2], raw, fixture(1, 21)):
        assert_equal(recap.python_pcm_envelopes(data), envelope_bridge.decode_envelopes(data))
    with patch.dict(os.environ, {"MOMENTUM_LAB_BLOOD": "1"}):
        assert_equal(recap.python_pcm_envelopes(raw), recap.pcm_envelopes(raw))
        with patch.object(envelope_bridge, "decode_envelopes", side_effect=ValueError("test")):
            assert recap.pcm_envelopes(raw) == recap.python_pcm_envelopes(raw)
        with patch.object(envelope_bridge, "_BINARY", Path("/nonexistent/momentum-lab")):
            assert recap.pcm_envelopes(raw) == recap.python_pcm_envelopes(raw)
    with patch.dict(os.environ, {"MOMENTUM_LAB_BLOOD": "0"}):
        with patch.object(envelope_bridge, "decode_envelopes", side_effect=AssertionError):
            assert recap.pcm_envelopes(raw) == recap.python_pcm_envelopes(raw)
    rows = []
    for seconds in (10, 60, 180):
        raw = fixture(seconds)
        err = assert_equal(recap.python_pcm_envelopes(raw), envelope_bridge.decode_envelopes(raw))
        py_ms = measure(recap.python_pcm_envelopes, raw)
        blood_ms = measure(envelope_bridge.decode_envelopes, raw)
        rows.append({"seconds": seconds, "hops": len(raw) // 480,
                     "python_ms": round(py_ms, 2), "blood_ms": round(blood_ms, 2),
                     "speedup": round(py_ms / blood_ms, 2), "max_abs_error": err})
    print(json.dumps({"machine": platform.machine(), "os": platform.platform(),
                      "rounds": 5, "results": rows, "fallback_checks": "passed"}, indent=2))


if __name__ == "__main__":
    main()
