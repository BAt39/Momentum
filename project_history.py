"""Release sections and append-only project activity. Existing records aren't fabricated into history."""

import json, re
import momentum as m

FIELDS = (
    "title",
    "body",
    "kind",
    "project",
    "version_id",
    "due",
    "completed",
    "deleted_at",
    "priority",
)


def snapshot(row):
    if row is None:
        return None
    d = dict(row)
    return {k: d.get(k) for k in FIELDS}


def append(c, project, version, entry, action, title, before=None, after=None):
    if not project:
        return
    c.execute(
        "INSERT INTO project_events(id,project_id,version_id,entry_id,action,title,created,before_json,after_json) VALUES(?,?,?,?,?,?,?,?,?)",
        (
            m.uid(),
            project,
            version,
            entry,
            action,
            m.clean(title, 240),
            m.now(),
            json.dumps(before, ensure_ascii=False) if before is not None else None,
            json.dumps(after, ensure_ascii=False) if after is not None else None,
        ),
    )


def active(c, project):
    if not project:
        return None
    r = c.execute(
        "SELECT active_version FROM projects WHERE id=?", (project,)
    ).fetchone()
    if not r:
        raise ValueError("Проект не найден")
    return r["active_version"]


def validate(c, project, version):
    if not version:
        return None
    if (
        not project
        or not c.execute(
            "SELECT 1 FROM project_versions WHERE id=? AND project_id=?",
            (version, project),
        ).fetchone()
    ):
        raise ValueError("Версия не принадлежит проекту")
    return version


def changed(c, old, new):
    a = snapshot(old)
    b = snapshot(new)
    if a == b:
        return
    pid = a["project"]
    next_pid = b["project"]
    if pid != next_pid:
        if pid:
            append(c, pid, a["version_id"], old["id"], "moved_out", old["title"], a, b)
        if next_pid:
            append(
                c, next_pid, b["version_id"], new["id"], "moved_in", new["title"], a, b
            )
        return
    if not next_pid:
        return
    if a["version_id"] != b["version_id"]:
        action = "version_changed"
    elif a["completed"] != b["completed"]:
        action = "completed" if b["completed"] else "reopened"
    elif a["deleted_at"] != b["deleted_at"]:
        action = "trashed" if b["deleted_at"] else "restored"
    else:
        action = "edited"
    append(
        c,
        next_pid,
        b["version_id"] or a["version_id"],
        new["id"],
        action,
        new["title"],
        a,
        b,
    )


def create_version(project, label, title="", description=""):
    label = m.clean(label, 60)
    title = m.clean(title, 140)
    description = m.clean(description)
    if not label:
        raise ValueError("Укажи название версии")
    with m.db() as c:
        previous = active(c, project)
        if c.execute(
            "SELECT 1 FROM project_versions WHERE project_id=? AND label=? COLLATE NOCASE",
            (project, label),
        ).fetchone():
            raise ValueError("Версия с таким названием уже есть")
        v = {
            "id": m.uid(),
            "project_id": project,
            "label": label,
            "title": title,
            "description": description,
            "created": m.now(),
        }
        c.execute(
            "INSERT INTO project_versions VALUES(:id,:project_id,:label,:title,:description,:created)",
            v,
        )
        c.execute("UPDATE projects SET active_version=? WHERE id=?", (v["id"], project))
        append(
            c,
            project,
            v["id"],
            None,
            "version_created",
            label + (" · " + title if title else ""),
            {"active_version": previous},
            {
                "active_version": v["id"],
                "label": label,
                "title": title,
                "description": description,
            },
        )
        return v


def activate(project, version):
    with m.db() as c:
        previous = active(c, project)
        version = validate(c, project, version)
        if previous == version:
            return {"ok": True}
        c.execute("UPDATE projects SET active_version=? WHERE id=?", (version, project))
        v = (
            c.execute(
                "SELECT label FROM project_versions WHERE id=?", (version,)
            ).fetchone()
            if version
            else None
        )
        append(
            c,
            project,
            version,
            None,
            "version_activated",
            v["label"] if v else "Без активной версии",
            {"active_version": previous},
            {"active_version": version},
        )
    return {"ok": True}


def get_history(project, offset=0):
    with m.db() as c:
        active(c, project)
        versions = m.rows(
            c,
            "SELECT * FROM project_versions WHERE project_id=? ORDER BY created,rowid",
            (project,),
        )
        events = m.rows(
            c,
            "SELECT * FROM project_events WHERE project_id=? ORDER BY created DESC,rowid DESC LIMIT 101 OFFSET ?",
            (project, max(0, int(offset))),
        )
    result = []
    for e in events[:100]:
        e["before"] = json.loads(e.pop("before_json")) if e["before_json"] else None
        e["after"] = json.loads(e.pop("after_json")) if e["after_json"] else None
        # JSON fields are explicitly removed even when NULL.
        e.pop("before_json", None)
        e.pop("after_json", None)
        result.append(e)
    return {"versions": versions, "events": result, "has_more": len(events) > 100}
