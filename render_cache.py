"""Bound automatically generated video, never user imports. Legacy files can be
recovered from one named Trash folder; future generated cache evictions are temporary."""

import json, re, threading, uuid, os
from pathlib import Path
import momentum as m

GUARD = threading.RLock()
KEEP = 3
VALID = re.compile(r"[a-f0-9]{32}\.(mp4|mov|webm)")


def init(c):
    c.execute(
        "CREATE TABLE IF NOT EXISTS render_cache(id TEXT PRIMARY KEY REFERENCES media(id) ON DELETE CASCADE, legacy INTEGER NOT NULL DEFAULT 0 CHECK(legacy IN (0,1)))"
    )
    # Positive provenance, not names: a media id must match its authored manifest.
    archive = m.DATA / "edit-manifests"
    for row in c.execute(
        "SELECT id,path,theme FROM media WHERE id NOT IN (SELECT id FROM render_cache)"
    ).fetchall():
        if row["theme"] not in ("focus", "recap") or not VALID.fullmatch(row["path"]):
            continue
        if not re.fullmatch(r"[a-f0-9]{12}", row["id"]):
            continue
        f = archive / (row["id"] + ".json")
        try:
            doc = json.loads(f.read_text())
        except (OSError, ValueError):
            continue
        if (
            doc.get("clip") == row["id"]
            and isinstance(doc.get("frames"), list)
            and isinstance(doc.get("sources"), list)
        ):
            c.execute(
                "INSERT OR IGNORE INTO render_cache(id,legacy) VALUES(?,1)",
                (row["id"],),
            )


def mark(c, id):
    c.execute("INSERT INTO render_cache(id,legacy) VALUES(?,0)", (id,))


def prune(*, legacy_trash=None):
    """Keep 3 per theme incl. current recap if present. Move files before
    deleting metadata, restore on rollback; never touch an unmarked item."""
    moved = []
    stats = {"removed": 0, "bytes": 0, "legacy_recoverable": 0}
    with GUARD:
        try:
            with m.db() as c:
                c.execute("BEGIN IMMEDIATE")
                active = c.execute(
                    "SELECT value FROM config WHERE key=?",
                    ("recap_active:" + m.today(),),
                ).fetchone()
                today_active = active[0] if active else None
                for theme in ("recap", "focus"):
                    rs = m.rows(
                        c,
                        "SELECT a.*,b.legacy FROM media a JOIN render_cache b ON b.id=a.id WHERE a.theme=? ORDER BY a.created DESC,a.id DESC",
                        (theme,),
                    )
                    keep = {r["id"] for r in rs[:KEEP]}
                    if (
                        theme == "recap"
                        and today_active
                        and any(r["id"] == today_active for r in rs)
                        and today_active not in keep
                    ):
                        keep.discard(rs[KEEP - 1]["id"])
                        keep.add(today_active)
                    for r in rs:
                        if r["id"] in keep:
                            continue
                        if not VALID.fullmatch(r["path"]):
                            continue
                        src = m.DATA / "media" / r["path"]
                        if src.is_symlink():
                            continue
                        # Legacy output deletion is recoverable. Future cache
                        # files are removed permanently only after DB commit.
                        if r["legacy"]:
                            root = (
                                Path(legacy_trash)
                                if legacy_trash
                                else Path.home() / ".Trash" / "Momentum generated edits"
                            )
                        else:
                            root = m.DATA / ".render-discard"
                        if src.exists():
                            root.mkdir(parents=True, exist_ok=True)
                            dest = root / (r["id"] + "-" + r["path"])
                            if dest.exists():
                                dest = root / (uuid.uuid4().hex + "-" + r["path"])
                            n = src.stat().st_size
                            try:
                                os.replace(src, dest)
                            except OSError:
                                continue  # no metadata deletion if the file couldn't be moved
                            moved.append((src, dest, bool(r["legacy"]), r))
                            stats["bytes"] += n
                            if r["legacy"]:
                                stats["legacy_recoverable"] += 1
                        c.execute(
                            "DELETE FROM config WHERE key LIKE 'recap_active:%' AND value=?",
                            (r["id"],),
                        )
                        c.execute("DELETE FROM media WHERE id=?", (r["id"],))
                        stats["removed"] += 1
        except Exception:
            for src, dest, _, _ in reversed(moved):
                if dest.exists() and not src.exists():
                    os.replace(dest, src)
            raise
        for src, dest, legacy, r in moved:
            if legacy:
                # The exact original catalog metadata stays alongside recoverable video.
                try:
                    dest.with_suffix(dest.suffix + ".json").write_text(
                        json.dumps(
                            {
                                k: r[k]
                                for k in ("id", "name", "path", "theme", "created")
                            },
                            ensure_ascii=False,
                        )
                    )
                except OSError:
                    pass
            else:
                try:
                    dest.unlink(missing_ok=True)
                except OSError:
                    pass
    return stats
