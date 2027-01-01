#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "This beta currently targets Apple Silicon macOS 26+."; exit 1
fi
command -v swiftc >/dev/null || { echo "Install Xcode Command Line Tools."; exit 1; }
[[ -x "${MOMENTUM_BUILD_PYTHON:-.venv/bin/python}" ]] || { echo "Create .venv with Python 3.12 before building (see README)."; exit 1; }
mkdir -p build/Momentum.app/Contents/{MacOS,Resources}
sources=(Momentum DailyRecap ProjectHistory ProgressScreen MusicLibrary NotesWorkspace CalendarScreen Appearance LocalMath MathNoteEditor RecordMedia RecordEditor SavingsGoal NoteEditorTools MomentumL10n ResearchCanvas RecurringTasks XIntegration ReleasePolicy ProjectSupport)
files=()
for name in "${sources[@]}"; do files+=("native/$name.swift"); done
swiftc -parse-as-library -swift-version 5 -target arm64-apple-macos26.0 "${files[@]}" -o build/Momentum.app/Contents/MacOS/Momentum
swiftc -target arm64-apple-macos26.0 focus_caption.swift -o focus-caption
swiftc -target arm64-apple-macos26.0 native/SourceProbe.swift -o native/source-probe
cp native/Info.plist build/Momentum.app/Contents/Info.plist
cp native/MomentumPlain.icns native/TelegramLogo.png build/Momentum.app/Contents/Resources/
codesign --force --deep --sign - build/Momentum.app
codesign --verify --deep --strict build/Momentum.app
if [[ -d Momentum.app ]]; then
  mkdir -p build/previous
  mv Momentum.app "build/previous/Momentum-$(date +%Y%m%d-%H%M%S).app"
fi
mv build/Momentum.app Momentum.app
echo "Build complete. Open Momentum.app from this folder."
