"""On-demand local Whisper. Uses a local multilingual model, no network."""

import os, sys, subprocess, shutil
from pathlib import Path

os.environ.setdefault("OMP_NUM_THREADS", "2")
os.environ.setdefault("HF_HUB_OFFLINE", "1")
os.environ.setdefault("HF_HUB_DISABLE_TELEMETRY", "1")
from faster_whisper import WhisperModel
import numpy as np

root = Path(__file__).resolve().parent
default = root / "models" / "whisper-small"
if not (default / "model.bin").is_file():
    default = root / "models" / "whisper-base"
model_path = os.environ.get("MOMENTUM_WHISPER_MODEL", str(default))
model = WhisperModel(
    model_path,
    device="cpu",
    compute_type="int8",
    cpu_threads=4,
    num_workers=1,
    local_files_only=True,
)
ffmpeg = shutil.which("ffmpeg") or (
    "/opt/homebrew/bin/ffmpeg" if Path("/opt/homebrew/bin/ffmpeg").is_file() else None
)
if not ffmpeg:
    raise RuntimeError("FFmpeg is required for voice input")
decoded = subprocess.run(
    [
        ffmpeg,
        "-v",
        "error",
        "-nostdin",
        "-protocol_whitelist",
        "file,pipe",
        "-format_whitelist",
        "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
        "-i",
        sys.argv[1],
        "-t",
        "901",
        "-ac",
        "1",
        "-ar",
        "16000",
        "-f",
        "f32le",
        "-",
    ],
    capture_output=True,
    check=True,
    timeout=60,
).stdout
waveform = np.frombuffer(decoded, dtype=np.float32)
if len(waveform) > 900 * 16000:
    raise ValueError("Voice is longer than 15 minutes; original retained.")
lang = os.environ.get("MOMENTUM_VOICE_LANGUAGE", "ru")
params = dict(
    vad_filter=True,
    beam_size=5,
    condition_on_previous_text=False,
    temperature=0.0,
    initial_prompt=os.environ.get(
        "MOMENTUM_VOICE_PROMPT", "Momentum, The Hunt Begins."
    )[:300],
    language=None if lang == "auto" else lang,
)
segments, _ = model.transcribe(waveform, **params)
print(" ".join(s.text.strip() for s in segments if s.no_speech_prob < 0.85))
