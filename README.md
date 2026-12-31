<p align="center">
  <img src="docs/images/banner.jpg" alt="momentum. — make every day count" width="100%">
</p>

<h1 align="center">Momentum.</h1>
<p align="center"><b>Do the work. Earn the moment.</b></p>
<p align="center">
  <img alt="macOS 26+" src="https://img.shields.io/badge/macOS-26%2B-111111?style=flat-square">
  <img alt="SwiftUI" src="https://img.shields.io/badge/SwiftUI-native-121715?style=flat-square">
  <img alt="Private beta" src="https://img.shields.io/badge/release-0.9.52_beta-9fc9b2?style=flat-square">
  <img alt="Local-first" src="https://img.shields.io/badge/local--first-SQLite-111111?style=flat-square">
</p>

Momentum is a native personal workspace designed around one thing: making progress feel real. Plan your day, capture an idea before it disappears, focus on what matters, and unlock your daily recap by doing the work.

<p align="center">
  <img src="docs/images/today.png" alt="Momentum Today in dark mode" width="100%">
</p>

## One workspace. Less noise.

| Plan | Capture | Focus |
| --- | --- | --- |
| Tasks, recurring routines, priorities and calendar. | Notes, attachments, ideas, projects and version history. | Flexible timer, motivational edits and earned daily recap. |

<p align="center">
  <img src="docs/images/notes.png" width="63%" alt="Native notes with inline mathematical formatting and rich editing">
  <img src="docs/images/focus.png" width="30%" alt="Native focus timer">
</p>

<sub>Native UI previews using demonstration data. English interface shown. Russian is also available.</sub>

<details>
<summary>Light appearance</summary>

<img src="docs/images/today-light.png" alt="Momentum Today in light mode" width="100%">
</details>

### Your workflow, wherever you are

- **Telegram capture.** Connect your own bot, pair it privately, send a task, note, idea, image or audio message. The bot follows your chosen interface language.
- **Apple integration.** With explicit permission, sync selected calendar events and reminders to your chosen Apple lists.
- **Notes that calculate.** Lists, attachments, inline maths, rich editing and links to records.
- **Daily recap.** Complete tasks, reveal your earned recap, use your own soundtrack and footage, or export the result.
- **Your data, your computer.** A local SQLite workspace with a loopback-only authenticated API. No account is required for basic use.

## Build the beta

This is a **source beta**, not yet a signed/notarized downloadable installer. Current target: Apple Silicon Mac, macOS 26+, Xcode Command Line Tools, Python 3.12, FFmpeg and ffprobe. The initial workspace contains no personal media or bundled speech model.

From the repository folder:

```bash
python3.12 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
# Make sure ffmpeg and ffprobe are installed and on PATH.
./build-macos.sh
open Momentum.app
```

Keep the app in its checkout directory for this beta. The native app starts its own local server if needed; the data folder is created on first run. For Telegram to receive messages while the app is closed, the local backend must remain running. No cloud relay or shared hosting is provided.

### Optional connections

1. **Telegram:** Create your own bot in BotFather. Open Momentum Settings → Connections. Enter your bot token and complete the private owner pairing. The setup applies Momentum branding.
2. **Voice:** Install optional requirements from `requirements-voice.txt`, and place an authorized local CTranslate2 Whisper model under `models/whisper-small/` (or configure a local path). No model is downloaded automatically.
3. **Calendar & reminders:** Grant the requested macOS permissions and select your personal calendars/lists.
4. **Media:** Import local files you have rights to use. Spotify links are bookmarks, not downloads. You supply both footage and audio.
5. **X:** Paid API sign-in is disabled in this beta; direct connection is marked as coming soon.

## Privacy and security

The local API is bound to loopback, authenticates the native app, validates mutation requests and constrains file access. Telegram is optional and communicates with Telegram's official Bot API. Voice transcription is offline when using a local model. See [SECURITY.md](SECURITY.md) for limitations and reporting, and [the security review](docs/SECURITY-REVIEW.md) for the initial beta checks.

## Project structure

```text
native/          SwiftUI application and native tools
telegram_brand/  Original Momentum bot graphics
web/             Legacy authenticated local web interface
tests/           Isolated backend regression checks
docs/            Release notes, security guidance and UI previews
*.py             Local application backend and media pipeline
```

To run the smoke and security suite with synthetic data:

```bash
./scripts/test-beta.sh
```

## Status

Momentum is in early beta. macOS is first; other platforms, experiments, broader device sync and paid integrations are not promises of current functionality. Feedback is welcome.

<p align="center"><b>One day or day one.</b><br>Built by <a href="https://x.com/swighno">$ki $ki</a>.</p>
