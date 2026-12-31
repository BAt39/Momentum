# Releasing

The first distributed build is `v0.9.52-beta.1`, with app version 0.9.52.
New prereleases use incrementing beta identifiers; each release has its own
tag, notes, disk image, and checksum. Do not overwrite a published artifact.

1. Update the macOS bundle version and changelog.
2. Run `scripts/test-beta.sh` against isolated fixtures.
3. Build the image using `build-dmg.sh` with a relocatable Python 3.12 environment.
4. Mount and inspect the image, verify its signature, and exercise the bundled
   backend from a new path and an empty temporary data directory.
5. Check every tracked file for private data and secrets.
6. Create a GitHub prerelease with the exact commit tag, DMG, and SHA-256 file.

Keep the repository private until the owner approves a public release.
Review licensing, dependency advisories, signing and notarization before
distribution outside the private beta.
