"""Research boards API and document invariants, isolated from personal records."""

import os, sys, tempfile, unittest, base64, copy
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, canvas_tools as cv


class CanvasTest(unittest.TestCase):
    def setUp(self):
        m.init()

    def test_full_document(self):
        b = cv.create({"title": "Research"})
        self.assertEqual(len(b["nodes"]), 0)
        photo = m.attach_bytes(
            base64.b64decode(
                "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aKc0AAAAASUVORK5CYII="
            ),
            "sample.png",
            "image/png",
        )
        self.assertEqual(cv.photo(photo), photo)
        a = dict(
            id="a",
            title="Photo",
            body="Description",
            x=12,
            y=48,
            width=244,
            photo=photo["attachment"],
            photo_name="sample.png",
            entry_id=None,
            annotations=[
                dict(
                    id="r",
                    kind="rectangle",
                    x1=0.1,
                    y1=0.2,
                    x2=0.6,
                    y2=0.9,
                    color="#AABBCC",
                    fill=True,
                    stroke=False,
                    line_width=3,
                )
            ],
        )
        z = dict(
            id="z",
            title="Other",
            body="Note",
            x=400,
            y=120,
            width=244,
            photo=None,
            annotations=[],
        )
        b.update(
            nodes=[a, z],
            edges=[{"id": "e", "source": "a", "target": "z", "label": "Relation"}],
        )
        saved = cv.save(b["id"], b)
        self.assertEqual(saved["revision"], 1)
        self.assertEqual(cv.get(b["id"]), saved)
        self.assertEqual(saved["nodes"][0]["annotations"][0]["fill"], True)
        self.assertEqual(saved["edges"][0]["label"], "Relation")
        with self.assertRaises(ValueError):
            cv.save(b["id"], b)
        wrong = copy.deepcopy(saved)
        wrong["edges"][0]["target"] = "missing"
        with self.assertRaises(ValueError):
            cv.save(b["id"], wrong)
        wrong = copy.deepcopy(saved)
        wrong["nodes"][0]["photo"] = "../outside.png"
        with self.assertRaises(ValueError):
            cv.save(b["id"], wrong)
        wrong = copy.deepcopy(saved)
        wrong["nodes"][0]["annotations"][0]["x1"] = 2
        with self.assertRaises(ValueError):
            cv.save(b["id"], wrong)
        self.assertEqual(cv.get(b["id"]), saved)
        cv.archive(b["id"])
        self.assertFalse(any(x["id"] == b["id"] for x in cv.lists()))
        self.assertTrue((m.DATA / "files" / photo["attachment"]).is_file())

    def test_relation_style_legacy_and_validation(self):
        import json

        b = cv.create({"title": "Styled"})
        nodes = [
            {
                "id": i,
                "title": i,
                "body": "",
                "x": 30 + 300 * j,
                "y": 50,
                "width": 244,
                "annotations": [],
            }
            for j, i in enumerate(["a", "b", "c"])
        ]
        old = {
            "nodes": nodes,
            "edges": [{"id": "old", "source": "a", "target": "b", "label": "Legacy"}],
        }
        # Simulate previously saved database document, no style/direction/dashed fields.
        with m.db() as c:
            c.execute(
                "UPDATE canvas_boards SET document=? WHERE id=?",
                (json.dumps(old), b["id"]),
            )
        loaded = cv.get(b["id"])
        self.assertNotIn("style", loaded["edges"][0])
        saved = cv.save(b["id"], loaded)
        self.assertEqual(
            saved["edges"][0],
            dict(
                id="old",
                source="a",
                target="b",
                label="Legacy",
                style="straight",
                direction="forward",
                dashed=False,
            ),
        )
        saved["edges"] = [
            dict(
                id="curve",
                source="a",
                target="b",
                label="Curved",
                style="curve",
                direction="both",
                dashed=True,
            ),
            dict(
                id="elbow",
                source="b",
                target="c",
                label="Elbow",
                style="elbow",
                direction="none",
                dashed=False,
            ),
        ]
        saved = cv.save(b["id"], saved)
        self.assertEqual(cv.get(b["id"]), saved)
        self.assertEqual(saved["edges"][0]["style"], "curve")
        self.assertEqual(saved["edges"][0]["direction"], "both")
        self.assertTrue(saved["edges"][0]["dashed"])
        self.assertEqual(saved["edges"][1]["direction"], "none")
        # Older app changes only label; omitted new keys must not erase the existing style.
        legacy_client = copy.deepcopy(saved)
        for k in ("style", "direction", "dashed"):
            legacy_client["edges"][0].pop(k)
        legacy_client["edges"][0]["label"] = "Updated label"
        saved = cv.save(b["id"], legacy_client)
        self.assertEqual(saved["edges"][0]["style"], "curve")
        self.assertEqual(saved["edges"][0]["direction"], "both")
        self.assertTrue(saved["edges"][0]["dashed"])
        self.assertEqual(saved["edges"][0]["label"], "Updated label")
        for field, value in [
            ("style", "unknown"),
            ("style", []),
            ("direction", "reverse"),
            ("direction", None),
            ("dashed", "true"),
            ("dashed", 1),
        ]:
            invalid = copy.deepcopy(saved)
            invalid["edges"][0][field] = value
            with self.assertRaises(ValueError):
                cv.save(b["id"], invalid)
        self.assertEqual(cv.get(b["id"]), saved)

    def test_http(self):
        import threading, urllib.request, urllib.error, json

        server = m.ThreadingHTTPServer(("127.0.0.1", 0), m.Handler)
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()
        base = "http://127.0.0.1:" + str(server.server_port) + "/api/"

        def req(path, method="GET", payload=None, auth=True):
            headers = {"Content-Type": "application/json"}
            if auth:
                headers.update(
                    {"X-Momentum-Key": m.config("csrf"), "X-Momentum-Auth": m.api_key()}
                )
            r = urllib.request.Request(
                base + path,
                data=json.dumps(payload).encode() if payload is not None else None,
                headers=headers,
                method=method,
            )
            with urllib.request.urlopen(r, timeout=4) as f:
                return json.load(f)

        try:
            with self.assertRaises(urllib.error.HTTPError) as err:
                req("canvas", "POST", {"title": "No auth"}, False)
            self.assertEqual(err.exception.code, 403)
            b = req("canvas", "POST", {"title": "Test HTTP"})
            self.assertEqual(req("canvas/" + b["id"])["revision"], 0)
            b["nodes"] = [
                {
                    "id": "one",
                    "title": "Test card",
                    "body": "Test body",
                    "x": 100,
                    "y": 100,
                    "width": 244,
                    "annotations": [],
                },
                {
                    "id": "two",
                    "title": "Target",
                    "body": "",
                    "x": 400,
                    "y": 100,
                    "width": 244,
                    "annotations": [],
                },
            ]
            b["edges"] = [
                {
                    "id": "relation",
                    "source": "one",
                    "target": "two",
                    "label": "Uses",
                    "style": "elbow",
                    "direction": "both",
                    "dashed": True,
                }
            ]
            b = req("canvas/" + b["id"], "PATCH", b)
            self.assertEqual(b["revision"], 1)
            self.assertEqual(req("canvas/" + b["id"])["nodes"][0]["body"], "Test body")
            self.assertEqual(req("canvas/" + b["id"])["edges"][0], b["edges"][0])
            self.assertTrue(req("canvas/" + b["id"], "DELETE", {})["ok"])
        finally:
            server.shutdown()
            server.server_close()


if __name__ == "__main__":
    unittest.main()
