import os, sys, tempfile, unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui
from telegram_bridge import is_owner, process


class AlbumTest(unittest.TestCase):
    def test_album_menu_trash(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "test")
        calls = []
        sequence = 0

        def api(method, **kw):
            nonlocal sequence
            calls.append((method, kw))
            if method == "sendMessage":
                sequence += 1
                return {"message_id": 100 + sequence}
            if method == "editMessageText":
                return {"message_id": kw["message_id"]}
            return {}

        def msg(sender, text, n, **kw):
            return {
                "message": {
                    "from": {"id": sender},
                    "chat": {"id": sender, "type": "private"},
                    "message_id": n,
                    "text": text,
                    **kw,
                }
            }

        def cb(sender, data):
            return {
                "callback_query": {
                    "id": "a",
                    "from": {"id": sender},
                    "data": data,
                    "message": {
                        "chat": {"id": sender, "type": "private"},
                        "message_id": 500,
                    },
                }
            }

        # All navigation commands share one Telegram menu message.
        for i, command in enumerate(["/start", "/today", "/recap", "/projects"], 1):
            ui.dispatch(msg(123, command, i), api, is_owner, process)
        self.assertEqual(sum(meth == "sendMessage" for meth, _ in calls), 1)
        self.assertEqual(sum(meth == "editMessageText" for meth, _ in calls), 3)

        # Album caption may arrive on a later update. Only one receipt and one note.
        def fetch(*args):
            return m.attach_bytes(b"photo", "ref.jpg", "image/jpeg")

        for n, caption in [
            (10, ""),
            (11, "Заметка: референсы для проекта"),
            (12, ""),
            (13, ""),
        ]:
            ui.dispatch(
                msg(
                    123,
                    "",
                    n,
                    photo=[{"file_id": str(n)}],
                    media_group_id="album1",
                    caption=caption,
                ),
                api,
                is_owner,
                process,
                fetch,
            )
        self.assertEqual(len(m.state()["entries"]), 1)
        e = m.state()["entries"][0]
        self.assertEqual(e["kind"], "note")
        self.assertEqual(len(e["attachments"]), 4)
        self.assertIn("референсы", e["title"].lower())
        self.assertEqual(sum(meth == "sendMessage" for meth, _ in calls), 3)
        self.assertGreater(
            int(m.config(ui.menu_key(123))), m.album(123, "album1")["receipt"]
        )
        ui.dispatch(
            msg(123, "", 12, photo=[{"file_id": "12"}], media_group_id="album1"),
            api,
            is_owner,
            process,
            fetch,
        )
        self.assertEqual(len(m.state()["entries"][0]["attachments"]), 4)
        ui.dispatch(cb(999, "trash-do:" + e["id"]), api, is_owner, process)
        self.assertEqual(len(m.state()["entries"]), 1)
        ui.dispatch(cb(123, "trash-do:" + e["id"]), api, is_owner, process)
        self.assertEqual(len(m.state()["entries"]), 0)
        self.assertEqual(len(m.trash_entries()), 1)
        ui.dispatch(cb(123, "restore:" + e["id"]), api, is_owner, process)
        self.assertEqual(len(m.state()["entries"]), 1)
        self.assertEqual(len(m.state()["entries"][0]["attachments"]), 4)


if __name__ == "__main__":
    unittest.main()
