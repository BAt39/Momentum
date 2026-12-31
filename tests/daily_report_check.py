import os, sys, tempfile, unittest, datetime as dt
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m
from daily_report import build_report


class ReportTests(unittest.TestCase):
    def test_true_counts(self):
        m.init()
        today = m.today()
        r = build_report(m.state())
        self.assertEqual(r["done"], 0)
        self.assertEqual(r["planned"], 0)
        self.assertIn("Начни", r["headline"])
        p = m.new_project("Study")
        e = m.add_entry(
            {"kind": "task", "title": "English", "project": p["id"], "due": today}
        )
        m.patch_entry(e["id"], {"done": True})
        m.add_entry({"kind": "task", "title": "Math", "due": today})
        m.add_entry({"kind": "idea", "title": "New idea"})
        m.add_session({"seconds": 125, "entry": e["id"]})
        r = build_report(m.state())
        self.assertEqual(
            (
                r["done"],
                r["planned"],
                r["planned_done"],
                r["remaining"],
                r["focus_seconds"],
            ),
            (1, 2, 1, 1, 125),
        )
        self.assertEqual(r["completed"][0]["project"], "Study")
        self.assertEqual(r["project_totals"][0]["count"], 1)
        self.assertEqual(r["timeline"][-1]["count"], 1)
        self.assertEqual(r["ideas"], 1)
        self.assertEqual(r["captured"], 3)
        prev = build_report(
            m.state(), (dt.date.fromisoformat(today) - dt.timedelta(days=1)).isoformat()
        )
        self.assertEqual(prev["planned"], 0)
        self.assertEqual(prev["done"], 0)
        with self.assertRaises(ValueError):
            build_report(
                m.state(),
                (dt.date.fromisoformat(today) + dt.timedelta(days=1)).isoformat(),
            )


if __name__ == "__main__":
    unittest.main()
