import os, sys, tempfile, unittest, sqlite3
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui
from telegram_bridge import is_owner, process


class PriorityTest(unittest.TestCase):
    def test_priority_flow(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "mock_bot")
        old = m.add_entry({"kind": "task", "title": "Старая"})
        self.assertEqual(old["priority"], 3)
        raw = "Сегодня выучить слова, приоритет четыре из пяти; завтра позвонить, приоритет 5; задача: разобрать записи, приоритет 1"
        es = m.route(raw)
        self.assertEqual([x["priority"] for x in es], [4, 5, 1])
        self.assertEqual(es[0]["title"], "Выучить слова")
        self.assertEqual(
            [x["body"] for x in es],
            ["Сегодня выучить слова", "завтра позвонить", "задача: разобрать записи"],
        )
        self.assertTrue(all(x["original"] == raw for x in es))
        mixed = "Задача: отправить важный документ. Приоритет 4 из 5. Важно."
        e = m.route(mixed, "telegram")[0]
        self.assertEqual(e["priority"], 4)
        self.assertEqual(e["body"], "Задача: отправить важный документ")
        self.assertEqual(e["original"], mixed)
        self.assertEqual(
            m.route("Очень важно доделать интерфейс", "telegram")[0]["priority"], 5
        )
        self.assertEqual(
            m.route("Сегодня важная встреча", "telegram")[0]["body"],
            "Сегодня важная встреча",
        )
        self.assertEqual(
            m.route("Сегодня проверить отчёт, важный", "telegram")[0]["priority"], 4
        )
        e2 = m.route("Важный, подготовить отчёт", "telegram")[0]
        self.assertEqual(e2["priority"], 4)
        self.assertEqual(e2["body"], "подготовить отчёт")
        self.assertEqual(
            m.route("Заметка: приоритет 5; это важно", single=True)[0]["body"],
            "Заметка: приоритет 5; это важно",
        )
        screen, _ = ui.detail(m.state(), e["id"])
        self.assertNotIn("Приоритет 4 из 5", screen)
        self.assertIn("4/5", screen)
        self.assertEqual(
            m.route("Сегодня оформить проект; приоритет 2")[0]["priority"], 2
        )
        self.assertEqual(m.route("Срочно позвонить")[0]["priority"], 5)
        self.assertEqual(m.route("Не срочно разобрать файлы")[0]["priority"], 2)
        self.assertEqual(
            m.route("Заметка: приоритет 5 не является задачей")[0]["kind"], "note"
        )
        self.assertEqual(m.route("Задача: отправить отчёт #p4")[0]["priority"], 4)
        for invalid in [0, 6, 2.5, True, "junk", None]:
            with self.assertRaises(ValueError):
                m.patch_entry(old["id"], {"priority": invalid})
        p = m.new_project("Проверка")
        e = m.add_entry(
            {"kind": "task", "title": "Проверка", "project": p["id"], "priority": 5}
        )
        m.patch_entry(e["id"], {"priority": 2})
        hist = __import__("project_history").get_history(p["id"])["events"]
        self.assertEqual(hist[0]["before"]["priority"], 5)
        self.assertEqual(hist[0]["after"]["priority"], 2)
        m.patch_entry(e["id"], {"kind": "note"})
        self.assertEqual(
            next(x for x in m.state()["entries"] if x["id"] == e["id"])["priority"], 3
        )
        active = sorted(
            [x for x in m.state()["entries"] if x["kind"] == "task"],
            key=m.task_order_key,
        )
        self.assertEqual(
            [x["priority"] for x in active],
            sorted([x["priority"] for x in active], reverse=True),
        )
        text, keyboard = ui.List(m.state(), "tasks")
        self.assertIn("5/5", text)
        calls = []

        def api(method, **kw):
            calls.append((method, kw))
            return {"message_id": 111}

        def cb(sender, data):
            return {
                "callback_query": {
                    "id": "x",
                    "from": {"id": sender},
                    "data": data,
                    "message": {
                        "chat": {"id": sender, "type": "private"},
                        "message_id": 200,
                    },
                }
            }

        ui.dispatch(cb(999, "setpriority:" + old["id"] + ":5"), api, is_owner, process)
        self.assertFalse(calls)
        ui.dispatch(cb(123, "priority:" + old["id"]), api, is_owner, process)
        self.assertIn("Приоритет задачи", calls[-1][1]["text"])
        ui.dispatch(cb(123, "setpriority:" + old["id"] + ":5"), api, is_owner, process)
        self.assertEqual(
            next(x for x in m.state()["entries"] if x["id"] == old["id"])["priority"], 5
        )
        self.assertEqual(calls[-2][0], "answerCallbackQuery")
        self.assertIn("5/5", calls[-1][1]["text"])
        m.init()
        self.assertEqual(
            next(x for x in m.state()["entries"] if x["id"] == old["id"])["priority"], 5
        )


if __name__ == "__main__":
    unittest.main()
