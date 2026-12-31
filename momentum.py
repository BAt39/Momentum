"""Momentum: private, single-user, local-first workspace. Python 3.10+."""

import hmac, hashlib, stat, socket, argparse, base64, datetime as dt, json, mimetypes, os, re, secrets, sqlite3, threading, time, urllib.parse, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from zoneinfo import ZoneInfo
from contextlib import contextmanager

import sys

if __name__ == "__main__":
    sys.modules["momentum"] = sys.modules[__name__]
ROOT = Path(__file__).resolve().parent
DATA = Path(os.environ.get("MOMENTUM_DATA", str(ROOT / "data"))).resolve()
WEB = ROOT / "web"
ZONE = ZoneInfo(os.environ.get("MOMENTUM_TZ", "Europe/Berlin"))
KINDS = {"task", "idea", "note", "inbox"}


def now():
    return dt.datetime.now(ZONE).isoformat(timespec="seconds")


def today():
    return dt.datetime.now(ZONE).date().isoformat()


def touch():
    return dt.datetime.now(ZONE).isoformat(timespec="microseconds")


def uid():
    return uuid.uuid4().hex[:12]


def clean(v, n=12000):
    return str(v or "").strip()[:n]


def note_body(v):
    text = str(v or "")
    if len(text) > 120000:
        raise ValueError("Заметка слишком длинная — максимум 120 000 символов")
    return text


def safe_data_file(folder, name):
    if folder not in {"files", "media", "music", "footage"} or not re.fullmatch(
        r"[a-f0-9]{32}\.[a-z0-9]{1,8}", str(name)
    ):
        raise ValueError("Invalid media path")
    directory = DATA / folder
    path = directory / str(name)
    if (
        directory.is_symlink()
        or path.is_symlink()
        or path.resolve().parent != directory.resolve()
        or not path.is_file()
    ):
        raise ValueError("File not found")
    return path


def api_key():
    path = DATA / ".api-key"
    if not path.exists():
        try:
            fd = os.open(
                path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o600
            )
            with os.fdopen(fd, "w") as f:
                f.write(secrets.token_hex(32))
        except FileExistsError:
            pass
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, "r") as f:
        info = os.fstat(f.fileno())
        if (
            not stat.S_ISREG(info.st_mode)
            or info.st_uid != os.getuid()
            or info.st_mode & 0o077
        ):
            raise RuntimeError("Unsafe local API key permissions")
        value = f.read().strip()
    if not re.fullmatch(r"[0-9a-f]{64}", value):
        raise RuntimeError("Invalid local API key")
    return value


def init():
    DATA.mkdir(parents=True, exist_ok=True, mode=0o700)
    DATA.chmod(0o700)
    for folder in ("files", "media", "music", "footage"):
        directory = DATA / folder
        if directory.is_symlink():
            raise RuntimeError("Unsafe data directory")
        directory.mkdir(exist_ok=True, mode=0o700)
        directory.chmod(0o700)
    api_key()
    with db() as c:
        c.executescript("""
        CREATE TABLE IF NOT EXISTS projects(id TEXT PRIMARY KEY,name TEXT NOT NULL COLLATE NOCASE UNIQUE,color TEXT NOT NULL DEFAULT '#a8bbab',created TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS entries(id TEXT PRIMARY KEY,kind TEXT NOT NULL,title TEXT NOT NULL,body TEXT NOT NULL DEFAULT '',project TEXT REFERENCES projects(id) ON DELETE SET NULL,due TEXT,created TEXT NOT NULL,completed TEXT,source TEXT NOT NULL DEFAULT 'desktop',original TEXT NOT NULL DEFAULT '',source_key TEXT UNIQUE,attachment TEXT,attachment_name TEXT,attachment_type TEXT);
        CREATE TABLE IF NOT EXISTS sessions(id TEXT PRIMARY KEY,entry TEXT REFERENCES entries(id) ON DELETE SET NULL,started TEXT NOT NULL,finished TEXT NOT NULL,seconds INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS config(key TEXT PRIMARY KEY,value TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS media(id TEXT PRIMARY KEY,name TEXT NOT NULL,path TEXT NOT NULL,theme TEXT NOT NULL,created TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS entry_files(id TEXT PRIMARY KEY,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,attachment TEXT NOT NULL,attachment_name TEXT NOT NULL,attachment_type TEXT NOT NULL,caption TEXT NOT NULL DEFAULT '',source_key TEXT UNIQUE,created TEXT NOT NULL,UNIQUE(entry_id,attachment));
        CREATE TABLE IF NOT EXISTS telegram_links(bot TEXT NOT NULL,chat INTEGER NOT NULL,message INTEGER NOT NULL,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,PRIMARY KEY(bot,chat,message));
        CREATE TABLE IF NOT EXISTS telegram_albums(bot TEXT NOT NULL,chat INTEGER NOT NULL,group_id TEXT NOT NULL,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,caption_seen INTEGER NOT NULL DEFAULT 0,receipt INTEGER,PRIMARY KEY(bot,chat,group_id));
        CREATE TABLE IF NOT EXISTS project_versions(id TEXT PRIMARY KEY,project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,label TEXT NOT NULL COLLATE NOCASE,title TEXT NOT NULL DEFAULT '',description TEXT NOT NULL DEFAULT '',created TEXT NOT NULL,UNIQUE(project_id,label));
        CREATE TABLE IF NOT EXISTS project_events(id TEXT PRIMARY KEY,project_id TEXT NOT NULL REFERENCES projects(id) ON DELETE CASCADE,version_id TEXT REFERENCES project_versions(id) ON DELETE SET NULL,entry_id TEXT REFERENCES entries(id) ON DELETE SET NULL,action TEXT NOT NULL,title TEXT NOT NULL,created TEXT NOT NULL,before_json TEXT,after_json TEXT);
        CREATE INDEX IF NOT EXISTS project_events_project_date ON project_events(project_id,created);



        """)
        if "deleted_at" not in {
            row["name"] for row in c.execute("PRAGMA table_info(entries)")
        }:
            c.execute("ALTER TABLE entries ADD COLUMN deleted_at TEXT")
        if "version_id" not in {
            row["name"] for row in c.execute("PRAGMA table_info(entries)")
        }:
            c.execute(
                "ALTER TABLE entries ADD COLUMN version_id TEXT REFERENCES project_versions(id) ON DELETE SET NULL"
            )
        if "priority" not in {
            row["name"] for row in c.execute("PRAGMA table_info(entries)")
        }:
            c.execute(
                "ALTER TABLE entries ADD COLUMN priority INTEGER NOT NULL DEFAULT 3 CHECK(priority BETWEEN 1 AND 5)"
            )
        if "active_version" not in {
            row["name"] for row in c.execute("PRAGMA table_info(projects)")
        }:
            c.execute("ALTER TABLE projects ADD COLUMN active_version TEXT")
        if "aliases" not in {
            row["name"] for row in c.execute("PRAGMA table_info(projects)")
        }:
            c.execute(
                "ALTER TABLE projects ADD COLUMN aliases TEXT NOT NULL DEFAULT ''"
            )
        __import__("music_library").init(c)
        __import__("note_tools").init(c)
        __import__("calendar_tools").init(c)
        __import__("canvas_tools").init(c)
        __import__("recurring_tasks").init(c)
        __import__("render_cache").init(c)

        c.execute(
            "INSERT OR IGNORE INTO entry_files(id,entry_id,attachment,attachment_name,attachment_type,caption,created) SELECT 'legacy-'||id,id,attachment,COALESCE(attachment_name,'Вложение'),COALESCE(attachment_type,'application/octet-stream'),'',created FROM entries WHERE attachment IS NOT NULL"
        )
        if not c.execute("SELECT 1 FROM config WHERE key='csrf'").fetchone():
            c.execute(
                "INSERT INTO config VALUES('csrf',?)", (secrets.token_urlsafe(32),)
            )
    if not config("starter_imported"):
        for path, theme in [
            (ROOT / "starter-media/01-Call-This-Home.mp4", "focus"),
            (ROOT / "starter-media/02-Play-To-Win.mp4", "recap"),
        ]:
            if path.is_file():
                add_media(path.read_bytes(), path.name, theme)
        set_config("starter_imported", "1")


