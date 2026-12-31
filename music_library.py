"""Private authorized local music and footage. Spotify URLs are bookmarks, never audio downloads."""

from pathlib import Path
import urllib.parse, re, os


def init(c):
    c.execute(
        "CREATE TABLE IF NOT EXISTS music_tracks(id TEXT PRIMARY KEY,name TEXT NOT NULL,path TEXT,link TEXT,kind TEXT NOT NULL,created TEXT NOT NULL)"
    )
    if "source_key" not in {
        r["name"] for r in c.execute("PRAGMA table_info(music_tracks)")
    }:
        c.execute("ALTER TABLE music_tracks ADD COLUMN source_key TEXT")
    c.execute(
        "CREATE UNIQUE INDEX IF NOT EXISTS music_tracks_source ON music_tracks(source_key) WHERE source_key IS NOT NULL"
    )
    if "archived_at" not in {
        r["name"] for r in c.execute("PRAGMA table_info(music_tracks)")
    }:
        c.execute("ALTER TABLE music_tracks ADD COLUMN archived_at TEXT")


def rows():
    import momentum as m

    with m.db() as c:
        return m.rows(
            c,
            "SELECT * FROM music_tracks WHERE archived_at IS NULL ORDER BY created DESC",
        )


def remove(track_id):
    """Hide the track from library and all new renders. Keep the local file
    recoverable, and don't break a render that already opened it."""
    import momentum as m

    if not isinstance(track_id, str) or not re.fullmatch(
        r"[a-zA-Z0-9_-]{1,80}", track_id
    ):
        raise ValueError("Неверный трек")
    with m.db() as c:
        c.execute("BEGIN IMMEDIATE")
        row = c.execute(
            "SELECT id FROM music_tracks WHERE id=?", (track_id,)
        ).fetchone()
        if not row:
            raise ValueError("Трек не найден")
        c.execute(
            "UPDATE music_tracks SET archived_at=COALESCE(archived_at,?) WHERE id=?",
            (m.now(), track_id),
        )
    return {"ok": True, "id": track_id}


AUDIO_EXTENSIONS = {".mp3", ".m4a", ".wav", ".flac", ".ogg", ".aac", ".aiff", ".opus"}


def generic_name(name):
    stem = Path(str(name or "")).stem.strip().casefold()
    return (
        not stem
        or bool(
            re.fullmatch(
                r"(?:track|audio|file|music|telegram[-_ ]?track|telegram[-_ ]?audio|трек(?:[ _-]+telegram)?|аудио|музыка)(?:[ _.-]*\(?\d+\)?)?",
                stem,
            )
        )
        or bool(re.fullmatch(r"[a-f0-9]{20,}", stem))
    )


def display_filename(title, performer, extension):
    title = str(title or "").strip()
    performer = str(performer or "").strip()
    if not title:
        return None
    if title.casefold() == performer.casefold():
        performer = ""
    if performer and performer.casefold() not in title.casefold():
        title += " - " + performer
    # Keep display names human-readable while avoiding path separators and controls.
    title = re.sub(r"[\x00-\x1f\x7f/\\]+", " - ", title).strip(" .")
    if extension not in AUDIO_EXTENSIONS:
        raise ValueError("Неподдерживаемое расширение аудио")
    if Path(title).suffix.lower() in AUDIO_EXTENSIONS:
        title = Path(title).stem
    return title[: 180 - len(extension)].rstrip() + extension if title else None


def embedded_audio_name(path, extension):
    import json, subprocess, shutil

    executable = shutil.which("ffprobe") or "/opt/homebrew/bin/ffprobe"
    try:
        proc = subprocess.run(
            [
                executable,
                "-v",
                "error",
                "-show_entries",
                "format_tags=title,artist,album_artist",
                "-of",
                "json",
                str(path),
            ],
            capture_output=True,
            timeout=8,
            check=True,
        )
        tags = {
            str(k).casefold(): v
            for k, v in json.loads(proc.stdout)
            .get("format", {})
            .get("tags", {})
            .items()
        }
        title = tags.get("title", "")
        if generic_name(title):
            return None
        return display_filename(
            title, tags.get("artist") or tags.get("album_artist"), extension
        )
    except (OSError, ValueError, TypeError, subprocess.SubprocessError):
        return None


def repair_telegram_names():
    import momentum as m

    changed = []
    for track in rows():
        if (
            track["kind"] != "local"
            or not str(track.get("source_key") or "").startswith("tg-music:")
            or not generic_name(track["name"])
        ):
            continue
        rel = track.get("path") or ""
        if not re.fullmatch(r"[a-f0-9]{32}\.[a-z0-9]{1,8}", rel):
            continue
        extension = Path(rel).suffix.lower()
        name = embedded_audio_name(m.DATA / "music" / rel, extension)
        if name:
            with m.db() as c:
                result = c.execute(
                    "UPDATE music_tracks SET name=? WHERE id=? AND name=?",
                    (name, track["id"], track["name"]),
                )
                if result.rowcount:
                    changed.append(name)
    return changed


