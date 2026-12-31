"""Private folders, pinned notes, and independent checklists."""

import re
import momentum as m


def init(c):
    c.execute(
        "CREATE TABLE IF NOT EXISTS note_folders(id TEXT PRIMARY KEY,name TEXT NOT NULL COLLATE NOCASE UNIQUE,created TEXT NOT NULL)"
    )
    c.execute(
        "CREATE TABLE IF NOT EXISTS note_items(id TEXT PRIMARY KEY,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,title TEXT NOT NULL COLLATE NOCASE,done INTEGER NOT NULL DEFAULT 0,created TEXT NOT NULL,UNIQUE(entry_id,title))"
    )
    c.execute(
        "CREATE TABLE IF NOT EXISTS note_append_log(source_key TEXT PRIMARY KEY,entry_id TEXT NOT NULL REFERENCES entries(id) ON DELETE CASCADE,created TEXT NOT NULL)"
    )
    cols = {x["name"] for x in c.execute("PRAGMA table_info(entries)")}
    if "note_folder" not in cols:
        c.execute(
            "ALTER TABLE entries ADD COLUMN note_folder TEXT REFERENCES note_folders(id) ON DELETE SET NULL"
        )
    if "pinned" not in cols:
        c.execute("ALTER TABLE entries ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0")
    if "updated_at" not in cols:
        c.execute("ALTER TABLE entries ADD COLUMN updated_at TEXT")
    c.execute("UPDATE entries SET updated_at=created WHERE updated_at IS NULL")


def folders():
    with m.db() as c:
        return m.rows(c, "SELECT * FROM note_folders ORDER BY name")


def items():
    with m.db() as c:
        return m.rows(
            c,
            "SELECT id,entry_id,title,done,created FROM note_items ORDER BY created,rowid",
        )


def create_folder(name):
    name = m.clean(name, 80)
    if not name:
        raise ValueError("Название папки обязательно")
    with m.db() as c:
        r = c.execute(
            "SELECT * FROM note_folders WHERE name=? COLLATE NOCASE", (name,)
        ).fetchone()
        if r:
            return dict(r)
        f = {"id": m.uid(), "name": name, "created": m.now()}
        c.execute("INSERT INTO note_folders VALUES(:id,:name,:created)", f)
        return f


def validate(c, folder):
    if (
        folder
        and not c.execute("SELECT 1 FROM note_folders WHERE id=?", (folder,)).fetchone()
    ):
        raise ValueError("Папка не найдена")
    return folder or None


def append_seen(key):
    with m.db() as c:
        return bool(
            c.execute(
                "SELECT 1 FROM note_append_log WHERE source_key=?", (key,)
            ).fetchone()
        )


def append(eid, text, source_key=None):
    text = m.clean(text)
    if not text:
        raise ValueError("Текст пуст")
    with m.db() as c:
        e = c.execute(
            "SELECT * FROM entries WHERE id=? AND kind='note' AND deleted_at IS NULL",
            (eid,),
        ).fetchone()
        if not e:
            raise ValueError("Заметка не найдена")
        if (
            source_key
            and c.execute(
                "SELECT 1 FROM note_append_log WHERE source_key=?", (source_key,)
            ).fetchone()
        ):
            return dict(e)
        body = (e["body"] + "\n\n" + text).strip()
        if len(body) > 12000:
            raise ValueError("Заметка достигла предельного размера; создай новую")
        c.execute(
            "UPDATE entries SET body=?,updated_at=? WHERE id=?", (body, m.touch(), eid)
        )
        if source_key:
            c.execute(
                "INSERT INTO note_append_log VALUES(?,?,?)", (source_key, eid, m.now())
            )
        after = c.execute("SELECT * FROM entries WHERE id=?", (eid,)).fetchone()
        __import__("project_history").changed(c, e, after)
        return dict(after)


def add_item(eid, title):
    title = m.clean(title, 220).strip(" -•")
    if not title:
        raise ValueError("Пустой пункт")
    with m.db() as c:
        if not c.execute(
            "SELECT 1 FROM entries WHERE id=? AND kind='note' AND deleted_at IS NULL",
            (eid,),
        ).fetchone():
            raise ValueError("Заметка не найдена")
        c.execute(
            "INSERT OR IGNORE INTO note_items VALUES(?,?,?,0,?)",
            (m.uid(), eid, title, m.now()),
        )
        return {"ok": True}


def set_item(id, done):
    with m.db() as c:
        if not c.execute(
            "UPDATE note_items SET done=? WHERE id=? AND EXISTS(SELECT 1 FROM entries WHERE entries.id=note_items.entry_id AND deleted_at IS NULL AND kind='note')",
            (int(bool(done)), id),
        ).rowcount:
            raise ValueError("Пункт не найден")
    return {"ok": True}


def shopping_items(text):
    match = re.match(
        r"^\s*(?:список покупок|покупки)\b[\s:—-]*(.*)$", text, re.I | re.S
    )
    if not match:
        return None
    return [
        x.strip(" -•.\t")
        for x in re.split(r"[,;\n]+", match.group(1))
        if x.strip(" -•.\t")
    ][:50]
