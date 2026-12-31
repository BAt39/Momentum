"""Isolated API regression: never use the installed workspace or contact Telegram."""

import base64, hashlib, hmac, http.client, json, os, sys, tempfile, threading, unittest
from pathlib import Path
from http.server import ThreadingHTTPServer

TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = str(Path(TMP.name) / "data")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import momentum as m

m.ROOT = Path(TMP.name)
m.init()
SERVER = ThreadingHTTPServer(("127.0.0.1", 0), m.Handler)
threading.Thread(target=SERVER.serve_forever, daemon=True).start()
PORT = SERVER.server_port
KEY = m.api_key()
CSRF = m.config("csrf")


def request(path, method="GET", payload=None, auth=True, csrf=True, headers=None):
    h = {}
    if auth:
        h["X-Momentum-Auth"] = KEY
    if csrf:
        h["X-Momentum-Key"] = CSRF
    if payload is not None:
        h["Content-Type"] = "application/json"
    h.update(headers or {})
    conn = http.client.HTTPConnection("127.0.0.1", PORT, timeout=5)
    conn.request(
        method,
        path,
        body=json.dumps(payload) if payload is not None else None,
        headers=h,
    )
    r = conn.getresponse()
    body = r.read()
    conn.close()
    return r.status, body


class Security(unittest.TestCase):
    def test_auth(self):
        for p in ("/api/state", "/api/canvas", "/api/trash", "/"):
            self.assertEqual(request(p, auth=False)[0], 403)
        self.assertEqual(request("/health", auth=False)[0], 200)
        self.assertEqual(request("/api/state")[0], 200)
        self.assertEqual(
            request("/api/state", headers={"Host": "evil.example"})[0], 403
        )
        self.assertEqual(
            request("/api/state", headers={"Origin": "https://evil.example"})[0], 403
        )
        self.assertEqual(
            request("/api/state", headers={"Sec-Fetch-Site": "cross-site"})[0], 403
        )
        self.assertEqual(
            request(
                "/api/preferences", "POST", {"interface_language": "en"}, csrf=False
            )[0],
            403,
        )

    def test_language_and_sql_literal(self):
        for lang in ("en", "ru"):
            self.assertEqual(
                request("/api/preferences", "POST", {"interface_language": lang})[0],
                200,
            )
            self.assertEqual(m.config("interface_language"), lang)
        self.assertEqual(
            request("/api/preferences", "POST", {"interface_language": "xx"})[0], 400
        )
        payload = "'; DROP TABLE entries; --"
        self.assertEqual(
            request(
                "/api/entries",
                "POST",
                {"kind": "note", "title": payload, "body": payload},
            )[0],
            200,
        )
        self.assertTrue(
            any(
                e["body"] == payload
                for e in json.loads(request("/api/state")[1])["entries"]
            )
        )

    def test_attachments(self):
        self.assertEqual(
            request(
                "/api/entries",
                "POST",
                {"kind": "note", "title": "bad", "attachment": "../../secret"},
            )[0],
            400,
        )
        content = b"test attachment"
        result = request(
            "/api/entries",
            "POST",
            {
                "kind": "note",
                "title": "fixture",
                "file": {
                    "name": "fixture.txt",
                    "data": base64.b64encode(content).decode(),
                },
            },
        )
        self.assertEqual(result[0], 200)
        name = json.loads(result[1])["attachment"]
        path = "/files/" + name
        self.assertEqual(request(path, auth=False)[0], 403)
        cap = hmac.new(KEY.encode(), path.encode(), hashlib.sha256).hexdigest()
        self.assertEqual(request(path + "?access=" + cap, auth=False), (200, content))
        self.assertEqual(
            request(path + "?access=" + cap[:-1] + "x", auth=False)[0], 403
        )
        symlink = m.DATA / "files" / ("a" * 32 + ".txt")
        target = Path(TMP.name) / "outside"
        target.write_text("not public")
        symlink.symlink_to(target)
        self.assertEqual(request("/files/" + symlink.name)[0], 404)
        with self.assertRaises(ValueError):
            m.safe_data_file("files", symlink.name)
        self.assertEqual((m.DATA / ".api-key").stat().st_mode & 0o777, 0o600)
        self.assertEqual((m.DATA / "files").stat().st_mode & 0o777, 0o700)


if __name__ == "__main__":
    try:
        unittest.main()
    finally:
        SERVER.shutdown()
        SERVER.server_close()
        TMP.cleanup()