@contextmanager
def db():
    c = sqlite3.connect(DATA / "momentum.sqlite3", timeout=10)
    c.row_factory = sqlite3.Row
    c.execute("PRAGMA foreign_keys=ON")
    c.execute("PRAGMA journal_mode=WAL")
    try:
        yield c
        c.commit()
    except Exception:
        c.rollback()
        raise
    finally:
        c.close()


def config(key, default=None):
    with db() as c:
        r = c.execute("SELECT value FROM config WHERE key=?", (key,)).fetchone()
        return r["value"] if r else default


def set_config(key, value):
    with db() as c:
        c.execute(
            "INSERT INTO config VALUES(?,?) ON CONFLICT(key) DO UPDATE SET value=excluded.value",
            (key, str(value)),
        )


def rows(c, sql, args=()):
    return [dict(x) for x in c.execute(sql, args)]


def projects():
    with db() as c:
        return rows(c, "SELECT * FROM projects ORDER BY created")


def clean_aliases(value):
    aliases = []
    for raw in re.split(r"[,;\n]", clean(value, 500)):
        a = raw.strip()
        if a and a.casefold() not in {x.casefold() for x in aliases}:
            aliases.append(a[:40])
    return ", ".join(aliases[:10])


def new_project(name, color="#a5c1a8", aliases=""):
    name = clean(name, 80)
    if not name:
        raise ValueError("Название проекта обязательно")
    if not re.fullmatch(r"#[0-9a-fA-F]{6}", color):
        color = "#a5c1a8"
    with db() as c:
        existing = c.execute(
            "SELECT * FROM projects WHERE name=? COLLATE NOCASE", (name,)
        ).fetchone()
        if existing:
            return dict(existing)
        p = {
            "id": uid(),
            "name": name,
            "color": color,
            "created": now(),
            "aliases": clean_aliases(aliases),
        }
        c.execute(
            "INSERT INTO projects(id,name,color,created,aliases) VALUES(:id,:name,:color,:created,:aliases)",
            p,
        )
        __import__("project_history").append(
            c, p["id"], None, None, "project_created", name, None, {"name": name}
        )
    return p


def patch_project(id, data):
    name = clean(data.get("name"), 80)
    color = clean(data.get("color"), 7)
    if not name or not re.fullmatch(r"#[0-9a-fA-F]{6}", color):
        raise ValueError("Проверь название и цвет проекта")
    with db() as c:
        old = c.execute("SELECT * FROM projects WHERE id=?", (id,)).fetchone()
        if not old:
            raise ValueError("Проект не найден")
        aliases = (
            clean_aliases(data["aliases"]) if "aliases" in data else old["aliases"]
        )
        if old["name"] != name or old["color"] != color or old["aliases"] != aliases:
            c.execute(
                "UPDATE projects SET name=?,color=?,aliases=? WHERE id=?",
                (name, color, aliases, id),
            )
            __import__("project_history").append(
                c,
                id,
                old["active_version"],
                None,
                "project_edited",
                name,
                {"name": old["name"], "color": old["color"], "aliases": old["aliases"]},
                {"name": name, "color": color, "aliases": aliases},
            )
        return dict(c.execute("SELECT * FROM projects WHERE id=?", (id,)).fetchone())


def valid_due(s):
    if not s:
        return None
    return dt.date.fromisoformat(str(s)).isoformat()


PRIORITY_LABELS = {
    1: "Когда будет время",
    2: "Низкий",
    3: "Обычный",
    4: "Высокий",
    5: "Критичный",
}
PRIORITY_WORDS = {
    "1": 1,
    "один": 1,
    "одна": 1,
    "первый": 1,
    "2": 2,
    "два": 2,
    "две": 2,
    "второй": 2,
    "3": 3,
    "три": 3,
    "третий": 3,
    "4": 4,
    "четыре": 4,
    "четвёртый": 4,
    "четвертый": 4,
    "5": 5,
    "пять": 5,
    "пятый": 5,
}
_PRIORITY_NUMBER = re.compile(
    r"(?<!\w)(?:приоритет|важность|priority)\s*(?:[:=—-]\s*)?(?:номер\s+)?("
    + "|".join(PRIORITY_WORDS)
    + r")(?:\s*(?:из|/)\s*(?:5|пяти|пять))?(?!\w)|(?<!\w)#p([1-5])(?!\w)",
    re.I,
)
_PRIORITY_WORD = re.compile(
    r"(?<!\w)(?:приоритет|важность)\s*(?:[:=—-]\s*)?(максимальн\w*|критич\w*|срочн\w*|высок\w*|важн\w*|обычн\w*|средн\w*|низк\w*|минимальн\w*)(?!\w)",
    re.I,
)
# Spoken priority metadata: explicit numbers win over descriptive anchors. Bare
# adjectives are consumed only as a stand-alone marker, not as content such as
# "важный документ" or "важная встреча".  Source transcript remains immutable.
_URGENT = re.compile(r"(?<!\w)(?:не\s+срочно|срочно|несрочно)(?!\w)", re.I)
_IMPORTANT_PREFIX = re.compile(
    r"^(?P<anchor>\s*(?:(?:очень|особенно|крайне)\s+)?(?:важно|важн(?:ая|ый|ое)\s+(?:задача|задачу|задание)|важн(?:ая|ый|ое)(?=\s*[,.:;!?—-])|important|very important))(?=\s|[,:.!?—-]|$)[ ,:—-]*",
    re.I,
)
_IMPORTANT_SUFFIX = re.compile(
    r"(?:^|(?<=[,.;:!?])\s*|(?<=\s))(?P<anchor>(?:(?:это|очень|особенно|крайне)\s+)*(?:важно|важный|важная|важное|important))\s*[.!?]*\s*$",
    re.I,
)


def valid_priority(value):
    if isinstance(value, bool) or str(value) not in {"1", "2", "3", "4", "5"}:
        raise ValueError("Приоритет должен быть от 1 до 5")
    return int(value)


def parse_priority(line):
    """Return priority and clean task text, preserving semantically meaningful words."""
    numerical = list(_PRIORITY_NUMBER.finditer(line))
    descriptive = list(_PRIORITY_WORD.finditer(line))
    urgent = list(_URGENT.finditer(line))
    level = None
    if numerical:
        m = numerical[-1]
        level = PRIORITY_WORDS[(m.group(1) or m.group(2)).casefold()]
    elif descriptive:
        w = descriptive[-1].group(1).lower()
        level = (
            5
            if w.startswith(("максимальн", "критич", "срочн"))
            else 4
            if w.startswith(("высок", "важн"))
            else 2
            if w.startswith("низк")
            else 1
            if w.startswith("минимальн")
            else 3
        )
    elif urgent:
        level = 5 if urgent[-1].group().lower() == "срочно" else 2
    text = _PRIORITY_NUMBER.sub("", line)
    text = _PRIORITY_WORD.sub("", text)
    text = _URGENT.sub("", text)
    # An emphasis marker may occur before or after actual instructions.
    emphasis = []
    while True:
        m = _IMPORTANT_PREFIX.search(text)
        if m:
            emphasis.append(m.group("anchor"))
            text = text[m.end() :]
            continue
        m = _IMPORTANT_SUFFIX.search(text)
        if m:
            emphasis.append(m.group("anchor"))
            text = text[: m.start()]
            continue
        break
    if emphasis and level is None:
        level = (
            5
            if any(re.search(r"очень|крайне|особенно|very", a, re.I) for a in emphasis)
            else 4
        )
    if level is None:
        return None, line
    # Clean punctuation left by removing a trailing/embedded metadata clause.
    text = re.sub(r"[ \t]+([,.;:!?])", r"\1", text)
    text = re.sub(r"([,;:])(?:\s*[,;:.])+", r"\1", text)
    text = re.sub(r"([.!?])(?:\s*[.!?])+", r"\1", text)
    text = re.sub(r"[ \t]{2,}", " ", text).strip(" ,;:—-.")
    return level, text


