"""Compose a user-owned local clip and a transparent report overlay. Never fetch audio."""

from pathlib import Path
import tempfile, subprocess, shutil, struct, os, re


def render(source: Path, overlay: bytes) -> bytes:
    if not overlay.startswith(b"\x89PNG\r\n\x1a\n") or len(overlay) > 12 * 1024 * 1024:
        raise ValueError("Некорректная PNG-карточка")
    if len(overlay) < 24:
        raise ValueError("Некорректная карточка")
    width, height = struct.unpack(">II", overlay[16:24])
    if (width, height) not in {(1920, 1080), (960, 540)}:
        raise ValueError("Карточка должна иметь формат 16:9")
    if not source.is_file() or source.suffix.lower() not in {".mp4", ".webm", ".mov"}:
        raise ValueError("Видео не найдено")
    ffmpeg = shutil.which("ffmpeg") or (
        "/opt/homebrew/bin/ffmpeg"
        if Path("/opt/homebrew/bin/ffmpeg").is_file()
        else None
    )
    if not ffmpeg:
        raise ValueError("Для экспорта нужен FFmpeg")
    with tempfile.TemporaryDirectory(prefix="momentum-recap-") as tmp:
        tmp = Path(tmp)
        png = tmp / "overlay.png"
        png.write_bytes(overlay)
        out = tmp / "recap.mp4"
        cmd = [
            ffmpeg,
            "-v",
            "error",
            "-nostdin",
            "-y",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            str(source),
            "-framerate",
            "30",
            "-loop",
            "1",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            str(png),
            "-filter_complex",
            "[0:v]scale=1920:1080:force_original_aspect_ratio=increase,crop=1920:1080,setsar=1[bg];[1:v]scale=1920:1080,format=rgba[stat];[bg][stat]overlay=0:0:shortest=1[v]",
            "-map",
            "[v]",
            "-map",
            "0:a?",
            "-c:v",
            "libx264",
            "-preset",
            "fast",
            "-crf",
            "20",
            "-pix_fmt",
            "yuv420p",
            "-c:a",
            "copy",
            "-movflags",
            "+faststart",
            str(out),
        ]
        try:
            subprocess.run(cmd, check=True, timeout=180, capture_output=True)
        except subprocess.CalledProcessError:
            # Convert supplied audio only when its existing codec cannot be muxed in MP4.
            i = cmd.index("-c:a")
            cmd[i + 1] = "aac"
            try:
                subprocess.run(cmd, check=True, timeout=180, capture_output=True)
            except Exception:
                raise ValueError(
                    "Не удалось сохранить видео. Проверь исходный файл."
                ) from None
        except subprocess.TimeoutExpired:
            raise ValueError("Экспорт занял слишком много времени.") from None
        if not out.is_file() or out.stat().st_size > 100 * 1024 * 1024:
            raise ValueError("Не удалось создать видео или файл больше 100 МБ")
        return out.read_bytes()


def from_media(clip_id, overlay):
    import momentum as m
    import render_cache

    # Hold a hard link to the current source for the export; cache rotation
    # can safely evict its catalog entry while FFmpeg is still encoding.
    with tempfile.TemporaryDirectory(prefix="recap-export-hold-", dir=m.DATA) as td:
        with render_cache.GUARD:
            with m.db() as c:
                r = c.execute(
                    "SELECT path FROM media WHERE id=?", (clip_id,)
                ).fetchone()
            if not r or not re.fullmatch(r"[a-f0-9]{32}\.(mp4|mov|webm)", r["path"]):
                raise ValueError("Эдит не найден")
            source = m.safe_data_file("media", r["path"])
            held = Path(td) / r["path"]
            try:
                os.link(source, held)
            except OSError:
                shutil.copyfile(source, held)
        return render(held, overlay)
