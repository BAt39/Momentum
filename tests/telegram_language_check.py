"""Offline regression for independently localized bot UI, profile and switching."""

import os, sys, tempfile, unittest, re
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui, telegram_branding as brand, telegram_bridge as bridge, telegram_l10n as loc


class LanguageTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "language_mock")

    def test_practical_language_switch(self):
        m.set_config("interface_language", "en")
        project = m.new_project("Личное")
        user_note = m.add_entry(
            {
                "kind": "note",
                "title": "Заметка",
                "body": "Это мой русский текст; Today",
                "project": project["id"],
            }
        )
        task = m.add_entry(
            {
                "kind": "task",
                "title": "Задача",
                "body": "Оригинальный текст",
                "due": m.today(),
                "project": project["id"],
            }
        )
        body, menu = ui.home(m.state(), welcome=True)
        self.assertIn("Welcome to Momentum", body)
        self.assertIn("remaining", body)
        self.assertIn("Today", str(menu))
        self.assertIn("Задача", body)
        body, menu = ui.detail(m.state(), user_note["id"])
        self.assertIn("Note · Личное", body)
        self.assertIn("Это мой русский текст; Today", body)
        self.assertIn("Заметка", body)
        self.assertIn("Append", str(menu))
        b, t = ui.priority_menu(task["id"], 3)
        self.assertIn("Task priority", b)
        self.assertIn("Normal", b)
        self.assertIn("Critical", str(t))
        b, t = ui.recap(m.state())
        self.assertIn("RECAP", b)
        self.assertIn("Edit locked", b)
        self.assertNotRegex(b, r"[А-Яа-яЁё]")
        self.assertIn("LIBRARY", ui.music_screen(m.state())[0])
        self.assertIn("Add music", str(ui.music_screen(m.state())[1]))
        self.assertIn("Calendar and reminders", ui.calendar_screen(m.state())[0])
        self.assertIn("All notes", str(ui.notes_folders(m.state())[1]))
        self.assertIn("sorting rules", ui.capture()[0])
        self.assertIn("previous", str(ui.recap(m.state())[1]).lower())
        self.assertEqual(loc.error_text("Текст пуст"), "Text is empty")
        # Full send path: original capture content remains Russian but receipt and menu labels are English.
        calls = []
        seq = 100

        def api(method, **kw):
            nonlocal seq
            calls.append((method, kw))
            seq += 1
            return {"message_id": seq}

        msg = {
            "message": {
                "chat": {"id": 123, "type": "private"},
                "from": {"id": 123},
                "message_id": 10,
                "text": "Note: важное примечание",
            }
        }
        ui.dispatch(msg, api, bridge.is_owner, bridge.process)
        receipts = [
            d
            for method, d in calls
            if method == "sendMessage" and d["text"].startswith("Saved:")
        ]
        self.assertEqual(len(receipts), 1)
        self.assertIn("важное примечание", receipts[0]["text"].lower())
        self.assertIn("Open", str(receipts[0]["reply_markup"]))
        # Same loaded process updates language on the next action, not at import time.
        m.set_config("interface_language", "ru")
        b, t = ui.home(m.state(), welcome=True)
        self.assertIn("Welcome to Momentum", b)
        self.assertIn("осталось", b)
        self.assertIn("Сегодня", str(t))
        self.assertIn("Заметки", ui.notes_folders(m.state())[0])
        self.assertEqual(loc.error_text("Текст пуст"), "Текст пуст")

    def test_profiles_and_language_change(self):
        token = "100000004" + ":" + ("E" * 35)
        calls = []

        def transport(method, payload, files=None):
            calls.append((method, payload))
            return True

        m.set_config("interface_language", "ru")
        for i in range(12):
            brand.configure(token, transport, now=100 + i)
        profile = [p for method, p in calls if method == "setMyDescription"]
        self.assertEqual(len(profile), 2)
        self.assertEqual(profile[0]["description"], profile[1]["description"])
        self.assertNotRegex(profile[0]["description"], r"[А-Яа-яЁё]")
        commands = [p for method, p in calls if method == "setMyCommands"]
        self.assertEqual(len(commands), 3)
        self.assertTrue(all(x["commands"] == commands[0]["commands"] for x in commands))
        self.assertEqual(commands[0]["commands"][0]["description"], "Главное меню")
        calls.clear()
        m.set_config("interface_language", "en")
        for i in range(12):
            brand.configure(token, transport, now=200 + i)
        self.assertEqual([x[0] for x in calls], ["setMyCommands"] * 3)
        self.assertTrue(
            all(p["commands"][0]["description"] == "Home" for _, p in calls)
        )
        self.assertEqual(
            {p.get("language_code", "") for _, p in calls}, {"", "ru", "en"}
        )
        m.set_config("interface_language", "ru")

    def test_transcribe_env(self):
        att = m.attach_bytes(b"local-fixture", "voice.ogg", "audio/ogg")
        env = {
            "MOMENTUM_TRANSCRIBE_CMD": "fixture command",
            "TELEGRAM_BOT_TOKEN": "private-fixture",
            "SECRET_KEY": "no",
            "PATH": "/usr/bin",
            "HOME": "/tmp",
        }
        with (
            patch.dict(os.environ, env, clear=True),
            patch.object(bridge.subprocess, "run") as run,
        ):
            run.return_value.stdout = "fixture transcript"
            self.assertEqual(bridge.transcribe(att), "fixture transcript")
            actual = run.call_args.kwargs["env"]
            self.assertNotIn("TELEGRAM_BOT_TOKEN", actual)
            self.assertNotIn("SECRET_KEY", actual)
            self.assertEqual(actual["PATH"], "/usr/bin")
            with self.assertRaises(ValueError):
                bridge.transcribe({"attachment": "../credentials"})
            self.assertEqual(run.call_count, 1)


if __name__ == "__main__":
    unittest.main()
