"""Existing-task conversion, live series edit, no duplicate reward or attachments, future start, rollback."""

import os, tempfile, sys
from pathlib import Path
from unittest.mock import patch
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory() as folder:
    os.environ["MOMENTUM_DATA"] = folder
    import momentum as m, recurring_tasks as r, project_history as hist

    m.init()

    def at(day):
        return patch.multiple(
            m,
            today=lambda: day,
            now=lambda: day + "T12:00:00+01:00",
            touch=lambda: day + "T12:00:00.001+01:00",
        )

    def plan(start, end, target="1 час", title="Изучить обучение"):
        return dict(
            enabled=True, title=title, target=target, start_date=start, end_date=end
        )

    with at("2027-01-01"):
        project = m.new_project("Learning")
        pid = project["id"]
        ver = hist.create_version(pid, "1.0")["id"]
        e = m.add_entry(
            dict(
                kind="task",
                title="Изучить обучение",
                body="Разобрать конспект",
                project=pid,
                version_id=ver,
                priority=4,
                source="telegram",
                source_key="tg-example",
                original="Оригинал",
            )
        )
        entry = e["id"]
        fname = "a" * 32 + ".png"
        (Path(folder) / "files" / fname).write_bytes(b"fixture")
        m.attach_to_entry(
            entry,
            dict(
                attachment=fname,
                attachment_name="Notes.png",
                attachment_type="image/png",
            ),
        )
        updated = m.patch_entry(
            entry, dict(recurrence=plan("2027-01-01", "2027-01-05"))
        )
        assert (
            updated["id"] == entry
            and updated["due"] == "2027-01-01"
            and updated["title"] == "Изучить обучение · 1 час"
        )
        s = m.state()
        assert len(s["entries"]) == 1 and len(s["recurring_tasks"]) == 1
        assert (
            s["entries"][0]["id"] == entry
            and len(s["entries"][0]["attachments"]) == 1
            and s["entries"][0]["source"] == "telegram"
        )
        rid = s["recurring_tasks"][0]["id"]
        with ThreadPoolExecutor(max_workers=4) as ex:
            assert all(
                len(s["entries"]) == 1 for s in ex.map(lambda _: m.state(), range(8))
            )
        m.patch_entry(entry, dict(done=True))
        assert m.state()["stats"]["done"] == 1
        # Invalid dates roll back title changes and do not leave a partial series.
        try:
            m.patch_entry(
                entry, dict(title="bad", recurrence=plan("2027-01-01", "2026-12-30"))
            )
            assert False
        except ValueError:
            pass
        assert m.state()["entries"][0]["title"] == "Изучить обучение · 1 час"
        m.patch_entry(
            entry,
            dict(
                body="Обновлённый план",
                priority=5,
                recurrence=plan("2027-01-01", "2027-01-04", "45 мин"),
            ),
        )
        s = m.state()
        assert (
            s["recurring_tasks"][0]["id"] == rid
            and s["recurring_tasks"][0]["target"] == "45 мин"
        )
    with at("2027-01-02"):
        s = m.state()
        today = [e for e in s["entries"] if e["recurrence_day"] == "2027-01-02"][0]
        assert (
            today["id"] != entry
            and today["title"] == "Изучить обучение · 45 мин"
            and today["priority"] == 5
        )
        assert (
            today["body"] == "Обновлённый план"
            and today["version_id"] == ver
            and today["attachments"][0]["attachment"] == fname
        )
        m.patch_entry(today["id"], dict(recurrence={"enabled": False}))
        assert m.state()["recurring_tasks"][0]["active"] is False
        future = m.add_entry(
            dict(
                kind="task",
                title="Новая",
                recurrence=plan("2027-01-04", "2027-01-06", "30 мин", "Новая"),
            )
        )
        assert future["due"] == "2027-01-04"
        rule = [x for x in m.state()["recurring_tasks"] if x["title"] == "Новая"][0]
        assert rule["days"][0]["status"] == "scheduled"
        m.patch_entry(future["id"], dict(recurrence={"enabled": False}))
        assert any(
            x["id"] == future["id"] and x["recurrence_id"] is None
            for x in m.state()["entries"]
        )
        try:
            m.add_entry(
                dict(
                    kind="task",
                    title="bad",
                    recurrence=plan("2027-01-01", "2027-01-04"),
                )
            )
            assert False
        except ValueError:
            pass
        assert not any(e["title"] == "bad" for e in m.state()["entries"])
    with at("2027-01-05"):
        s = m.state()
        assert not any(e["recurrence_day"] == "2027-01-05" for e in s["entries"])
        with m.db() as c:
            assert c.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    print(
        "PASS existing entry ID/Telegram provenance, atomic update, same rule, date editing, no duplicates, completion/reward, attachment/version inheritance, stop, future start, rollback, SQLite integrity"
    )
