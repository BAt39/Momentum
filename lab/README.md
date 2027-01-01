<p align="center">
  <img src="../docs/images/banner.jpg" alt="Momentum" width="100%">
</p>
<h1 align="center">Momentum Lab</h1>
<p align="center">Small experiments. Measured improvements.</p>
<p align="center">
  <img alt="Experimental" src="https://img.shields.io/badge/branch-experimental-191b1a?style=flat-square">
  <img alt="Blood 0.0.30" src="https://img.shields.io/badge/Blood-0.0.30-74383a?style=flat-square">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-191b1a?style=flat-square">
</p>

> **01 / Blood** · January 1, 2027
> Baseline: public beta 0.9.55, commit `8e6f174`. This is a source-only research branch, not a release.

## What we are trying

Keep the native SwiftUI application and its SQLite workspace as they are. Try a small compiled helper where Python actually spends time. Do not rewrite the editor, rendering pipeline, bot or settings just to change languages.

| Component | Status |
| --- | --- |
| PCM envelope analysis | Opt-in helper; automatic Python fallback |
| Crop-aware motion classifier | Benchmark only; NumPy still wins |
| Primary FFT beat analysis, FFmpeg rendering, SwiftUI, Telegram and SQLite | Unchanged |
| Search, source indexing and duplicate detection | Future candidates, subject to profiling |

The application still works without Blood. No compiler, binaries or sample media are part of the release.

## Results

Measured on a MacBook Pro M4 Max (48 GB), macOS 26.6.2, Python 3.12.12, Blood 0.0.30. Five-run medians after a warm-up (except cold-process backend readiness). Native timings include starting the helper, piping raw data and reading its output. Fixtures are deterministic artificial noise or generated RGB arrays, not private recordings.

| PCM envelope input | Python | Blood | Speedup |
| --- | ---: | ---: | ---: |
| 10 seconds | 5.00 ms | 2.79 ms | 1.79× |
| 60 seconds | 30.45 ms | 8.15 ms | 3.74× |
| 180 seconds | 91.52 ms | 21.55 ms | **4.25×** |
| FFmpeg decode + 60s analysis | 51.55 ms | 29.65 ms | **1.74×** |

Numerical parity: maximum absolute error ~1.83e-15 across the timing fixtures. Silent, incomplete-hop and signed samples tested. The motion classifier's anchor events agree on all six fixtures (still, codec-like noise, small local motion, frozen tail, low FPS and random). However, it takes 15.92–18.67 ms vs 13.34–13.87 ms for NumPy. Keep it out of the application.

| Runtime check | Python | Blood opt-in |
| --- | ---: | ---: |
| Python process peak RSS (60s fixture, repeated) | 38.66 MiB | 38.94 MiB |
| Separate helper peak RSS | — | 4.09 MiB |
| Isolated backend `/health` readiness | 62.98 ms | 47.08 ms |

RSS figures are per-process peaks, not concurrent total app memory. Backend readiness differences are noisy: the helper is not used at startup, and this result is not evidence that Blood makes the app launch faster. Full SwiftUI startup, real-world sources and full edit/export timings are **not measured**; the primary NumPy FFT and video encoding paths are unaffected.

Raw measurements: [envelopes](results/envelopes-m4-max.json) · [motion](results/motion-m4-max.json) · [decode](results/decode-m4-max.txt) · [runtime](results/runtime-m4-max.json).

## Reproduce

Apple Silicon Mac, Xcode Command Line Tools, Python 3.12 with Momentum's existing dependencies, FFmpeg. Use synthetic data only. Install Blood 0.0.30 from its [official immutable release](https://github.com/anomalyco/blood/releases/tag/v0.0.30). Do not use the global installer for this experiment.

From the repository root:

```bash
mkdir -p lab/.toolchain/compiler
curl -fL https://github.com/anomalyco/blood/releases/download/v0.0.30/blood-0.0.30-macos-arm64.tar.gz \
  -o lab/.toolchain/blood.tar.gz
printf '%s  %s\n' \
  302e8fa1c7cdf15822870f8c4577eb7fd1f4796f06beedba6f545f2ac55007ed \
  lab/.toolchain/blood.tar.gz | shasum -a 256 -c -
tar -xzf lab/.toolchain/blood.tar.gz -C lab/.toolchain/compiler
./lab/build.sh
.venv/bin/python lab/benchmark_envelopes.py
.venv/bin/python lab/benchmark_motion.py
.venv/bin/python lab/check_decode.py
.venv/bin/python lab/check_runtime.py
```

The build pins the compiler and disables package downloads. It checks, tests, lints and builds two small helpers. The compiler cache lives outside the checkout. The runtime check creates fresh temporary data and starts an isolated loopback backend with `--no-bot`; it terminates every process it starts.

### Opt in, roll back

Set `MOMENTUM_LAB_BLOOD=1` in the environment of the **experimental backend** to test the PCM helper. It uses only stdin/stdout with a fixed executable path, a bounded input, output size checks and a timeout. Missing helper, malformed output or an error falls back to the existing Python code. Set the variable to `0` or unset it to roll back. The normal FFT path is always preferred; the helper only accelerates the established PCM fallback.

Do not run the experiment against your production data directory. No bot tokens, media files, keys, cached binaries or personal databases belong in this branch.

## Next decision

Profile actual edit generation on representative, authorized media. If a substantial bottleneck remains, test indexing and duplicate detection on a generated catalog; compare against an optimized Python/SQLite implementation. Only consider shipping a new native helper after parity, full pipeline and memory checks on representative devices. Blood is pre-alpha; do not make a public release depend on it yet.

<p align="center"><b>momentum.</b> · lab / 01</p>
