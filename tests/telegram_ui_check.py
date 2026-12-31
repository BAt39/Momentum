import os, sys, tempfile, unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui
from telegram_bridge import is_owner, process


class Test(unittest.TestCase):
    def test_owner_only_full_cycle(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "mock_bot")
        calls = []

        def api(method, **kw):
            calls.append((method, kw))
            return {"message_id": 100 + len(calls)}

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
                    "id": "unique",
                    "from": {"id": sender},
                    "data": data,
                    "message": {
                        "chat": {"id": sender, "type": "private"},
                        "message_id": 200,
                    },
                }
            }

        # Validate that another person cannot see the data or invoke actions.
        ui.dispatch(msg(999, "/today", 1), api, is_owner, process)
        self.assertFalse(calls)
        ui.dispatch(msg(123, "/start", 2), api, is_owner, process)
        self.assertIn("M O M E N T U M", calls[-1][1]["text"])
        self.assertTrue(calls[-1][1]["reply_markup"]["inline_keyboard"])
        ui.dispatch(msg(123, "Сегодня: задача <важно>&", 3), api, is_owner, process)
        st = m.state()
        self.assertEqual(len(st["entries"]), 1)
        eid = st["entries"][0]["id"]
        receipt_idx = next(
            i
            for i, (method, kw) in enumerate(calls, 1)
            if method == "sendMessage" and "&lt;важно&gt;&amp;" in kw["text"]
        )
        linked_msg = 100 + receipt_idx
        self.assertGreater(int(m.config(ui.menu_key(123))), linked_msg)
        self.assertEqual(m.telegram_link(123, linked_msg), eid)
        ui.dispatch(cb(999, "done:" + eid), api, is_owner, process)
        self.assertFalse(m.state()["entries"][0]["completed"])
        ui.dispatch(cb(123, "done:" + eid), api, is_owner, process)
        self.assertIn("answerCallbackQuery", [x[0] for x in calls[-4:]])
        self.assertTrue(m.state()["entries"][0]["completed"])
        old = m.state()["entries"][0]["completed"]
        ui.dispatch(cb(123, "done:" + eid), api, is_owner, process)
        self.assertEqual(old, m.state()["entries"][0]["completed"])
        ui.dispatch(cb(123, "due:" + eid + ":tomorrow"), api, is_owner, process)
        self.assertNotEqual(m.state()["entries"][0]["due"], m.today())
        p = m.new_project("The Hunt Begins")
        ui.dispatch(cb(123, "assign:" + eid + ":" + p["id"]), api, is_owner, process)
        self.assertEqual(m.state()["entries"][0]["project"], p["id"])
        pic = msg(
            123,
            "",
            4,
            photo=[{"file_id": "x"}],
            reply_to_message={"message_id": linked_msg},
            caption="Референс",
        )

        def fetch(*args):
            return m.attach_bytes(b"image", "ref.png", "image/png")

        ui.dispatch(pic, api, is_owner, process, fetch)
        ui.dispatch(pic, api, is_owner, process, fetch)
        e = m.state()["entries"][0]
        self.assertEqual(len(e["attachments"]), 1)
        self.assertEqual(e["attachments"][0]["caption"], "Референс")
        self.assertEqual(len(m.state()["entries"]), 1)
        m.attach_to_entry(
            eid, m.attach_bytes(b"doc", "note.txt", "text/plain"), "Второе"
        )
        self.assertEqual(len(m.state()["entries"][0]["attachments"]), 2)
        ui.dispatch(cb(123, "setkind:" + eid + ":note"), api, is_owner, process)
        self.assertEqual(m.state()["entries"][0]["kind"], "note")
        self.assertIsNone(m.state()["entries"][0]["due"])
        self.assertFalse(m.state()["entries"][0]["completed"])
        ui.configure_menu(api)
        self.assertEqual(calls[-3][0], "setMyCommands")


if __name__ == "__main__":
    unittest.main()
