#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
PY="${MOMENTUM_PACKAGE_PYTHON:-.venv/bin/python}"
[[ -x "$PY" ]] || { echo "Install the requirements into a Python 3.12 virtual environment first."; exit 1; }
BASE=$("$PY" -c 'import sys; assert sys.version_info[:2]==(3,12); print(sys.base_prefix)')
SITE=$("$PY" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
[[ -x "$BASE/bin/python3.12" && -d "$SITE" ]] || { echo "A relocatable Python 3.12 distribution is required."; exit 1; }
if [[ "${MOMENTUM_REUSE_BUILD:-0}" != 1 ]]; then
  MOMENTUM_BUILD_PYTHON="$PY" ./build-macos.sh
else
  # Only for a locally verified rebuild of this exact source and version.
  cmp native/Info.plist Momentum.app/Contents/Info.plist
  codesign --verify --deep --strict Momentum.app
fi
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
# Copy the relocatable runtime, not the contents of the developer's venv.
# Tk and pip are not used by Momentum. Keep only the core NumPy package,
# including its original dist-info and bundled license notices.
cp "$BASE/lib/libpython3.12.dylib" "$R/python/lib/"
ditto "$BASE/lib/python3.12" "$R/python/lib/python3.12"
rm -rf "$R/python/lib/python3.12/site-packages" "$R/python/lib/python3.12/ensurepip" "$R/python/lib/python3.12/tkinter"
rm -f "$R/python/lib/python3.12/lib-dynload/"_tkinter*.so "$R/python/lib/python3.12/lib-dynload/"_dbm*.so
ditto docs/licenses "$STAGE/Momentum.app/Contents/Resources/licenses"
PACKAGES="$R/python/lib/python3.12/site-packages"
mkdir -p "$PACKAGES"
[[ -f "$SITE/numpy/__init__.py" ]] || { echo "Install NumPy before packaging."; exit 1; }
ditto "$SITE/numpy" "$PACKAGES/numpy"
for d in "$SITE"/numpy-*.dist-info; do
  [[ -f "$d/METADATA" ]] || { echo "Missing NumPy distribution metadata."; exit 1; }
  ditto "$d" "$PACKAGES/$(basename "$d")"
done
if [[ -d "$SITE/numpy.libs" ]]; then ditto "$SITE/numpy.libs" "$PACKAGES/numpy.libs"; fi
# Speech libraries, codecs, user data and model weights are never bundled.
[[ ! -e "$PACKAGES/av" && ! -e "$PACKAGES/faster_whisper" ]]
find "$R/python" -type d -name __pycache__ -prune -exec rm -rf {} +
find "$R/python" -type f \( -name '*.pyc' -o -name '*.pth' -o -name 'direct_url.json' -o -name '.DS_Store' \) -delete
# Verify relocatability before creating the image.
env -u PYTHONPATH PYTHONHOME="$R/python" PYTHONDONTWRITEBYTECODE=1 "$R/python/bin/python3.12" -c 'import sqlite3, ssl, numpy; assert ssl.create_default_context().cert_store_stats()["x509"]>0; print("Bundled Python and NumPy verified")'
# Ad-hoc signing is sufficient for local testing, not notarization.
codesign --force --deep --sign - "$STAGE/Momentum.app"
codesign --verify --deep --strict "$STAGE/Momentum.app"
ln -s /Applications "$STAGE/Applications"
cat > "$STAGE/Read me.txt" <<'TXT'
MOMENTUM · PUBLIC BETA

Drag Momentum.app into Applications, then launch it.
Your workspace lives in ~/Library/Application Support/Momentum/data.
The app includes its local Python backend; no developer tools are needed to open it.
Video editing/export requires FFmpeg and ffprobe on PATH (Homebrew supported).
Offline voice input is optional; setup instructions are in the project README.
The installer does not include speech recognition libraries or model weights.
This beta is ad-hoc signed, not Apple-notarized. macOS may require approval
in Privacy & Security. Only install it if you trust the source.
TXT
cp docs/THIRD-PARTY-NOTICES.md "$STAGE/Third-party notices.txt"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' native/Info.plist)
IMAGE="$PWD/dist/Momentum-$VERSION-macOS-arm64.dmg"
[[ ! -e "$IMAGE" ]] || { echo "Refusing to overwrite an existing DMG."; exit 1; }
mkdir -p "$STAGE/.background" "$STAGE/.support"
cp "$STAGE/Read me.txt" "$STAGE/Third-party notices.txt" "$STAGE/.support/"
rm "$STAGE/Read me.txt" "$STAGE/Third-party notices.txt"
swift scripts/InstallerBackground.swift "$STAGE/.background/installer@2x.png"
sips -z 440 720 -s dpiWidth 72 -s dpiHeight 72 "$STAGE/.background/installer@2x.png" --out "$STAGE/.background/installer.png" >/dev/null
# A deterministic DS_Store is written offline by the pinned build-only tool.
# No Finder permission, shell-on-open, or user-facing installer process.
DMG_PY="${MOMENTUM_DMG_PYTHON:-.venv-dmg/bin/python}"
[[ -x "$DMG_PY" ]] || { echo "Install requirements-dmg.txt in .venv-dmg first."; exit 1; }
"$DMG_PY" -m dmgbuild -s scripts/InstallerLayout.py -D "stage=$STAGE" 'Momentum Beta' "$IMAGE"
hdiutil verify "$IMAGE"
(cd dist && shasum -a 256 "$(basename "$IMAGE")" > SHA256SUMS.txt)
echo "DMG ready: $IMAGE"