def task_order_key(e):
    return (
        bool(e.get("completed")),
        -e.get("priority", 3) if e.get("kind") == "task" else 0,
        e.get("due") or "9999",
        e.get("created") or "",
        e.get("id") or "",
    )


def add_entry(data):
    kind = data.get("kind", "inbox")
    if kind not in KINDS:
        raise ValueError("Неизвестный тип")
    e = {
        "id": uid(),
        "kind": kind,
        "title": clean(data.get("title"), 240),
        "body": note_body(data.get("body"))
        if kind == "note"
        else clean(data.get("body")),
        "project": data.get("project") or None,
        "due": valid_due(data.get("due")),
        "created": now(),
        "completed": None,
        "source": clean(data.get("source", "desktop"), 50),
        "original": clean(data.get("original")),
        "source_key": data.get("source_key"),
        "attachment": data.get("attachment"),
        "attachment_name": data.get("attachment_name"),
        "attachment_type": data.get("attachment_type"),
    }
    e["priority"] = valid_priority(data.get("priority", 3)) if kind == "task" else 3
    if not e["title"]:
        raise ValueError("Добавь заголовок")
    with db() as c:
        if "recurrence" in data:
            c.execute("BEGIN IMMEDIATE")
        if e["source_key"]:
            existing = c.execute(
                "SELECT * FROM entries WHERE source_key=?", (e["source_key"],)
            ).fetchone()
            if existing:
                return dict(existing)
        hist = __import__("project_history")
        e["version_id"] = (
            hist.validate(c, e["project"], data["version_id"])
            if "version_id" in data
            else hist.active(c, e["project"])
        )
        c.execute(
            "INSERT INTO entries(id,kind,title,body,project,due,created,completed,source,original,source_key,attachment,attachment_name,attachment_type,version_id,priority) VALUES(:id,:kind,:title,:body,:project,:due,:created,:completed,:source,:original,:source_key,:attachment,:attachment_name,:attachment_type,:version_id,:priority)",
            e,
        )
        if e["kind"] == "note":
            note_folder = __import__("note_tools").validate(c, data.get("note_folder"))
            c.execute(
                "UPDATE entries SET note_folder=?,pinned=?,updated_at=? WHERE id=?",
                (note_folder, int(bool(data.get("pinned"))), touch(), e["id"]),
            )
            e.update(
                {
                    "note_folder": note_folder,
                    "pinned": int(bool(data.get("pinned"))),
                    "updated_at": c.execute(
                        "SELECT updated_at FROM entries WHERE id=?", (e["id"],)
                    ).fetchone()["updated_at"],
                }
            )
        if e["attachment"]:
            insert_attachment(c, e["id"], e)
        if "recurrence" in data:
            if kind == "task":
                __import__("recurring_tasks").configure_entry(
                    c, e["id"], data["recurrence"]
                )
            elif data["recurrence"].get("enabled"):
                raise ValueError("Повторять можно только задачи")
            e.update(
                dict(
                    c.execute("SELECT * FROM entries WHERE id=?", (e["id"],)).fetchone()
                )
            )
        hist.append(
            c,
            e["project"],
            e["version_id"],
            e["id"],
            "entry_created",
            e["title"],
            None,
            hist.snapshot(e),
        )
    return e


def insert_attachment(c, entry_id, att, caption="", source_key=None):
    if not re.fullmatch(r"[a-f0-9]{32}\.[a-z0-9]{1,8}", str(att.get("attachment", ""))):
        raise ValueError("Неверное вложение")
    safe_data_file("files", att["attachment"])
    inserted = c.execute(
        "INSERT OR IGNORE INTO entry_files VALUES(?,?,?,?,?,?,?,?)",
        (
            uid(),
            entry_id,
            att["attachment"],
            clean(att.get("attachment_name"), 180) or "Вложение",
            clean(att.get("attachment_type"), 100) or "application/octet-stream",
            clean(caption),
            source_key,
            now(),
        ),
    )
    c.execute(
        "UPDATE entries SET attachment=COALESCE(attachment,?),attachment_name=COALESCE(attachment_name,?),attachment_type=COALESCE(attachment_type,?) WHERE id=?",
        (
            att["attachment"],
            att.get("attachment_name"),
            att.get("attachment_type"),
            entry_id,
        ),
    )
    if inserted.rowcount:
        e = c.execute(
            "SELECT project,version_id,title FROM entries WHERE id=?", (entry_id,)
        ).fetchone()
        __import__("project_history").append(
            c,
            e["project"],
            e["version_id"],
            entry_id,
            "attachment_added",
            e["title"],
            None,
            {"file": att.get("attachment_name", "Вложение")},
        )


def attach_to_entry(entry_id, att, caption="", source_key=None):
    with db() as c:
        if not c.execute("SELECT 1 FROM entries WHERE id=?", (entry_id,)).fetchone():
            raise ValueError("Запись не найдена")
        insert_attachment(c, entry_id, att, caption, source_key)


def attachment_seen(source_key):
    with db() as c:
        return bool(
            c.execute(
                "SELECT 1 FROM entry_files WHERE source_key=?", (source_key,)
            ).fetchone()
        )


def link_telegram(chat, message, entry_id):
    bot = config("telegram_username", "")
    with db() as c:
        c.execute(
            "INSERT OR REPLACE INTO telegram_links VALUES(?,?,?,?)",
            (bot, int(chat), int(message), entry_id),
        )


def clear_telegram_link(chat, message):
    bot = config("telegram_username", "")
    with db() as c:
        c.execute(
            "DELETE FROM telegram_links WHERE bot=? AND chat=? AND message=?",
            (bot, int(chat), int(message)),
        )


def telegram_link(chat, message):
    bot = config("telegram_username", "")
    with db() as c:
        r = c.execute(
            "SELECT entry_id FROM telegram_links WHERE bot=? AND chat=? AND message=?",
            (bot, int(chat), int(message)),
        ).fetchone()
        return r["entry_id"] if r else None


