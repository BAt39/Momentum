"""Private local research boards: versioned JSON documents in SQLite."""

import json, re, math
from pathlib import Path
import momentum as m

ID = re.compile(r"^[A-Za-z0-9-]{1,64}$")
HEX = re.compile(r"^#[0-9a-fA-F]{6}$")
FILE = re.compile(r"^[0-9a-f]{32}\.(?:png|jpg|jpeg|webp)$")


def init(c):
    c.execute(
        """CREATE TABLE IF NOT EXISTS canvas_boards(id TEXT PRIMARY KEY,title TEXT NOT NULL,document TEXT NOT NULL,revision INTEGER NOT NULL DEFAULT 0,created TEXT NOT NULL,updated TEXT NOT NULL,archived INTEGER NOT NULL DEFAULT 0)"""
    )


def lists():
    with m.db() as c:
        return m.rows(
            c,
            "SELECT id,title,revision,created,updated FROM canvas_boards WHERE archived=0 ORDER BY updated DESC",
        )


def _get(c, id):
    row = c.execute(
        "SELECT id,title,document,revision,created,updated FROM canvas_boards WHERE id=? AND archived=0",
        (id,),
    ).fetchone()
    if not row:
        raise ValueError("Полотно не найдено")
    d = dict(row)
    d.update(json.loads(d.pop("document")))
    return d


def get(id):
    with m.db() as c:
        return _get(c, id)


def title(value):
    t = m.clean(value, 120)
    if not t:
        raise ValueError("Укажи название полотна")
    return t


def create(d):
    i = m.uid()
    t = title(d.get("title"))
    now = m.touch()
    with m.db() as c:
        c.execute(
            "INSERT INTO canvas_boards(id,title,document,created,updated) VALUES(?,?,?,?,?)",
            (i, t, json.dumps({"nodes": [], "edges": []}), now, now),
        )
        return _get(c, i)


def number(v, lo, hi):
    if (
        isinstance(v, bool)
        or not isinstance(v, (int, float))
        or not math.isfinite(v)
        or not lo <= v <= hi
    ):
        raise ValueError("Недопустимые координаты")
    return float(v)


def ident(v):
    if not isinstance(v, str) or not ID.fullmatch(v):
        raise ValueError("Неверный ID")
    return v


def annotation(a):
    if a.get("kind") not in {"rectangle", "arrow"}:
        raise ValueError("Неизвестный тип пометки")
    if not HEX.fullmatch(str(a.get("color", ""))):
        raise ValueError("Неверный цвет")
    return dict(
        id=ident(a.get("id")),
        kind=a["kind"],
        x1=number(a.get("x1"), 0, 1),
        y1=number(a.get("y1"), 0, 1),
        x2=number(a.get("x2"), 0, 1),
        y2=number(a.get("y2"), 0, 1),
        color=a["color"],
        fill=bool(a.get("fill")),
        stroke=bool(a.get("stroke")),
        line_width=number(a.get("line_width"), 1, 12),
    )


