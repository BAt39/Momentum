import os, sys, tempfile, unittest, datetime as dt
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, note_tools as n, calendar_tools as cal, telegram_ui as ui
from telegram_bridge import is_owner, process


class NoteCalendar(unittest.TestCase):
    def test_notes_and_event(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "test")
        e = m.route("Список покупок: молоко, хлеб, яблоки")[0]
        s = m.state()
        self.assertEqual(len(s["entries"]), 1)
        self.assertEqual(e["kind"], "note")
        self.assertEqual(len(s["note_items"]), 3)
        self.assertEqual(s["note_folders"][0]["name"], "Покупки")
        f = s["note_items"][0]
        n.set_item(f["id"], True)
        self.assertTrue(m.state()["note_items"][0]["done"])
        calls = []

        def api(method, **kw):
            calls.append((method, kw))
            return {"message_id": 111}

        cb = {
            "callback_query": {
                "id": "a",
                "from": {"id": 123},
                "data": "noteappend:" + e["id"],
                "message": {"chat": {"id": 123, "type": "private"}, "message_id": 111},
            }
        }
        ui.dispatch(cb, api, is_owner, process)
        msg = {
            "message": {
                "from": {"id": 123},
                "chat": {"id": 123, "type": "private"},
                "message_id": 9,
                "text": "Ещё вода",
            }
        }
        ui.dispatch(msg, api, is_owner, process)
        ui.dispatch(msg, api, is_owner, process)
        self.assertEqual(len(m.state()["entries"]), 1)
        self.assertEqual(m.state()["entries"][0]["body"].count("Ещё вода"), 1)
        event = m.route(
            "Календарь: завтра в 15:00 тренировка", "telegram", "calendar-test"
        )[0]
        self.assertEqual(event["kind"], "calendar")
        stored = cal.list_events()[0]
        self.assertEqual(stored["status"], "ready")
        self.assertIn("T15:00", stored["start_at"])
        again = m.route(
            "Календарь: завтра в 15:00 тренировка", "telegram", "calendar-test"
        )
        self.assertEqual(again[0]["id"], event["id"])
        missing = m.route("Календарь: встреча с другом")[0]
        self.assertEqual(missing["status"], "draft")
        self.assertEqual(len(m.state()["entries"]), 1)
        cal.synced(stored["id"], "test-event-ref")
        self.assertEqual(
            next(x for x in cal.list_events() if x["id"] == stored["id"])["status"],
            "synced",
        )


if __name__ == "__main__":
    unittest.main()