def patch_entry(id, data):
    fields = {}
    for k in ("kind", "title", "body", "project", "due", "done"):
        if k not in data:
            continue
        v = data[k]
        if k == "kind" and v not in KINDS:
            raise ValueError("Неизвестный тип")
        if k == "title":
            v = clean(v, 240)
            if not v:
                raise ValueError("Пустой заголовок")
        if k == "body":
            v = str(v or "")
        if k == "project":
            v = v or None
        if k == "due":
            v = valid_due(v)
        if k == "done":
            k = "completed"
            v = bool(v)
        fields[k] = v
    with db() as c:
        if "recurrence" in data:
            c.execute("BEGIN IMMEDIATE")
        hist = __import__("project_history")
        old = c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        if old is None:
            raise ValueError("Запись не найдена")
        __import__("recurring_tasks").guard_entry(c, id, data, fields)
        if (
            "expected_updated_at" in data
            and data["expected_updated_at"] != old["updated_at"]
        ):
            raise ValueError(
                "Заметка изменилась в другом окне или Telegram. Обнови её перед сохранением."
            )
        if "note_folder" in data:
            fields["note_folder"] = __import__("note_tools").validate(
                c, data["note_folder"]
            )
        if "pinned" in data:
            fields["pinned"] = int(bool(data["pinned"]))
        if fields.get("kind", old["kind"]) != "note":
            if old["note_folder"]:
                fields["note_folder"] = None
            if old["pinned"]:
                fields["pinned"] = 0
        target_kind = fields.get("kind", old["kind"])
        if "body" in fields:
            fields["body"] = (
                note_body(fields["body"])
                if target_kind == "note"
                else clean(fields["body"])
            )
        if target_kind == "task" and "priority" in data:
            fields["priority"] = valid_priority(data["priority"])
        elif target_kind != "task" and old["priority"] != 3:
            fields["priority"] = 3
        project = fields.get("project", old["project"])
        if "completed" in fields:
            fields["completed"] = (
                (old["completed"] or now()) if fields["completed"] else None
            )
        if "version_id" in data:
            fields["version_id"] = hist.validate(
                c, project, data.get("version_id") or None
            )
        elif project != old["project"]:
            fields["version_id"] = hist.active(c, project)
        if fields:
            if any(fields[k] != old[k] for k in fields):
                fields["updated_at"] = touch()
            c.execute(
                "UPDATE entries SET "
                + ",".join(k + "=?" for k in fields)
                + " WHERE id=?",
                (*fields.values(), id),
            )
        if "recurrence" in data:
            if target_kind == "task":
                __import__("recurring_tasks").configure_entry(c, id, data["recurrence"])
            elif data["recurrence"].get("enabled"):
                raise ValueError("Повторять можно только задачи")
        r = c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        hist.changed(c, old, r)
        return dict(r)


def trash_entry(id):
    with db() as c:
        __import__("recurring_tasks").guard_trash(c, id)
        old = c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        if not old:
            raise ValueError("Запись не найдена")
        if old["deleted_at"]:
            return
        c.execute("UPDATE entries SET deleted_at=? WHERE id=?", (now(), id))
        __import__("project_history").changed(
            c, old, c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        )


def restore_entry(id):
    with db() as c:
        old = c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        if not old:
            raise ValueError("Запись не найдена")
        if not old["deleted_at"]:
            return
        c.execute("UPDATE entries SET deleted_at=NULL WHERE id=?", (id,))
        __import__("project_history").changed(
            c, old, c.execute("SELECT * FROM entries WHERE id=?", (id,)).fetchone()
        )


def trash_entries():
    with db() as c:
        return rows(
            c,
            "SELECT * FROM entries WHERE deleted_at IS NOT NULL ORDER BY deleted_at DESC",
        )


def album(chat, group):
    bot = config("telegram_username", "")
    with db() as c:
        r = c.execute(
            "SELECT * FROM telegram_albums WHERE bot=? AND chat=? AND group_id=?",
            (bot, int(chat), str(group)),
        ).fetchone()
        return dict(r) if r else None


def album_create(chat, group, eid, caption_seen):
    bot = config("telegram_username", "")
    with db() as c:
        c.execute(
            "INSERT OR IGNORE INTO telegram_albums(bot,chat,group_id,entry_id,caption_seen) VALUES(?,?,?,?,?)",
            (bot, int(chat), str(group), eid, int(caption_seen)),
        )


def album_update(chat, group, caption_seen=None, receipt=None):
    bot = config("telegram_username", "")
    with db() as c:
        if caption_seen is not None:
            c.execute(
                "UPDATE telegram_albums SET caption_seen=? WHERE bot=? AND chat=? AND group_id=?",
                (int(caption_seen), bot, int(chat), str(group)),
            )
        if receipt is not None:
            c.execute(
                "UPDATE telegram_albums SET receipt=? WHERE bot=? AND chat=? AND group_id=?",
                (int(receipt), bot, int(chat), str(group)),
            )


def attach_bytes(content, name, typ, category="files"):
    if len(content) > 80 * 1024 * 1024:
        raise ValueError("Файл слишком большой")
    suffix = Path(name).suffix.lower()
    if not re.fullmatch(r"\.[a-z0-9]{1,8}", suffix):
        suffix = ".bin"
    ident = uuid.uuid4().hex + suffix
    if category not in {"files", "media", "music", "footage"}:
        raise ValueError("Invalid attachment category")
    fd = os.open(
        DATA / category / ident,
        os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW,
        0o600,
    )
    with os.fdopen(fd, "wb") as file:
        file.write(content)
    return {
        "attachment": ident,
        "attachment_name": clean(Path(name).name, 180),
        "attachment_type": typ,
    }


def auto_title(line, kind, project_name=None):
    """Short phrase, not a quoted transcript. Works deterministically offline."""
    t = clean(line, 12000)
    t = re.sub(
        r"^(?:(?:ну|вот|короче|смотри|так|значит|слушай|пожалуйста)\b[\s,.:—-]*)+",
        "",
        t,
        flags=re.I,
    )
    t = re.sub(
        r"^(?:(?:запиши|записать|добавь|сохрани|запомни)\s+(?:мне\s+)?(?:пожалуйста\s+)?|(?:я\s+)?(?:хочу|планирую)\s+(?:чтобы\s+)?)",
        "",
        t,
        flags=re.I,
    )
    t = re.sub(
        r"^(?:иде[яюи]|заметк[ауи]|задач[ауи]|задание|сегодня|завтра|послезавтра|idea|note|task|today|tomorrow)\b[\s:—,-]*",
        "",
        t,
        flags=re.I,
    )
    if project_name:
        t = re.sub(
            r"^(?:для|в|по)\s+(?:проект[ае]?\s+)?"
            + re.escape(project_name)
            + r"\b[\s:—,-]*",
            "",
            t,
            flags=re.I,
        )
    t = re.sub(
        r"^(?:для|в)\s+(?:моего\s+|мой\s+)?(?:мод[аеу]?|проект[аеу]?)\b[\s:—,-]*",
        "",
        t,
        flags=re.I,
    )
    t = re.sub(r"^(?:нужно|надо|необходимо)\s+", "", t, flags=re.I)
    if re.fullmatch(r"https?://\S+", t):
        try:
            return "Ссылка · " + (urllib.parse.urlsplit(t).hostname or "ресурс")
        except Exception:
            pass
    clauses = [
        x.strip(" \t:—-.,!?")
        for x in re.split(
            r"[.!?;]+|,\s+(?=(?:ну|короче|потом|также|и\s+потом|а\s+ещ[её])\b)",
            t,
            flags=re.I,
        )
        if x.strip(" \t:—-.,!?")
    ]
    candidates = clauses or [t]
    generic = r"^(?:это|вот|там|тут|просто|что-то|не знаю|ну|да|нет|так|пожалуйста)$"
    selected = next(
        (
            x
            for x in candidates
            if len(x.split()) >= 2 and not re.fullmatch(generic, x, re.I)
        ),
        candidates[0] if candidates else "",
    )
    # Prefer the salient first phrase over generic speech after a colon or comma.
    for prefix in ("то есть", "в общем", "вообще", "получается", "потому что"):
        selected = re.split(r"\b" + prefix + r"\b", selected, maxsplit=1, flags=re.I)[
            0
        ].strip(" ,—")
    selected = re.sub(r"\s+", " ", selected).strip(" .,:;—-")
    if len(selected) > 76:
        short = selected[:76].rsplit(" ", 1)[0].strip(" ,:;—-")
        selected = short if len(short) > 12 else selected[:76].strip()
    if not selected or re.fullmatch(generic, selected, re.I):
        selected = {
            "task": "Новая задача",
            "idea": "Новая идея",
            "note": "Заметка",
            "inbox": "Запись на разбор",
        }.get(kind, "Запись")
    return selected[0].upper() + selected[1:]


# Optional explicit version marker, shared by Telegram and desktop capture.
# A missing version never silently falls back to the currently active version.
_CAPTURE_VERSION = re.compile(
    r'(?<!\w)(?:версия|версию|version)\s*:\s*(?:"([^"\n]{1,60})"|([\w][\w.+-]{0,59}))',
    re.I,
)