def document(d, previous=None):
    nodes = d.get("nodes", [])
    edges = d.get("edges", [])
    if (
        not isinstance(nodes, list)
        or not isinstance(edges, list)
        or len(nodes) > 250
        or len(edges) > 1000
    ):
        raise ValueError("Полотно слишком большое")
    out = []
    ids = set()
    for n in nodes:
        if not isinstance(n, dict):
            raise ValueError("Неверная карточка")
        i = ident(n.get("id"))
        if i in ids:
            raise ValueError("Дублирование карточки")
        ids.add(i)
        photo = n.get("photo")
        if photo and (
            not isinstance(photo, str)
            or not FILE.fullmatch(photo)
            or not (m.DATA / "files" / photo).is_file()
        ):
            raise ValueError("Фотография недоступна")
        ann = n.get("annotations", [])
        if not isinstance(ann, list) or len(ann) > 500 or (ann and not photo):
            raise ValueError("Неверные пометки")
        aa = [annotation(a) for a in ann]
        if len({a["id"] for a in aa}) != len(aa):
            raise ValueError("Дублирование пометок")
        entry = n.get("entry_id")
        if entry:
            ident(entry)
        out.append(
            dict(
                id=i,
                title=m.clean(n.get("title"), 120) or "Карточка",
                body=m.clean(n.get("body"), 12000),
                x=number(n.get("x"), 0, 8000),
                y=number(n.get("y"), 0, 8000),
                width=number(n.get("width", 240), 180, 600),
                photo=photo or None,
                photo_name=m.clean(n.get("photo_name"), 180) or None,
                entry_id=entry or None,
                annotations=aa,
            )
        )
    links = []
    seen = set()
    pairs = set()
    prior = {
        e["id"]: e
        for e in (previous or {}).get("edges", [])
        if isinstance(e, dict) and "id" in e
    }
    for e in edges:
        if not isinstance(e, dict):
            raise ValueError("Неверная связь")
        i = ident(e.get("id"))
        a = ident(e.get("source"))
        b = ident(e.get("target"))
        if i in seen or a not in ids or b not in ids or a == b or (a, b) in pairs:
            raise ValueError("Неверная связь")
        # A client from before styled connections may omit these keys when editing text.
        # Preserve the committed styles rather than letting an old app silently erase them.
        old = prior.get(i, {})
        if old.get("source") != a or old.get("target") != b:
            old = {}
        style = e.get("style", old.get("style", "straight"))
        direction = e.get("direction", old.get("direction", "forward"))
        dashed = e.get("dashed", old.get("dashed", False))
        if not isinstance(style, str) or style not in {"straight", "curve", "elbow"}:
            raise ValueError("Неверная форма связи")
        if not isinstance(direction, str) or direction not in {
            "none",
            "forward",
            "both",
        }:
            raise ValueError("Неверное направление связи")
        if not isinstance(dashed, bool):
            raise ValueError("Неверный тип линии")
        seen.add(i)
        pairs.add((a, b))
        links.append(
            dict(
                id=i,
                source=a,
                target=b,
                label=m.clean(e.get("label"), 120),
                style=style,
                direction=direction,
                dashed=dashed,
            )
        )
    raw = json.dumps(
        {"nodes": out, "edges": links}, ensure_ascii=False, separators=(",", ":")
    )
    if len(raw.encode()) > 4_000_000:
        raise ValueError("Полотно слишком большое")
    return raw


def save(id, d):
    t = title(d.get("title"))
    rev = d.get("revision")
    if isinstance(rev, bool) or not isinstance(rev, int):
        raise ValueError("Отсутствует версия полотна")
    with m.db() as c:
        c.execute("BEGIN IMMEDIATE")
        current = _get(c, id)
        if current["revision"] != rev:
            raise ValueError(
                "Полотно изменилось в другом окне. Открой его заново, чтобы не потерять данные."
            )
        doc = document(d, current)
        r = c.execute(
            "UPDATE canvas_boards SET title=?,document=?,revision=revision+1,updated=? WHERE id=? AND revision=? AND archived=0",
            (t, doc, m.touch(), id, rev),
        )
        if not r.rowcount:
            raise ValueError(
                "Полотно изменилось в другом окне. Открой его заново, чтобы не потерять данные."
            )
        return _get(c, id)


def archive(id):
    with m.db() as c:
        if not c.execute(
            "UPDATE canvas_boards SET archived=1 WHERE id=? AND archived=0", (id,)
        ).rowcount:
            raise ValueError("Полотно не найдено")
    return {"ok": True}


def photo(file):
    if not file or file.get("attachment_type") not in {
        "image/png",
        "image/jpeg",
        "image/webp",
    }:
        raise ValueError("Добавь изображение PNG, JPEG или WebP")
    if not FILE.fullmatch(file.get("attachment", "")):
        raise ValueError("Неверный файл")
    return file
