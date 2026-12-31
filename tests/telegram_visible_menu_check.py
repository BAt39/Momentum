import os, sys, tempfile, unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui
from telegram_bridge import is_owner, process


class Test(unittest.TestCase):
    def test_visible_menu_no_spam(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "mock_bot")
        m.set_config(ui.menu_key(123), 26)
        calls = []

        def api(method, **kw):
            calls.append((method, kw))
            if method == "sendMessage":
                return {"message_id": 51}
            if method == "editMessageText":
                return {"not_modified": True}
            return True

        def msg(sender, text, n):
            return {
                "message": {
                    "from": {"id": sender},
                    "chat": {"id": sender, "type": "private"},
                    "message_id": n,
                    "text": text,
                }
            }

        ui.dispatch(msg(123, "/start", 50), api, is_owner, process)
        self.assertEqual([x[0] for x in calls], ["sendMessage", "deleteMessage"])
        self.assertEqual(calls[-1][1]["message_id"], 26)
        self.assertEqual(m.config(ui.menu_key(123)), "51")
        calls.clear()
        ui.dispatch(msg(123, "/start", 50), api, is_owner, process)
        self.assertEqual([x[0] for x in calls], ["editMessageText"])
        calls.clear()
        ui.dispatch(
            {
                "callback_query": {
                    "id": "a",
                    "from": {"id": 123},
                    "data": "home",
                    "message": {
                        "chat": {"id": 123, "type": "private"},
                        "message_id": 51,
                    },
                }
            },
            api,
            is_owner,
            process,
        )
        self.assertEqual(
            [x[0] for x in calls], ["answerCallbackQuery", "editMessageText"]
        )
        calls.clear()
        ui.dispatch(msg(999, "/start", 52), api, is_owner, process)
        self.assertEqual(calls, [])

        def fails(method, **kw):
            if method == "sendMessage":
                raise RuntimeError("network")
            raise AssertionError("must not retire existing menu before sending")

        with self.assertRaises(RuntimeError):
            ui.dispatch(msg(123, "/menu", 52), fails, is_owner, process)
        self.assertEqual(m.config(ui.menu_key(123)), "51")


if __name__ == "__main__":
    unittest.main()
