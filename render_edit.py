"""Offline video renderer; use only your own/authorized footage and audio.
The two approved V7 rhythms are preserved as templates. FFmpeg required."""

import argparse, json, os, random, shutil, subprocess, tempfile, threading
from pathlib import Path
import momentum as m

RENDER_LOCK = threading.Lock()
BASE = {
    "home": {
        "beat": [3, 3, 2, 1, 1, 2, 1.5, 0.5, 1, 1, 1, 1, 1, 1, 1, 2],
        "bpm": 60 / 0.82755,
        "start": 127.524,
        "quote": "one day, i'll call this home.",
        "mono": False,
    },
    "win": {
        "beat": [
            4,
            4,
            2,
            1,
            1,
            1,
            1,
            1,
            1,
            1,
            1,
            1,
            2,
            1.5,
            0.5,
            2,
            1,
            2,
            2,
            1,
            1,
            2,
            2,
            4,
        ],
        "bpm": 60 / 0.44795,
        "start": 10.921,
        "quote": "if i play, i play to win.",
        "mono": True,
    },
}


def ff(*args):
    # FFmpeg duration arguments reject Python scientific notation (e.g. 6.8e-08).
    argv = [f"{v:.6f}" if isinstance(v, float) else str(v) for v in args]
    subprocess.run(
        ["ffmpeg", "-v", "error", "-nostdin", "-y", *argv], check=True, timeout=120
    )


def duration(path):
    return float(
        subprocess.check_output(
            [
                "ffprobe",
                "-v",
                "error",
                "-protocol_whitelist",
                "file,pipe",
                "-format_whitelist",
                "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                "-show_entries",
                "format=duration",
                "-of",
                "csv=p=0",
                str(path),
            ],
            text=True,
        ).strip()
    )


def generate(
    footage,
    music,
    template="home",
    start=None,
    bpm=None,
    quote=None,
    font=None,
    recap=False,
):
    if not shutil.which("ffmpeg") or not shutil.which("ffprobe"):
        raise ValueError("Нужен FFmpeg")
    m.init()
    cfg = BASE[template]
    beats = cfg["beat"]
    beat = 60 / (bpm or cfg["bpm"])
    start = cfg["start"] if start is None else float(start)
    # Quantize cumulative cuts to exact frame boundaries.
    ends = [0]
    cumulative = 0.0
    for b in beats:
        cumulative += float(b) * beat
        ends.append(round(cumulative * 30))
    dur = ends[-1] / 30
    if start < 0 or duration(music) < start + dur:
        raise ValueError("Трек слишком короткий для выбранного отрезка")
    files = [
        p
        for p in Path(footage).iterdir()
        if p.suffix.lower() in {".mp4", ".mov", ".webm", ".mkv"} and p.is_file()
    ]
    import recap_reroll as curated

    files = [f for f in files if curated.editorial_allowed(f)]
    ledger = Path(m.DATA / "render-ledger.json")
    last, recent = curated.rotation_history(m.DATA)
    curated_picks = curated.choose_footage(
        files, ends, last, recent, monochrome=cfg["mono"]
    )
    selected = [p for p, _ in curated_picks]
    text = quote if quote is not None else cfg["quote"]
    if recap:
        a = m.state()["stats"]
        text = f"{a['done']} done.  /  {a['seconds'] // 60} min focus."
    with tempfile.TemporaryDirectory() as td:
        tmp = Path(td)
        (tmp / "quote.txt").write_text(text)
        py = m.ROOT / ".venv" / "bin" / "python"
        if not py.is_file():
            py = Path(__import__("sys").executable)
        subprocess.run(
            [
                str(py),
                str(m.ROOT / "caption_renderer.py"),
                str(tmp / "quote.txt"),
                str(tmp / "caption.png"),
                font or "",
            ],
            check=True,
            capture_output=True,
        )
        for i, p in enumerate(selected):
            frames = ends[i + 1] - ends[i]
            length = frames / 30
            offset = curated_picks[i][1]
            transform = "scale=1024:576:force_original_aspect_ratio=increase,crop=1024:576,setsar=1,fps=30"
            if cfg["mono"]:
                transform += ",hue=s=0"
            # A transparent PNG avoids FFmpeg builds without drawtext (macOS).
            graph = f"[0:v]{transform}[base];[1:v]format=rgba[caption];[base][caption]overlay=0:0:shortest=1[v]"
            ff(
                "-ss",
                offset,
                "-protocol_whitelist",
                "file,pipe",
                "-format_whitelist",
                "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                "-i",
                p,
                "-framerate",
                30,
                "-loop",
                1,
                "-protocol_whitelist",
                "file,pipe",
                "-format_whitelist",
                "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                "-i",
                tmp / "caption.png",
                "-an",
                "-filter_complex",
                graph,
                "-map",
                "[v]",
                "-frames:v",
                frames,
                "-c:v",
                "libx264",
                "-preset",
                "fast",
                "-crf",
                20,
                "-pix_fmt",
                "yuv420p",
                tmp / f"{i:03}.mp4",
            )
        (tmp / "concat.txt").write_text(
            "".join(f"file '{tmp / f'{i:03}.mp4'}'\n" for i in range(len(beats)))
        )
        output = tmp / "result.mp4"
        ff(
            "-f",
            "concat",
            "-safe",
            "0",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "concat,mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            tmp / "concat.txt",
            "-ss",
            start,
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            music,
            "-t",
            dur,
            "-map",
            "0:v:0",
            "-map",
            "1:a:0",
            "-c:v",
            "copy",
            "-c:a",
            "aac",
            "-b:a",
            "192k",
            "-movflags",
            "+faststart",
            output,
        )
        name = (
            ("Recap " if recap else "Momentum ")
            + template
            + " "
            + m.now()[:19].replace(":", "-")
            + ".mp4"
        )
        media = m.add_media(output.read_bytes(), name, "recap" if recap else "focus")
    curated.save_rotation(m.DATA, curated_picks, recent)
    return media


if __name__ == "__main__":
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--footage", required=True)
    p.add_argument("--music", required=True)
    p.add_argument("--template", choices=BASE, default="home")
    p.add_argument("--start", type=float)
    p.add_argument("--bpm", type=float)
    p.add_argument("--quote")
    p.add_argument("--font")
    p.add_argument("--recap", action="store_true")
    a = p.parse_args()
    print(
        json.dumps(
            generate(
                a.footage, a.music, a.template, a.start, a.bpm, a.quote, a.font, a.recap
            ),
            ensure_ascii=False,
        )
    )
