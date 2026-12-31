import os, sys, tempfile, json, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory(prefix="momentum-cache-test-") as td:
    os.environ["MOMENTUM_DATA"] = str(Path(td) / "data")
    import momentum as m, render_cache as rc

    m.init()
    imported = m.add_media(b"personal", "personal.mp4", "recap")
    legacy = []
    archive = m.DATA / "edit-manifests"
    archive.mkdir(exist_ok=True)
    for i in range(7):
        clip = m.add_media(b"generated" + str(i).encode(), "Daily Edit.mp4", "recap")
        (archive / (clip["id"] + ".json")).write_text(
            json.dumps({"clip": clip["id"], "frames": [0, 3], "sources": [{}]})
        )
        with m.db() as c:
            c.execute(
                "UPDATE media SET created=? WHERE id=?",
                (f"2026-12-29T12:00:{i:02d}", clip["id"]),
            )
        legacy.append(clip)
    with m.db() as c:
        rc.init(c)
    m.set_config("recap_active:" + m.today(), legacy[0]["id"])
    trash = Path(td) / "recoverable"
    res = rc.prune(legacy_trash=trash)
    assert res["removed"] == 4 and res["legacy_recoverable"] == 4
    assert (m.DATA / "media" / imported["path"]).read_bytes() == b"personal"
    state = m.state()
    cached = [x for x in state["media"] if x["temporary"]]
    assert len(cached) == 3 and legacy[0]["id"] in {x["id"] for x in cached}
    assert len(list(trash.glob("*.mp4"))) == 4
    for i in range(7):
        clip = m.add_media(b"temp", "Focus Edit.mp4", "focus")
        with m.db() as c:
            c.execute(
                "UPDATE media SET created=? WHERE id=?",
                (f"2026-12-30T12:00:{i:02d}", clip["id"]),
            )
            rc.mark(c, clip["id"])
        rc.prune(legacy_trash=trash)
    latest = m.state()["media"]
    assert sum(x["temporary"] and x["theme"] == "focus" for x in latest) == 3
    assert sum(x["temporary"] and x["theme"] == "recap" for x in latest) == 3
    assert sum(x["id"] == imported["id"] and not x["temporary"] for x in latest) == 1
    assert all((m.DATA / "media" / x["path"]).exists() for x in latest)
    assert len(list(trash.glob("*.mp4"))) == 4
    print(
        "PASS 3 per theme, today's chosen background protected, legacy recoverable, new cache files evicted, imported videos preserved"
    )