def capture_version(line, project):
    match = list(_CAPTURE_VERSION.finditer(line))
    if not match:
        return False, None, line
    token = (match[-1].group(1) or match[-1].group(2)).rstrip(".")
    version = None
    if project:
        with db() as c:
            row = c.execute(
                "SELECT id FROM project_versions WHERE project_id=? AND label=? COLLATE NOCASE",
                (project, token),
            ).fetchone()
            version = row["id"] if row else None
    cleaned = _CAPTURE_VERSION.sub("", line).strip(" ,;:—-")
    return True, version, cleaned or line


def route(
    raw,
    source="desktop",
    source_key=None,
    attachment=None,
    *,
    single=False,
    default_kind="inbox",
    existing_id=None,
):
    """Conservative routing; no model, original text always retained."""
    raw = clean(raw)
    if not raw and not attachment:
        raise ValueError("Пустая запись")
    ps = projects()
    shopping = __import__("note_tools").shopping_items(raw)
    if shopping is not None:
        single = True
        default_kind = "note"
    # Voice messages often use commas; split only on explicit new capture markers.
    marker = r"(?:напомни|напоминание|в напоминания|календарь|в календарь|сегодня|завтра|послезавтра|идея|идею|заметка|заметку|задача|задачу|задание|запиши|today|tomorrow)\b"
    pattern = (
        r"\n+|;\s*|(?<=[.!?])\s+(?="
        + marker
        + r")|,\s*(?=(?:а\s+|и\s+)?"
        + marker
        + r")"
    )
    capture_text = (
        re.sub(
            __import__("calendar_tools")._FILL,
            lambda ma: ma.group().replace(",", " "),
            raw,
            flags=re.I,
        )
        if __import__("calendar_tools").is_anchor(raw)
        else raw
    )
    lines = [
        re.sub(r"^(?:а|и)\s+(?=" + marker + r")", "", x.strip(" \t-•"), flags=re.I)
        for x in re.split(pattern, capture_text, flags=re.I)
        if x.strip(" \t-•")
    ]
    if single:
        lines = [raw or "Фотоальбом"]
    if not lines:
        lines = ["Вложение"]
    # "Задача ...; приоритет четыре" is one record, not a phantom extra task.
    joined = []
    for segment in lines:
        level, remaining = parse_priority(segment)
        if level is not None and not remaining.strip(" .!?") and joined:
            joined[-1] += ", " + segment
        elif (
            joined
            and __import__("calendar_tools").is_anchor(joined[-1])
            and re.match(
                r"^(?:сегодня|завтра|послезавтра|today|tomorrow)\b", segment, re.I
            )
        ):
            joined[-1] += ", " + segment
        else:
            joined.append(segment)
    lines = joined
    has_priority_metadata = any(parse_priority(line)[0] is not None for line in lines)
    result = []
    inherited = None
    for i, line in enumerate(lines):
        if (
            not single
            and not existing_id
            and __import__("calendar_tools").is_anchor(line)
        ):
            event = __import__("calendar_tools").create(
                line, f"{source_key}:{i}" if source_key else None
            )
            result.append(
                {
                    "id": event["id"],
                    "kind": event["record_kind"],
                    "title": event["title"],
                    "body": event["body"],
                    "due": event["event_date"],
                    "project": None,
                    "status": event["status"],
                }
            )
            continue
        priority, task_phrase = parse_priority(line)
        low = line.lower()
        project = None
        matches = []
        for p in ps:
            terms = [(3, p["name"].lower())]
            terms += [
                (2, x.strip().lower())
                for x in p.get("aliases", "").split(",")
                if x.strip()
            ]
            if p["name"].lower() == "the hunt begins":
                terms += [
                    (1, x) for x in ("thb", "майнкрафт", "minecraft", "мой мод", "мод")
                ]
            for rank, term in terms:
                if re.search(r"(?<!\w)" + re.escape(term) + r"(?!\w)", low):
                    matches.append((rank, len(term), p["id"]))
        if matches:
            highest = max(x[0] for x in matches)
            best = max(x[1] for x in matches if x[0] == highest)
            ids = {x[2] for x in matches if x[0] == highest and x[1] == best}
            if len(ids) == 1:
                project = next(iter(ids))
        if project:
            inherited = project
        elif not re.search(
            r"^(?:сегодня|завтра|послезавтра|заметк[ау]|note|today|tomorrow)\b", low
        ):
            project = inherited
        explicit_version, version_id, title_phrase = capture_version(line, project)
        if explicit_version:
            _, _, task_phrase = capture_version(task_phrase, project)
        if shopping is not None:
            kind = "note"
        elif re.search(r"\b(иде[яюией]|idea|ideas|предложени[ея])\b", low):
            kind = "idea"
        elif re.search(r"\b(заметк[ауи]|note|навсегда|запомни|справка)\b", low):
            kind = "note"
        elif re.search(
            r"\b(сегодня|завтра|послезавтра|today|tomorrow|задач[ауи]|задани[ея]|task|дела|надо|нужно|сделать|выучить|купить|позвонить|закончить|подготовить|проверить)\b",
            low,
        ):
            kind = "task"
        elif priority is not None:
            kind = "task"
        else:
            kind = "note" if project else default_kind
        # Unknown project/version is retained in Inbox, with the original phrase.
        if explicit_version and not version_id and shopping is None:
            kind = "inbox"
        due = None
        if kind == "task":
            base = dt.date.fromisoformat(today())
            if re.search(r"\bпослезавтра\b", low):
                due = (base + dt.timedelta(days=2)).isoformat()
            elif re.search(r"\b(завтра|tomorrow)\b", low):
                due = (base + dt.timedelta(days=1)).isoformat()
            elif re.search(r"\b(сегодня|today)\b", low):
                due = today()
            else:
                date_match = re.search(r"\b\d{4}-\d{2}-\d{2}\b", low)
                if date_match:
                    try:
                        due = valid_due(date_match.group())
                    except ValueError:
                        pass
                if not due:
                    for idx, word in enumerate(
                        (
                            "понедельник",
                            "вторник",
                            "сред[ау]",
                            "четверг",
                            "пятниц[ау]",
                            "суббот[ау]",
                            "воскресенье",
                        )
                    ):
                        if re.search(r"\b(?:в|на)\s+" + word + r"\b", low):
                            shift = (idx - base.weekday()) % 7
                            due = (base + dt.timedelta(days=shift)).isoformat()
                            break
        pname = next((p["name"] for p in ps if p["id"] == project), None)
        if (
            kind == "task"
            and priority is not None
            and not task_phrase.strip(" .!? ,;:")
            and not attachment
        ):
            raise ValueError("Добавь текст задачи, не только приоритет")
        title = (
            "Список покупок"
            if shopping is not None
            else auto_title(
                task_phrase
                if kind == "task" and priority is not None
                else title_phrase,
                kind,
                pname,
            )
        )
        e = {
            "kind": kind,
            "title": title[:240] or line[:240],
            "body": (task_phrase if priority is not None else line)
            if kind == "task" and has_priority_metadata
            else raw,
            "project": project,
            "due": due,
            "source": source,
            "original": raw,
            "source_key": f"{source_key}:{i}" if source_key else None,
        }
        if kind == "task":
            e["priority"] = priority if priority is not None else 3
        if explicit_version:
            e["version_id"] = version_id
        if attachment:
            e.update(attachment)
        if existing_id and i == 0:
            patch = {k: e[k] for k in ("kind", "title", "body", "project", "due")}
            if explicit_version:
                patch["version_id"] = version_id
            if kind == "task" and priority is not None:
                patch["priority"] = priority
            r = patch_entry(existing_id, patch)
            with db() as c:
                c.execute(
                    "UPDATE entries SET original=? WHERE id=?",
                    (e["original"], existing_id),
                )
            r["original"] = e["original"]
            result.append(r)
        else:
            result.append(add_entry(e))
        if shopping is not None:
            nt = __import__("note_tools")
            folder = nt.create_folder("Покупки")
            patch_entry(result[-1]["id"], {"note_folder": folder["id"]})
            for item in shopping:
                nt.add_item(result[-1]["id"], item)
    return result


