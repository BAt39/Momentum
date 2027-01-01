"""Exercise the actual FFmpeg decode + envelope entry point using noise."""
from pathlib import Path
import os
import statistics
import sys
import tempfile
import time
import wave
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import recap_reroll as recap
from lab.benchmark_envelopes import assert_equal, fixture

with tempfile.TemporaryDirectory(prefix="momentum-lab-decode-") as directory:
    path = Path(directory) / "noise.wav"
    with wave.open(str(path), "wb") as file:
        file.setnchannels(1)
        file.setsampwidth(2)
        file.setframerate(12000)
        file.writeframes(fixture(60))
    times = {}
    outputs = {}
    for flag in ("0", "1"):
        with patch.dict(os.environ, {"MOMENTUM_LAB_BLOOD": flag}):
            outputs[flag] = recap.audio_envelopes(path)
            samples = []
            for _ in range(5):
                start = time.perf_counter()
                recap.audio_envelopes(path)
                samples.append(1000 * (time.perf_counter() - start))
            times[flag] = statistics.median(samples)
    error = assert_equal(outputs["0"], outputs["1"])
    print(f"PASS: decode + 60s noise envelope parity; max error {error:.3g}")
    print(f"FFmpeg + Python {times['0']:.2f} ms; FFmpeg + Blood {times['1']:.2f} ms")
