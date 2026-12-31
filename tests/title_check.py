import os, sys, tempfile, unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m


class TitleTest(unittest.TestCase):
    def test_original_and_title(self):
        m.init()
        p = m.new_project("The Hunt Begins")
        raw = "Сегодня выучить двадцать английских слов, завтра подготовить план проекта; идея для The Hunt Begins: улучшить звуки пещер."
        es = m.route(raw)
        self.assertEqual(len(es), 3)
        self.assertEqual(es[0]["title"], "Выучить двадцать английских слов")
        self.assertEqual(es[1]["title"], "Подготовить план проекта")
        self.assertEqual(es[2]["title"], "Улучшить звуки пещер")
        self.assertTrue(all(x["body"] == raw and x["original"] == raw for x in es))
        self.assertEqual(es[2]["project"], p["id"])
        text = "Короче, ну вот так, я хочу чтобы мы сделали совершенно новый интерфейс, потому что предыдущая версия выглядит странно. Там ещё много деталей."
        entry = m.route(text, single=True, default_kind="note")[0]
        self.assertLessEqual(len(entry["title"]), 76)
        self.assertEqual(entry["body"], text)


if __name__ == "__main__":
    unittest.main()
