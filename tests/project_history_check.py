import os, sys, tempfile, unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, project_history as h


class Test(unittest.TestCase):
    def test_versions_and_audit(self):
        m.init()
        p = m.new_project("The Hunt Begins")
        q = m.new_project("Study")
        old = m.add_entry(
            {"kind": "idea", "title": "Existing idea", "project": p["id"]}
        )
        self.assertIsNone(old["version_id"])
        v1 = h.create_version(p["id"], "0.1", "First release", "initial")
        v2 = h.create_version(p["id"], "0.2", "Second release")
        e = m.add_entry({"kind": "task", "title": "New task", "project": p["id"]})
        self.assertEqual(e["version_id"], v2["id"])
        f = m.add_entry(
            {
                "kind": "idea",
                "title": "Version one idea",
                "project": p["id"],
                "version_id": v1["id"],
            }
        )
        self.assertEqual(f["version_id"], v1["id"])
        with self.assertRaises(ValueError):
            m.patch_entry(e["id"], {"project": q["id"], "version_id": v1["id"]})
        m.patch_entry(e["id"], {"title": "Better title", "body": "Full idea"})
        m.patch_entry(e["id"], {"done": True})
        m.patch_entry(e["id"], {"done": True})
        m.patch_entry(e["id"], {"version_id": v1["id"]})
        m.trash_entry(e["id"])
        m.restore_entry(e["id"])
        m.patch_entry(e["id"], {"project": q["id"]})
        p_history = h.get_history(p["id"])
        q_history = h.get_history(q["id"])
        actions = [x["action"] for x in p_history["events"]]
        self.assertEqual(actions.count("completed"), 1)
        self.assertIn("version_changed", actions)
        self.assertIn("trashed", actions)
        self.assertIn("restored", actions)
        self.assertIn("moved_out", actions)
        self.assertIn("moved_in", [x["action"] for x in q_history["events"]])
        edit = next(x for x in p_history["events"] if x["action"] == "edited")
        self.assertEqual(edit["before"]["title"], "New task")
        self.assertEqual(edit["after"]["title"], "Better title")
        h.activate(p["id"], v1["id"])
        g = m.add_entry(
            {"kind": "note", "project": p["id"], "title": "Active version note"}
        )
        self.assertEqual(g["version_id"], v1["id"])
        self.assertEqual(len(m.state()["versions"]), 2)
        self.assertIsNone(
            next(x for x in m.state()["entries"] if x["id"] == old["id"])["version_id"]
        )


if __name__ == "__main__":
    unittest.main()
