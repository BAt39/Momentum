# Changelog

## 0.9.55-beta.1

- Creator support now uses the same understated navigation style as the rest of the sidebar.

## 0.9.54-beta.1

- Daily recap uses a coordinated, live particle reveal with reduced-motion support.
- Optional project support panel offers preset and custom amounts. Payments are not connected.
- A background GitHub release check alerts users to compatible new versions and opens the official website. Updates are never downloaded or installed automatically.

## 0.9.53-beta.1

First public release candidate.

- Installer includes the core CPython and NumPy runtime only, with their license notices.
- Optional offline speech recognition can be installed into a separate user-owned voice environment; existing text and attachment capture remain available.
- No media, models, personal data or bundled FFmpeg/PyAV codec libraries.
- New Finder disk-image installation presentation.

## 0.9.52-beta.1

First private macOS distribution.

### Workspace
- Native dark and light appearances, localized English and Russian UI.
- Task priorities and recurring routines, notes, calendar, focus and daily recap.
- Optional Telegram capture with English branding and interface-language synchronization.

### Packaging
- Apple Silicon macOS 26+ DMG, with a portable local Python backend.
- Clean workspace on first launch, personal data stored outside the app.
- Source build script, installation guide, English native screenshots and SHA-256 checksum.

### Security
- Authenticated loopback API, CSRF checks and path-scoped media access.
- Attachment containment, restricted FFmpeg inputs, request limits and private data permissions.
- Repository cleaned of personal files, media, credentials, history and build artifacts.

### Known limitations
- Ad-hoc signed; not Apple-notarized.
- Video editing/export requires an installed FFmpeg/ffprobe. Dictation models are optional and not bundled.
- X API sign-in remains disabled. Experimental Canvas and progress maps can be enabled in settings.
- No claims of independent penetration testing or comprehensive vulnerability coverage.