def find_source(source_key):
    import momentum as m

    with m.db() as c:
        r = c.execute(
            "SELECT * FROM music_tracks WHERE source_key=?", (source_key,)
        ).fetchone()
        return dict(r) if r else None


def add_local(data, name, source_key=None):
    import momentum as m

    allowed = {".mp3", ".m4a", ".wav", ".flac", ".ogg", ".aac", ".aiff", ".opus"}
    if Path(name).suffix.lower() not in allowed:
        raise ValueError("Поддерживаются MP3, M4A, WAV, FLAC, OGG, AAC, AIFF")
    if not data:
        raise ValueError("Аудиофайл пуст")
    (m.DATA / "music").mkdir(exist_ok=True)
    file = None
    try:
        with m.db() as c:
            c.execute("BEGIN IMMEDIATE")
            if source_key:
                existing = c.execute(
                    "SELECT * FROM music_tracks WHERE source_key=?", (source_key,)
                ).fetchone()
                if existing:
                    return dict(existing)
            f = m.attach_bytes(data, name, "audio/mpeg", "music")
            file = m.DATA / "music" / f["attachment"]
            row = {
                "id": m.uid(),
                "name": f["attachment_name"],
                "path": f["attachment"],
                "link": None,
                "kind": "local",
                "created": m.now(),
                "source_key": source_key,
            }
            c.execute(
                "INSERT INTO music_tracks(id,name,path,link,kind,created,source_key) VALUES(:id,:name,:path,:link,:kind,:created,:source_key)",
                row,
            )
        return row
    except Exception:
        if file:
            file.unlink(missing_ok=True)
        raise


def add_link(link, name=""):
    import momentum as m

    u = urllib.parse.urlsplit(link.strip())
    if (
        u.scheme != "https"
        or u.hostname != "open.spotify.com"
        or u.username
        or u.password
        or u.port is not None
    ):
        raise ValueError("Нужна обычная ссылка open.spotify.com на песню или плейлист")
    match = re.fullmatch(r"/(track|playlist)/([a-zA-Z0-9]{10,40})/?", u.path)
    if not match:
        raise ValueError("Нужна ссылка на песню или плейлист Spotify")
    canonical = "https://open.spotify.com/" + match.group(1) + "/" + match.group(2)
    row = {
        "id": m.uid(),
        "name": m.clean(name, 140)
        or ("Spotify · трек" if match.group(1) == "track" else "Spotify · плейлист"),
        "path": None,
        "link": canonical,
        "kind": "link",
        "created": m.now(),
    }
    with m.db() as c:
        existing = c.execute(
            "SELECT * FROM music_tracks WHERE link=?", (canonical,)
        ).fetchone()
        if existing:
            if existing["archived_at"] is not None:
                c.execute(
                    "UPDATE music_tracks SET archived_at=NULL WHERE id=?",
                    (existing["id"],),
                )
                return dict(
                    c.execute(
                        "SELECT * FROM music_tracks WHERE id=?", (existing["id"],)
                    ).fetchone()
                )
            return dict(existing)
        c.execute(
            "INSERT INTO music_tracks(id,name,path,link,kind,created) VALUES(:id,:name,:path,:link,:kind,:created)",
            row,
        )
    return row


def add_footage(data, name, category="auto"):
    import footage_import

    return footage_import.import_video(data, name, category)


def footage_count():
    import momentum as m

    root = m.DATA / "footage"
    import editorial_catalog

    approved = editorial_catalog.entries(m.DATA)
    return (
        sum(
            1
            for p in root.iterdir()
            if p.is_file()
            and p.suffix.lower() in {".mp4", ".mov", ".webm", ".mkv"}
            and (approved is None or p.name in approved)
        )
        if root.is_dir()
        else 0
    )


def generate(data):
    import momentum as m, render_edit

    with m.db() as c:
        track = c.execute(
            "SELECT * FROM music_tracks WHERE id=? AND kind='local' AND archived_at IS NULL",
            (data.get("track_id"),),
        ).fetchone()
    if not track or not track["path"]:
        raise ValueError(
            "Для монтажа импортируй собственный аудиофайл; ссылка Spotify не является аудиофайлом."
        )
    path = track["path"]
    if not re.fullmatch(r"[a-f0-9]{32}\.[a-z0-9]{1,8}", path):
        raise ValueError("Неверный аудиофайл")
    template = data.get("template", "home")
    if template not in render_edit.BASE:
        raise ValueError("Неизвестный шаблон")
    start = float(data["start"]) if data.get("start") not in (None, "") else None
    bpm = float(data["bpm"]) if data.get("bpm") not in (None, "") else None
    if bpm is not None and not 30 <= bpm <= 250:
        raise ValueError("Темп от 30 до 250 BPM")
    if start is not None and start < 0:
        raise ValueError("Старт не может быть отрицательным")
    with render_edit.RENDER_LOCK:
        return render_edit.generate(
            m.DATA / "footage",
            m.DATA / "music" / path,
            template,
            start,
            bpm,
            m.clean(data.get("quote"), 160) or None,
            recap=bool(data.get("recap")),
        )
