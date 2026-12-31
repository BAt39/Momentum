"""Finite daily occurrences, real completion, offline catch-up and historical reports."""

import os, tempfile, sys
from pathlib import Path
from unittest.mock import patch
from concurrent.futures import ThreadPoolExecutor

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory() as folder:
    os.environ["MOMENTUM_DATA"] = folder
    import momentum as m, recurring_tasks as r, daily_report as dr

    m.init()

    def at(day):
        return patch.multiple(
            m,
            today=lambda: day,
            now=lambda: day + "T12:00:00+01:00",
            touch=lambda: day + "T12:00:00.001+01:00",
        )

    with at("2027-01-01"):
        rule = r.create(
            {
                "title": "Отжимания",
                "target": "10 раз",
                "start_date": "2027-01-01",
                "end_date": "2027-01-05",
                "priority": 4,
            }
        )
        # Multiple refreshes do not create duplicate daily tasks.
        with ThreadPoolExecutor(max_workers=4) as ex:
            snaps = list(ex.map(lambda _: m.state(), range(8)))
        assert all(len(s["entries"]) == 1 for s in snaps)
        s = m.state()
        eid = s["entries"][0]["id"]
        assert s["entries"][0]["priority"] == 4
        assert dr.build_report(s)["done"] == 0 and not dr.reward_unlocked(s)
        m.patch_entry(eid, {"done": True})
        s = m.state()
        assert dr.build_report(s)["done"] == 1 and dr.reward_unlocked(s)
        assert s["recurring_tasks"][0]["completed_count"] == 1
        m.patch_entry(eid, {"done": False})
        assert not dr.reward_unlocked(m.state())
        m.patch_entry(eid, {"done": True})
    with at("2027-01-04"):
        s = m.state()
        series = s["recurring_tasks"][0]
        assert series["completed_count"] == 1 and series["missed_count"] == 2
        assert [d["status"] for d in series["days"]] == [
            "done",
            "missed",
            "missed",
            "pending",
            "scheduled",
        ]
        assert len(s["entries"]) == 2 and s["stats"]["planned"] == 1
        assert (
            dr.build_report(s, "2027-01-02")["planned"] == 1
            and dr.build_report(s, "2027-01-02")["remaining"] == 1
        )
        assert dr.build_report(s, "2027-01-04")["done"] == 0 and not dr.reward_unlocked(
            s
        )
        try:
            m.patch_entry(eid, {"done": True})
            assert False, "past day should not change"
        except ValueError:
            pass
        r.stop(rule["id"])
    with at("2027-01-07"):
        s = m.state()
        series = s["recurring_tasks"][0]
        assert series["missed_count"] == 3 and not series["active"]
        assert len(s["entries"]) == 1 and s["stats"]["planned"] == 0
        assert dr.build_report(s, "2027-01-07")["planned"] == 0
    print(
        "PASS daily series, priority, idempotent concurrent reads, reward, missed days, historical recap, stop, closed days"
    )