def state():
    day = today()
    with db() as c:
        c.execute("BEGIN IMMEDIATE")
        repeat = __import__("recurring_tasks")
        repeat.sync(c, day)
        recurring, recurring_missed = repeat.snapshots(c, day)
        es = rows(
            c,
            "SELECT e.*,d.rule_id AS recurrence_id,d.day AS recurrence_day FROM entries e LEFT JOIN recurring_days d ON d.entry_id=e.id WHERE e.deleted_at IS NULL AND COALESCE(d.missed,0)=0 ORDER BY e.created DESC,e.id",
        )
        ps = rows(c, "SELECT * FROM projects ORDER BY created")
        ms = rows(
            c,
            "SELECT media.*, CASE WHEN render_cache.id IS NULL THEN 0 ELSE 1 END AS temporary FROM media LEFT JOIN render_cache ON render_cache.id=media.id ORDER BY created DESC",
        )
        for clip in ms:
            clip["temporary"] = bool(clip["temporary"])
        ss = rows(c, "SELECT * FROM sessions ORDER BY started DESC")
        attachments = rows(c, "SELECT * FROM entry_files ORDER BY created,id")
        versions = rows(c, "SELECT * FROM project_versions ORDER BY created,rowid")
    for clip in ms:
        if clip["theme"] == "focus" and clip["temporary"]:
            try:
                manifest = json.loads(
                    (DATA / "edit-manifests" / (clip["id"] + ".json")).read_text()
                )
            except (OSError, ValueError):
                continue
            if (
                manifest.get("clip") == clip["id"]
                and manifest.get("caption_baked") is False
                and manifest.get("quote_overlay") is True
            ):
                phrase = manifest.get("quote")
                if isinstance(phrase, str) and 0 < len(phrase) <= 120:
                    clip["quote"] = phrase
    by_entry = {}
    for f in attachments:
        by_entry.setdefault(f["entry_id"], []).append(f)
    for e in es:
        e["attachments"] = by_entry.get(e["id"], [])
    done = [
        e
        for e in es
        if e["completed"] and e["completed"][:10] == day and e["kind"] == "task"
    ]
    planned = [
        e
        for e in es
        if e["kind"] == "task"
        and e["due"]
        and e["due"] <= day
        and (not e["completed"] or e["completed"][:10] == day)
    ]
    history = []
    for i in range(6, -1, -1):
        d = (dt.date.fromisoformat(day) - dt.timedelta(days=i)).isoformat()
        history.append(
            {
                "date": d,
                "count": sum(
                    e["kind"] == "task"
                    and bool(e["completed"])
                    and e["completed"][:10] == d
                    for e in es
                ),
                "seconds": sum(s["seconds"] for s in ss if s["finished"][:10] == d),
            }
        )
    return {
        "today": day,
        "daily_quote": __import__("daily_report").quote_for(day),
        "progress_goal": max(1, min(100, int(config("progress_goal", "5")))),
        "projects": ps,
        "versions": versions,
        "entries": es,
        "recurring_tasks": recurring,
        "recurring_missed": recurring_missed,
        "media": ms,
        "music_tracks": __import__("music_library").rows(),
        "footage_count": __import__("music_library").footage_count(),
        "note_folders": __import__("note_tools").folders(),
        "note_items": __import__("note_tools").items(),
        "calendar_events": __import__("calendar_tools").list_events(),
        "sessions": ss,
        "stats": {
            "done": len(done),
            "planned": len(planned),
            "planned_done": sum(bool(e["completed"]) for e in planned),
            "seconds": sum(s["seconds"] for s in ss if s["finished"][:10] == day),
            "history": history,
        },
        "telegram": __import__("telegram_config").status(),
        "csrf": config("csrf"),
    }


def add_session(d):
    sec = int(d.get("seconds", 0))
    if not 1 <= sec <= 86400:
        raise ValueError("Неверная длительность")
    finished = now()
    started = (
        dt.datetime.fromisoformat(finished) - dt.timedelta(seconds=sec)
    ).isoformat(timespec="seconds")
    with db() as c:
        c.execute(
            "INSERT INTO sessions VALUES(?,?,?,?,?)",
            (uid(), d.get("entry") or None, started, finished, sec),
        )


def add_media(content, name, theme):
    if Path(name).suffix.lower() not in {".mp4", ".webm", ".mov"}:
        raise ValueError("Только видео MP4, WebM или MOV")
    f = attach_bytes(content, name, "video/mp4", "media")
    m = {
        "id": uid(),
        "name": f["attachment_name"],
        "path": f["attachment"],
        "theme": clean(theme, 50) or "focus",
        "created": now(),
    }
    with db() as c:
        c.execute("INSERT INTO media VALUES(:id,:name,:path,:theme,:created)", m)
    return m


