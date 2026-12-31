# Third-party components

The private macOS disk image contains a relocatable CPython runtime and its
installed Python dependencies, including NumPy. Their distribution metadata
and license texts are preserved within the app's Resources/runtime/python
directory. Python is distributed under the Python Software Foundation license.
Third-party components retain their respective licenses.

SwiftUI, AppKit, AVFoundation, Vision, CoreText and EventKit are Apple
system frameworks. Telegram's logo is used to identify the optional Telegram
integration; Momentum is not affiliated with Telegram.

FFmpeg/ffprobe are not distributed in this image. Users who want video editing,
audio conversion or exports may install their own supported FFmpeg distribution.
Whisper model weights, third-party music and footage are not included.
