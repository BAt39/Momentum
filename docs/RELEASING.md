# Releasing

The first distributed build is `v0.9.52-beta.1`, with app version 0.9.52.
The first public candidate is `v0.9.53-beta.1`. New prereleases use incrementing beta identifiers; each release has its own
tag, notes, disk image, and checksum. Do not overwrite a published artifact.

1. Update the macOS bundle version and changelog.
2. Run `scripts/test-beta.sh` against isolated fixtures.
3. Build the image using `build-dmg.sh` with a relocatable Python 3.12 environment.
   For the Finder layout, prepare a build-only environment: `python3.12 -m venv .venv-dmg` then `.venv-dmg/bin/python -m pip install -r requirements-dmg.txt`. These tools are not included in the app.
4. Mount and inspect the image, verify its signature, and exercise the bundled
   backend from a new path and an empty temporary data directory.
5. Check every tracked file for private data and secrets.
6. Create a GitHub prerelease with the exact commit tag, DMG, and SHA-256 file.

Before any public release, review the actual mounted image for included licenses, dependency advisories, signing and notarization. Never publish an older private candidate merely because its source is safe.
