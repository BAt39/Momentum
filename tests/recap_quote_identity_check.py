"""Quote associations survive task changes, failed/new edits and clip reselection; no audio/video render."""

import os, sys, tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory(prefix="momentum-recap-quote-qa-") as tmp:
    os.environ["MOMENTUM_DATA"] = tmp
    import momentum as m, recap_reroll as r, daily_report as d

    m.init()
    day = m.today()
    task = m.add_entry({"kind": "task", "title": "Fixture task", "due": day})
    m.patch_entry(task["id"], {"done": True})

    def add_clip(name):
        ident = m.uid()
        path = m.uid() + ".mp4"
        (m.DATA / "media" / path).touch()
        with m.db() as c:
            c.execute(
                "INSERT INTO media VALUES(?,?,?,?,?)",
                (ident, name, path, "recap", m.now()),
            )
        return ident

    a = add_clip("A")
    b = add_clip("B")
    m.set_config("recap_active:" + day, a)

    def report():
        return r.report_with_quotes(m.state(), day)

    old = report()["quote"]
    assert report()["active_clip_id"] == a
    second = m.add_entry({"kind": "task", "title": "Fixture task 2", "due": day})
    m.patch_entry(second["id"], {"done": True})
    m.add_session({"seconds": 125})
    m.add_entry({"kind": "note", "title": "Fixture note"})
    assert report()["quote"] == old, (
        "Tasks, sessions and captures must not rotate the current edit's phrase"
    )
    changed = r.set_active(day, b)["quote"]
    assert changed != old and report()["quote"] == changed
    assert r.set_active(day, b)["quote"] == changed
    m.patch_entry(second["id"], {"done": False})
    assert report()["quote"] == changed
    assert r.set_active(day, a)["quote"] == old and report()["quote"] == old
    c = add_clip("C")
    assert r.set_active(day, c)["quote"] != old
    after = report()
    assert after["active_clip_id"] == c
    assert next(x for x in after["clips"] if x["id"] == c)["quote"] == after["quote"]
    assert next(x for x in after["clips"] if x["id"] == a)["quote"] == old
    print(
        "PASS stable quote through tasks, focus, captures, undo, repeat selection, switch, return and new clip."
    )
