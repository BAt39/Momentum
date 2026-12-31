import os, sys, tempfile, unittest
from unittest.mock import patch

sys.path.insert(0, os.path.dirname(os.path.dirname(__file__)))
tmp = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = tmp.name
import momentum as m, telegram_config as tc
from telegram_bridge import process


class Pairing(unittest.TestCase):
    def test_connection_and_pairing(self):
        m.init()
        fake = "100000003" + ":" + ("D" * 35)

        def mock(token, method, *args, **kwargs):
            self.assertEqual(token, fake)
            return (
                {"is_bot": True, "username": "momentum_test_bot"}
                if method == "getMe"
                else {"url": ""}
            )

        with patch.object(tc, "request", mock):
            result = tc.connect(fake)
        self.assertTrue(result["configured"])
        self.assertFalse(result["owner"])
        self.assertTrue(result["pair_code"])
        self.assertNotIn(fake, str(result))
        self.assertNotIn(fake, str(m.state()))
        self.assertEqual((m.DATA / "telegram.token").stat().st_mode & 0o777, 0o600)
        receipts = []

        def msg(who, text, num):
            return {
                "from": {"id": who},
                "chat": {"id": who, "type": "private"},
                "message_id": num,
                "text": text,
            }

        process(msg(999, "/start wrong", 1), lambda *a: receipts.append(a))
        self.assertFalse(tc.status()["owner"])
        process(
            msg(321, "/start " + result["pair_code"], 2), lambda *a: receipts.append(a)
        )
        self.assertTrue(tc.status()["owner"])
        self.assertEqual(tc.status()["pair_code"], "")
        process(msg(999, "Сегодня чужая задача", 3), lambda *a: receipts.append(a))
        self.assertEqual(m.state()["entries"], [])
        process(msg(321, "Сегодня: моя задача", 4), lambda *a: receipts.append(a))
        self.assertEqual(len(m.state()["entries"]), 1)
        tc.disconnect()
        self.assertFalse(tc.status()["configured"])
        self.assertFalse((m.DATA / "telegram.token").exists())


if __name__ == "__main__":
    unittest.main()
