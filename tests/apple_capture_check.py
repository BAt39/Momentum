"""Isolated test of Apple capture routing; no real Apple/Telegram writes."""

import os, sys, tempfile, unittest, datetime as dt
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, calendar_tools as cal, telegram_ui as ui
from telegram_bridge import process, is_owner


class AppleCapture(unittest.TestCase):
    def setUp(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "test")

    def test_routing(self):
        cases = [
            (
                "Так, запиши мне напоминание, завтра в 19:00 купить молоко",
                "reminder",
                "ready",
            ),
            ("Напомни мне через пять минут выключить чайник", "reminder", "ready"),
            ("Напомни мне купить хлеб", "reminder", "ready"),
            ("Напомни мне завтра купить хлеб", "reminder", "ready"),
            ("Напомни мне завтра вечером позвонить", "reminder", "draft"),
            ("Запиши в календарь завтра в 15:00 тренировка", "calendar", "ready"),
            ("Календарь: встреча с другом", "calendar", "draft"),
            ("Сегодня купить молоко", "task", None),
            ("Заметка: хочу добавить напоминания в приложение", "note", None),
            ("Идея: календарь с напоминаниями", "idea", None),
        ]
        for i, (text, kind, status) in enumerate(cases):
            with self.subTest(text=text):
                rows = m.route(text, "telegram", "apple-check-" + str(i))
                self.assertEqual(len(rows), 1)
                self.assertEqual(rows[0]["kind"], kind)
                if status:
                    self.assertEqual(rows[0]["status"], status)
                again = m.route(text, "telegram", "apple-check-" + str(i))
                self.assertEqual(rows[0]["id"], again[0]["id"])
        records = {e["source_key"]: e for e in cal.list_events()}
        r = records["apple-check-0:0"]
        self.assertIn("T19:00", r["start_at"])
        self.assertIn("купить молоко", r["body"])
        self.assertEqual(r["record_kind"], "reminder")
        r = records["apple-check-1:0"]
        self.assertTrue(
            0
            < (
                dt.datetime.fromisoformat(r["start_at"]) - dt.datetime.now(m.ZONE)
            ).total_seconds()
            <= 305
        )
        self.assertIsNone(records["apple-check-2:0"]["event_date"])
        self.assertEqual(records["apple-check-3:0"]["all_day"], 1)
        self.assertIsNone(records["apple-check-4:0"]["start_at"])

    def test_mixed_and_voice(self):
        rows = m.route(
            "Напомни завтра в 9 купить кофе; идея: новая карта; календарь: завтра в 17:00 спорт",
            "telegram",
            "mixed",
        )
        self.assertEqual([x["kind"] for x in rows], ["reminder", "idea", "calendar"])

        def legacy(msg, send):
            return process(
                msg,
                send=send,
                fetch=lambda *a: m.attach_bytes(b"fake", "voice.ogg", "audio/ogg"),
                stt=lambda a: "Напомни мне завтра в 18:30 купить продукты",
            )

        calls = []

        def api(method, **kw):
            calls.append((method, kw))
            return {"message_id": 57}

        msg = {
            "message": {
                "from": {"id": 123},
                "chat": {"id": 123, "type": "private"},
                "message_id": 44,
                "voice": {"file_id": "test"},
            }
        }
        ui.dispatch(msg, api, is_owner, legacy)
        r = next(e for e in cal.list_events() if e["source_key"] == "tg:123:44:0")
        self.assertEqual(r["record_kind"], "reminder")
        self.assertIn("T18:30", r["start_at"])
        self.assertTrue(
            any(
                "Напоминание" in str(kw)
                for method, kw in calls
                if method == "sendMessage"
            )
        )
        ui.dispatch(msg, api, is_owner, legacy)
        self.assertEqual(
            sum(e["source_key"] == "tg:123:44:0" for e in cal.list_events()), 1
        )
        cal.synced(r["id"], "fake-apple-ref")
        self.assertEqual(
            next(e for e in cal.list_events() if e["id"] == r["id"])["status"], "synced"
        )

    def test_manual(self):
        r = cal.manual(
            dict(title="Тест без срока", record_kind="reminder", all_day=False)
        )
        self.assertIsNone(r["start_at"])
        self.assertEqual(r["status"], "ready")
        e = cal.edit(
            r["id"],
            dict(
                title="Тест с датой", start_at="2027-01-03T00:00:00+01:00", all_day=True
            ),
        )
        self.assertEqual(e["event_date"], "2027-01-03")
        self.assertIsNone(e["start_at"])
        self.assertEqual(e["record_kind"], "reminder")


if __name__ == "__main__":
    unittest.main()