class Handler(BaseHTTPRequestHandler):
    def setup(self):
        super().setup()
        self.connection.settimeout(30)

    def log_message(self, fmt, *args):
        pass

    def headers_security(self):
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Referrer-Policy", "no-referrer")
        self.send_header("X-Frame-Options", "DENY")
        self.send_header(
            "Content-Security-Policy",
            "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; media-src 'self' blob:; connect-src 'self'; object-src 'none'; base-uri 'none'; frame-ancestors 'none'; form-action 'self'",
        )

    def authorized(self, p):
        key = api_key()
        if hmac.compare_digest(
            self.headers.get("X-Momentum-Auth", "").encode(), key.encode()
        ):
            return True
        from http.cookies import SimpleCookie

        try:
            cookie = SimpleCookie(self.headers.get("Cookie", ""))
            if "momentum_session" in cookie and hmac.compare_digest(
                cookie["momentum_session"].value.encode(), key.encode()
            ):
                return True
        except Exception:
            pass
        if p.startswith(("/files/", "/media/", "/music/")):
            cap = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query).get(
                "access", [""]
            )[0]
            expected = hmac.new(key.encode(), p.encode(), hashlib.sha256).hexdigest()
            return hmac.compare_digest(cap.encode(), expected.encode())
        return False

    def response(self, data, status=200, typ="application/json; charset=utf-8"):
        if not isinstance(data, bytes):
            data = json.dumps(data, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", typ)
        self.send_header("Content-Length", str(len(data)))
        self.headers_security()
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def allowed(self):
        # Loopback only. Host verification blocks DNS rebinding.
        host = self.headers.get("Host", "").split(":")[0]
        if host not in {"127.0.0.1", "localhost"}:
            return False
        if self.headers.get("Sec-Fetch-Site") == "cross-site":
            return False
        origin = self.headers.get("Origin")
        if origin and origin not in {"http://" + self.headers.get("Host", "")}:
            return False
        return True

    def do_GET(self):
        if not self.allowed():
            return self.response({"error": "Forbidden"}, 403)
        p = urllib.parse.urlsplit(self.path).path
        if p == "/health":
            return self.response({"ok": True})
        if p == "/" and "bootstrap" in urllib.parse.parse_qs(
            urllib.parse.urlsplit(self.path).query
        ):
            candidate = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query)[
                "bootstrap"
            ][0]
            if not hmac.compare_digest(candidate.encode(), api_key().encode()):
                return self.response({"error": "Forbidden"}, 403)
            self.send_response(303)
            self.headers_security()
            self.send_header("Cache-Control", "no-store")
            self.send_header(
                "Set-Cookie",
                "momentum_session=" + api_key() + "; HttpOnly; SameSite=Strict; Path=/",
            )
            self.send_header("Location", "/")
            self.end_headers()
            return
        if not self.authorized(p):
            return self.response({"error": "Forbidden"}, 403)
        if p == "/api/state":
            return self.response(state())
        if p == "/api/canvas":
            return self.response(__import__("canvas_tools").lists())
        if p.startswith("/api/canvas/"):
            try:
                return self.response(
                    __import__("canvas_tools").get(p.rsplit("/", 1)[1])
                )
            except ValueError as e:
                return self.response({"error": str(e)}, 404)
        if p == "/api/trash":
            return self.response(trash_entries())
        if p.startswith("/api/projects/") and p.endswith("/history"):
            try:
                return self.response(
                    __import__("project_history").get_history(
                        p.split("/")[3],
                        int(
                            urllib.parse.parse_qs(
                                urllib.parse.urlsplit(self.path).query
                            ).get("offset", [0])[0]
                        ),
                    )
                )
            except (ValueError, TypeError) as e:
                return self.response({"error": str(e)}, 400)
        if p == "/api/recap":
            try:
                day = urllib.parse.parse_qs(urllib.parse.urlsplit(self.path).query).get(
                    "date", [None]
                )[0]
                snapshot = state()
                report = __import__("recap_reroll").report_with_quotes(snapshot, day)
                return self.response(report)
            except ValueError as e:
                return self.response({"error": str(e)}, 400)

        if p.startswith("/api/recap/reroll/"):
            try:
                return self.response(
                    __import__("recap_reroll").status(p.rsplit("/", 1)[1], "recap")
                )
            except ValueError as e:
                return self.response({"error": str(e)}, 404)
        if p.startswith("/api/focus/render/"):
            try:
                return self.response(
                    __import__("recap_reroll").status(p.rsplit("/", 1)[1], "focus")
                )
            except ValueError as e:
                return self.response({"error": str(e)}, 404)
        if (
            p.startswith("/files/")
            or p.startswith("/media/")
            or p.startswith("/music/")
        ):
            folder, name = p.strip("/").split("/", 1)
            if not re.fullmatch(r"[0-9a-f]{32}\.[a-z0-9]{1,8}", name):
                return self.response({"error": "Not found"}, 404)
            try:
                target = safe_data_file(folder, name)
            except ValueError:
                return self.response({"error": "Not found"}, 404)
            return self.serve_file(target, attachment=folder == "files")
        file = {
            "/": "index.html",
            "/app.js": "app.js",
            "/style.css": "style.css",
            "/hero.jpg": "hero.jpg",
            "/wallpaper.jpg": "wallpaper.jpg",
            "/mark.svg": "mark.svg",
        }.get(p)
        if not file:
            return self.response({"error": "Not found"}, 404)
        return self.serve_file(WEB / file)

    def serve_file(self, path, attachment=False):
        if not path.is_file():
            return self.response({"error": "Not found"}, 404)
        size = path.stat().st_size
        start = 0
        end = size - 1
        code = 200
        range_header = self.headers.get("Range")
        if range_header:
            match = re.fullmatch(r"bytes=(\d+)-(\d*)", range_header)
            if not match:
                return self.response({"error": "Range unsupported"}, 416)
            start = int(match[1])
            end = min(int(match[2]) if match[2] else end, end)
            if start > end:
                return self.response({"error": "Range invalid"}, 416)
            code = 206
        typ = mimetypes.guess_type(path.name)[0] or "application/octet-stream"
        if attachment and typ not in {
            "image/jpeg",
            "image/png",
            "image/webp",
            "audio/ogg",
            "audio/mpeg",
            "audio/mp4",
            "video/mp4",
        }:
            typ = "application/octet-stream"
        self.send_response(code)
        self.send_header("Content-Type", typ)
        self.send_header("Content-Length", str(end - start + 1))
        self.send_header("Accept-Ranges", "bytes")
        self.headers_security()
        self.send_header("Cache-Control", "no-store")
        if code == 206:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        with path.open("rb") as f:
            f.seek(start)
            remaining = end - start + 1
            while remaining:
                chunk = f.read(min(65536, remaining))
                if not chunk:
                    break
                try:
                    self.wfile.write(chunk)
                except (BrokenPipeError, ConnectionResetError):
                    return
                remaining -= len(chunk)

    def input(self, limit=115 * 1024 * 1024):
        n = int(self.headers.get("Content-Length", 0))
        if not 0 <= n <= limit:
            raise ValueError("Слишком большой запрос")
        return json.loads(self.rfile.read(n) or b"{}")

    def do_POST(self):
        self.mutate("POST")

    def do_PATCH(self):
        self.mutate("PATCH")

    def do_DELETE(self):
        self.mutate("DELETE")

    def mutate(self, method):
        if (
            not self.allowed()
            or not self.authorized("/api")
            or not hmac.compare_digest(
                self.headers.get("X-Momentum-Key", "").encode(),
                (config("csrf") or "").encode(),
            )
        ):
            return self.response({"error": "Forbidden"}, 403)
        p = urllib.parse.urlsplit(self.path).path
        att = None
        succeeded = False
        try:
            upload = (
                method == "POST"
                and p
                in {
                    "/api/entries",
                    "/api/capture",
                    "/api/canvas/photo",
                    "/api/media",
                    "/api/music",
                    "/api/music/footage",
                    "/api/recap/export",
                }
            ) or (method == "PATCH" and re.fullmatch(r"/api/entries/[a-f0-9]{12}", p))
            d = self.input(115 * 1024 * 1024 if upload else 2 * 1024 * 1024)
            if not isinstance(d, dict):
                raise ValueError("Invalid request")
            if p == "/api/entries" and any(
                k in d
                for k in (
                    "attachment",
                    "attachment_name",
                    "attachment_type",
                    "source_key",
                )
            ):
                raise ValueError("Use the file upload field")
            att = None
            if "file" in d:
                if not upload or p in {
                    "/api/media",
                    "/api/music",
                    "/api/music/footage",
                    "/api/recap/export",
                }:
                    raise ValueError("File upload not allowed here")
                f = d["file"]
                att = attach_bytes(
                    base64.b64decode(f["data"], validate=True),
                    f["name"],
                    f.get("type", "application/octet-stream"),
                )
            if p == "/api/canvas" and method == "POST":
                r = __import__("canvas_tools").create(d)
            elif p == "/api/canvas/photo" and method == "POST":
                r = __import__("canvas_tools").photo(att)
            elif p.startswith("/api/canvas/") and method == "PATCH":
                r = __import__("canvas_tools").save(p.rsplit("/", 1)[1], d)
            elif p.startswith("/api/canvas/") and method == "DELETE":
                r = __import__("canvas_tools").archive(p.rsplit("/", 1)[1])
            elif p == "/api/recurring" and method == "POST":
                r = __import__("recurring_tasks").create(d)
            elif p.startswith("/api/recurring/") and method == "DELETE":
                r = __import__("recurring_tasks").stop(p.rsplit("/", 1)[1])
            elif p == "/api/projects" and method == "POST":
                r = new_project(
                    d.get("name"), d.get("color", "#a5c1a8"), d.get("aliases", "")
                )
            elif p == "/api/telegram/connect" and method == "POST":
                r = __import__("telegram_config").connect(clean(d.get("token"), 200))
            elif p == "/api/telegram/disconnect" and method == "POST":
                r = __import__("telegram_config").disconnect()
            elif p == "/api/focus/render" and method == "POST":
                r = __import__("recap_reroll").start_focus()
            elif p == "/api/recap/reroll" and method == "POST":
                day = d.get("date") or today()
                __import__("daily_report").require_reward(state(), day)
                r = __import__("recap_reroll").start(day, d.get("track_id"))
            elif p == "/api/recap/background" and method == "POST":
                day = d.get("date") or today()
                __import__("daily_report").require_reward(state(), day)
                r = __import__("recap_reroll").set_active(day, d.get("clip_id"))
            elif p == "/api/recap/export" and method == "POST":
                __import__("daily_report").require_reward(
                    state(), d.get("date") or today()
                )
                video = __import__("recap_export").from_media(
                    clean(d.get("clip_id"), 80),
                    base64.b64decode(d["overlay"], validate=True),
                )
                return self.response(video, 200, "video/mp4")

            elif p == "/api/notes/folders" and method == "POST":
                r = __import__("note_tools").create_folder(d.get("name"))
            elif (
                p.startswith("/api/notes/")
                and p.endswith("/append")
                and method == "POST"
            ):
                r = __import__("note_tools").append(p.split("/")[3], d.get("text"))
            elif (
                p.startswith("/api/notes/")
                and p.endswith("/items")
                and method == "POST"
            ):
                r = __import__("note_tools").add_item(p.split("/")[3], d.get("title"))
            elif p.startswith("/api/note-items/") and method == "PATCH":
                r = __import__("note_tools").set_item(p.split("/")[3], d.get("done"))
            elif p == "/api/calendar" and method == "POST":
                r = __import__("calendar_tools").manual(d)
            elif (
                p.startswith("/api/calendar/")
                and p.endswith("/synced")
                and method == "POST"
            ):
                r = __import__("calendar_tools").synced(
                    p.split("/")[3], d.get("calendar_ref")
                )
            elif p.startswith("/api/calendar/") and method == "PATCH":
                r = __import__("calendar_tools").edit(p.split("/")[3], d)
            elif p == "/api/preferences" and method == "POST":
                if "interface_language" in d:
                    lang = d["interface_language"]
                    if lang not in {"ru", "en"}:
                        raise ValueError("Invalid interface language")
                    set_config("interface_language", lang)
                if "voice_language" in d:
                    language = d["voice_language"]
                    if language not in {"ru", "en", "auto"}:
                        raise ValueError("Неверный язык")
                    set_config("voice_language", language)
                if "progress_goal" in d:
                    goal = int(d["progress_goal"])
                    if not 1 <= goal <= 100:
                        raise ValueError("Цель от 1 до 100")
                    set_config("progress_goal", goal)
                if "voice_model" in d:
                    model = d["voice_model"]
                    if (
                        model not in {"base", "small", "turbo"}
                        or not (
                            ROOT / "models" / ("whisper-" + model) / "model.bin"
                        ).is_file()
                    ):
                        raise ValueError("Модель не установлена")
                    set_config("voice_model", model)
                r = {"ok": True}
            elif (
                p.startswith("/api/entries/")
                and p.endswith("/transcribe")
                and method == "POST"
            ):
                eid = p.split("/")[3]
                with db() as c:
                    row = c.execute(
                        "SELECT * FROM entry_files WHERE entry_id=? AND attachment=?",
                        (eid, d.get("attachment")),
                    ).fetchone()
                if not row or not row["attachment_type"].startswith("audio/"):
                    raise ValueError("Голосовое не найдено")
                try:
                    transcript = __import__("telegram_bridge").transcribe(dict(row))
                except Exception:
                    raise ValueError(
                        "Распознавание не удалось. Исходная запись сохранена."
                    )
                if not transcript:
                    raise ValueError("Речь не распознана")
                r = {"text": transcript}

            elif (
                p.startswith("/api/projects/")
                and p.endswith("/versions")
                and method == "POST"
            ):
                r = __import__("project_history").create_version(
                    p.split("/")[3],
                    d.get("label"),
                    d.get("title", ""),
                    d.get("description", ""),
                )
            elif (
                p.startswith("/api/projects/")
                and p.endswith("/active-version")
                and method == "POST"
            ):
                r = __import__("project_history").activate(
                    p.split("/")[3], d.get("version_id") or None
                )
            elif p.startswith("/api/projects/") and method == "PATCH":
                r = patch_project(p.rsplit("/", 1)[1], d)
            elif p == "/api/entries" and method == "POST":
                r = add_entry(dict(d, **(att or {})))
            elif p == "/api/capture" and method == "POST":
                r = route(d.get("text"), attachment=att)
            elif p.startswith("/api/entries/") and method == "PATCH":
                eid = p.rsplit("/", 1)[1]
                r = patch_entry(eid, d)
                if att:
                    attach_to_entry(
                        eid, att, caption=clean(d.get("attachment_caption"))
                    )
            elif p.startswith("/api/entries/") and method == "DELETE":
                trash_entry(p.rsplit("/", 1)[1])
                r = {"ok": True}
            elif (
                p.startswith("/api/entries/")
                and p.endswith("/restore")
                and method == "POST"
            ):
                restore_entry(p.split("/")[3])
                r = {"ok": True}
            elif p == "/api/sessions" and method == "POST":
                add_session(d)
                r = {"ok": True}
            elif p == "/api/music" and method == "POST":
                r = __import__("music_library").add_local(
                    base64.b64decode(d["data"], validate=True), d["name"]
                )
            elif p == "/api/music/link" and method == "POST":
                r = __import__("music_library").add_link(
                    d.get("link", ""), d.get("name", "")
                )
            elif p == "/api/music/footage" and method == "POST":
                r = __import__("music_library").add_footage(
                    base64.b64decode(d["data"], validate=True),
                    d["name"],
                    d.get("category", "auto"),
                )
            elif p == "/api/music/render" and method == "POST":
                r = __import__("music_library").generate(d)
            elif method == "DELETE" and re.fullmatch(
                r"/api/music/[a-zA-Z0-9_-]{1,80}", p
            ):
                r = __import__("music_library").remove(p.rsplit("/", 1)[1])
            elif p == "/api/media" and method == "POST":
                r = add_media(
                    base64.b64decode(d["data"], validate=True),
                    d["name"],
                    d.get("theme", "focus"),
                )
            elif p.startswith("/api/media/") and method == "DELETE":
                with db() as c:
                    c.execute("DELETE FROM media WHERE id=?", (p.rsplit("/", 1)[1],))
                r = {"ok": True}
            else:
                return self.response({"error": "Not found"}, 404)
            succeeded = True
            return self.response(r)
        except (ValueError, TypeError, KeyError, sqlite3.IntegrityError) as e:
            return self.response({"error": str(e)}, 400)
        except Exception:
            return self.response({"error": "Внутренняя ошибка"}, 500)
        finally:
            if att and not succeeded:
                try:
                    with db() as c:
                        recorded = c.execute(
                            "SELECT 1 FROM entry_files WHERE attachment=?",
                            (att["attachment"],),
                        ).fetchone()
                    if not recorded:
                        safe_data_file("files", att["attachment"]).unlink()
                except (OSError, ValueError, sqlite3.Error):
                    pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, default=8765)
    parser.add_argument("--no-bot", action="store_true")
    args = parser.parse_args()
    os.umask(0o077)
    init()
    try:
        __import__("render_cache").prune()
    except Exception as e:
        print("Render cache cleanup deferred:", type(e).__name__, flush=True)
    if not args.no_bot:
        from telegram_bridge import run

        threading.Thread(target=run, daemon=True).start()
    print(f"Momentum · http://127.0.0.1:{args.port}", flush=True)

    class LocalServer(ThreadingHTTPServer):
        slots = threading.BoundedSemaphore(16)

        def process_request(self, request, address):
            if not self.slots.acquire(blocking=False):
                self.shutdown_request(request)
                return
            try:
                super().process_request(request, address)
            except Exception:
                self.slots.release()
                raise

        def process_request_thread(self, request, address):
            try:
                super().process_request_thread(request, address)
            finally:
                self.slots.release()

    LocalServer(("127.0.0.1", args.port), Handler).serve_forever()


if __name__ == "__main__":
    main()
