# Third-party components

The public macOS beta disk image includes a relocatable CPython 3.12 runtime
and NumPy for local beat analysis. The Python Software Foundation and included
third-party license notices are preserved under `runtime/python/lib/python3.12/LICENSE.txt`.
NumPy license and bundled-code notices are in its `numpy-*.dist-info/licenses`
directory under site-packages. The runtime is the upstream CPython 3.12.12 standalone distribution from the
20260211 release of [python-build-standalone](https://github.com/astral-sh/python-build-standalone/releases/tag/20260211).
Its original upstream build/dependency notices are also in the app Resources
`licenses/python-standalone` directory (and in the source under `docs/licenses/`).
The _dbm and Tk extensions are omitted because Momentum does not use them.
Original upstream notices are kept intact.

SwiftUI, AppKit, AVFoundation, Vision, CoreText and EventKit are Apple
system frameworks. Telegram's logo identifies the optional Telegram
integration; Momentum is not affiliated with Telegram.

The image does not include FFmpeg/ffprobe executables, PyAV, codec libraries,
Whisper packages, model weights, third-party music or footage. Users may
install FFmpeg and the optional speech-recognition dependencies separately.
No external package installation occurs when the app is opened.
