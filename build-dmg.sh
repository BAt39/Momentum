#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
PY="${MOMENTUM_PACKAGE_PYTHON:-.venv/bin/python}"
[[ -x "$PY" ]] || { echo "Install the requirements into a Python 3.12 virtual environment first."; exit 1; }
BASE=$("$PY" -c 'import sys; assert sys.version_info[:2]==(3,12); print(sys.base_prefix)')
SITE=$("$PY" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
[[ -x "$BASE/bin/python3.12" && -d "$SITE" ]] || { echo "A relocatable Python 3.12 distribution is required."; exit 1; }
MOMENTUM_BUILD_PYTHON="$PY" ./build-macos.sh
mkdir -p dist build
STAGE=$(mktemp -d "$PWD/build/dmg.XXXXXX")
trap 'rm -rf "$STAGE"' EXIT
ditto Momentum.app "$STAGE/Momentum.app"
R="$STAGE/Momentum.app/Contents/Resources/runtime"
mkdir -p "$R"/{native,python/bin,python/lib}
cp ./*.py focus-caption "$R/"
cp native/source-probe native/TelegramLogo.png "$R/native/"
ditto web "$R/web"
ditto telegram_brand "$R/telegram_brand"
cp "$BASE/bin/python3.12" "$R/python/bin/"
ditto "$BASE/lib" "$R/python/lib"
# Preserve installed package metadata and distribution license files. No user site,
# model weights, media, token, project data, or application state is copied.
ditto "$SITE" "$R/python/lib/python3.12/site-packages"
find "$R/python" -type d -name __pycache__ -prune -exec rm -rf {} +
find "$R/python" -type f \( -name '*.pyc' -o -name '*.pth' -o -name 'direct_url.json' -o -name '.DS_Store' \) -delete
# Verify relocatability before creating the image.
env -u PYTHONPATH PYTHONHOME="$R/python" PYTHONDONTWRITEBYTECODE=1 "$R/python/bin/python3.12" -c 'import sqlite3, ssl, numpy; assert ssl.create_default_context().cert_store_stats()["x509"]>0; print("Bundled Python and NumPy verified")'
# Ad-hoc signing is sufficient for local testing, not notarization.
codesign --force --deep --sign - "$STAGE/Momentum.app"
codesign --verify --deep --strict "$STAGE/Momentum.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me.txt" <<'TXT'
MOMENTUM · PRIVATE BETA

Drag Momentum.app into Applications, then launch it.
Your workspace lives in ~/Library/Application Support/Momentum/data.
The app includes its local Python backend; no developer tools are needed to open it.
Video editing/export requires FFmpeg and ffprobe on PATH (Homebrew supported).
Voice transcription requires a compatible local Whisper model.
This beta is ad-hoc signed, not Apple-notarized. macOS may require approval
in Privacy & Security. Only install it if you trust the source.
TXT
cp docs/THIRD-PARTY-NOTICES.md "$STAGE/Third-party notices.txt"
IMAGE="$PWD/dist/Momentum-0.9.52-macOS-arm64.dmg"
if [[ -f "$IMAGE" ]]; then mv "$IMAGE" "$PWD/dist/Momentum-0.9.52-previous-$(date +%Y%m%d-%H%M%S).dmg"; fi
hdiutil create -quiet -volname Momentum -srcfolder "$STAGE" -format UDZO -ov "$IMAGE"
hdiutil verify "$IMAGE"
echo "DMG ready: $IMAGE"
