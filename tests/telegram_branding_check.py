"""Offline mock only: bot identity, brand transport, and menu/album invariants."""

import io, json, os, sys, tempfile, unittest, urllib.error
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_branding as b, telegram_config as tc, telegram_ui as ui
from telegram_bridge import is_owner, process

FAKE = "100000000" + ":" + ("A" * 35)
OTHER = "100000001" + ":" + ("B" * 35)


class MockTelegram:
    def __init__(self):
        self.calls = []
        self.next = 100
        self.messages = {}
        self.fail = None

    def __call__(self, method, data, files=None):
        self.calls.append((method, data, files))
        if self.fail:
            error = self.fail(method, data, files)
            if error:
                raise error
        if method.startswith("setMy"):
            return True
        if method in {"sendPhoto", "sendMessage"}:
            self.next += 1
            res = {"message_id": self.next}
            self.messages[self.next] = method
            if method == "sendPhoto":
                if files:
                    assert (
                        "photo" in files
                        and files["photo"][1].startswith(b"\xff\xd8")
                        and "photo" not in data
                    )
                else:
                    assert data["photo"].startswith("file-")
                res["photo"] = [{"file_id": "file-" + str(self.next)}]
            return res
        if method in {"editMessageMedia", "editMessageCaption", "editMessageText"}:
            id = data["message_id"]
            expected = "sendMessage" if method == "editMessageText" else "sendPhoto"
            assert self.messages[id] == expected
            res = {"message_id": id}
            if method == "editMessageMedia":
                res["photo"] = [{"file_id": "file-edit-" + str(id)}]
            return res
        if method == "deleteMessage":
            self.messages.pop(data["message_id"], None)
        return True

    def api(self, method, **kw):
        return b.dispatch(FAKE, method, kw, self)


class BrandingTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        m.init()

    def test_profile(self):
        mock = MockTelegram()
        for i in range(10):
            b.configure(FAKE, mock, now=1000 + i)
        profile = [x for x in mock.calls if x[0].startswith("setMy")]
        self.assertEqual(len(profile), 9)
        name = next(x for x in profile if x[0] == "setMyName")
        self.assertEqual(name[1], {"name": "Momentum"})
        avatar = next(x for x in profile if x[0] == "setMyProfilePhoto")
        self.assertEqual(
            avatar[1], {"photo": {"type": "static", "photo": "attach://avatar"}}
        )
        self.assertEqual(avatar[2]["avatar"][2], "image/jpeg")
        self.assertEqual(
            {
                x[1].get("language_code", "")
                for x in profile
                if x[0] == "setMyDescription"
            },
            {"", "ru"},
        )
        self.assertEqual(
            {x[1].get("language_code", "") for x in profile if x[0] == "setMyCommands"},
            {"", "ru", "en"},
        )
        before = len(mock.calls)
        b.configure(FAKE.split(":")[0] + ":" + ("Z" * 35), mock, now=2000)
        self.assertEqual(len(mock.calls), before)
        mock2 = MockTelegram()
        mock2.fail = lambda method, *_: (
            tc.TelegramAPIError(404, "method not found")
            if method == "setMyProfilePhoto"
            else None
        )
        for i in range(20):
            b.configure(OTHER, mock2, now=1000 + i)
        self.assertEqual(sum(x[0] == "setMyProfilePhoto" for x in mock2.calls), 1)
        self.assertEqual(len(mock2.calls), 9)
        flaky = MockTelegram()
        attempts = []

        def fail(method, *_):
            if method == "setMyName":
                attempts.append(method)
                if len(attempts) == 1:
                    return RuntimeError("uncertain transport")

        flaky.fail = fail
        token = "100000002" + ":" + ("C" * 35)
        b.configure(token, flaky, now=1000)
        b.configure(token, flaky, now=1001)
        self.assertEqual(len(attempts), 1)
        b.configure(token, flaky, now=1016)
        self.assertEqual(len(attempts), 2)

    def test_menu_album_and_fallback(self):
        mock = MockTelegram()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "branding_mock")
        chat = 123

        def msg(n, text="", **kw):
            return {
                "message": {
                    "from": {"id": chat},
                    "chat": {"id": chat, "type": "private"},
                    "message_id": n,
                    "text": text,
                    **kw,
                }
            }

        def cb(mid, payload):
            return {
                "callback_query": {
                    "id": "c",
                    "from": {"id": chat},
                    "data": payload,
                    "message": {
                        "chat": {"id": chat, "type": "private"},
                        "message_id": mid,
                    },
                }
            }

        ui.dispatch(msg(1, "/start"), mock.api, is_owner, process)
        menu = int(m.config(ui.menu_key(chat)))
        self.assertEqual(mock.messages[menu], "sendPhoto")
        self.assertIn("Welcome to Momentum", mock.calls[-1][1]["caption"])
        self.assertTrue(mock.calls[-1][2]["photo"][0] == "home.jpg")
        ui.dispatch(cb(menu, "list:today:0"), mock.api, is_owner, process)
        self.assertEqual(mock.calls[-1][0], "editMessageMedia")
        self.assertEqual(mock.calls[-1][2]["brand"][0], "plan.jpg")
        ui.dispatch(cb(menu, "list:today:0"), mock.api, is_owner, process)
        self.assertEqual(mock.calls[-1][0], "editMessageCaption")
        ui.dispatch(cb(menu, "music:0"), mock.api, is_owner, process)
        self.assertEqual(mock.calls[-1][2]["brand"][0], "music.jpg")
        text = "<b>Длинный текст</b>\n" + "Я" * 1200
        ui.send_screen(mock.api, chat, (text, ui.keyboard([ui.home_button()])))
        plain = int(m.config(ui.menu_key(chat)))
        self.assertNotEqual(menu, plain)
        self.assertNotIn(menu, mock.messages)
        self.assertEqual(mock.messages[plain], "sendMessage")
        self.assertIn(text, [x[1].get("text") for x in mock.calls])
        ui.dispatch(cb(plain, "home"), mock.api, is_owner, process)
        menu = int(m.config(ui.menu_key(chat)))
        self.assertNotEqual(menu, plain)
        self.assertNotIn(plain, mock.messages)

        # User upload album receives just one permanent branded receipt; later
        # photos edit the original caption without an additional receipt.
        def fetch(*_):
            return m.attach_bytes(b"fixture", "p.jpg", "image/jpeg")

        ui.dispatch(
            msg(
                500,
                photo=[{"file_id": "a"}],
                media_group_id="brand-album",
                caption="Заметка: архив",
            ),
            mock.api,
            is_owner,
            process,
            fetch,
        )
        receipt = m.album(chat, "brand-album")["receipt"]
        self.assertEqual(mock.messages[receipt], "sendPhoto")
        self.assertGreater(int(m.config(ui.menu_key(chat))), receipt)
        ui.dispatch(
            msg(501, photo=[{"file_id": "b"}], media_group_id="brand-album"),
            mock.api,
            is_owner,
            process,
            fetch,
        )
        self.assertIn(receipt, mock.messages)
        self.assertTrue(
            any(
                x[0] == "editMessageCaption"
                and x[1]["message_id"] == receipt
                and "<b>2</b>" in x[1]["caption"]
                for x in mock.calls
            )
        )
        self.assertEqual(len(m.state()["entries"][0]["attachments"]), 2)
        # Cache is scoped to the bot and image's actual bytes. Other identity
        # must upload again instead of reusing the first bot's opaque file_id.
        other = MockTelegram()
        b.dispatch(
            OTHER, "sendMessage", {"chat_id": chat, "text": "M O M E N T U M"}, other
        )
        self.assertIsNotNone(other.calls[-1][2])
        b.dispatch(
            OTHER, "sendMessage", {"chat_id": chat, "text": "M O M E N T U M"}, other
        )
        self.assertIsNone(other.calls[-1][2])

        def invalid(method, data, files):
            if method == "sendPhoto" and not files:
                return tc.TelegramAPIError(
                    400, "Wrong file identifier/HTTP URL specified"
                )

        other.fail = invalid
        b.dispatch(
            OTHER, "sendMessage", {"chat_id": chat, "text": "M O M E N T U M"}, other
        )
        self.assertEqual([x[0] for x in other.calls[-2:]], ["sendPhoto", "sendPhoto"])
        self.assertIsNotNone(other.calls[-1][2])
        other.fail = lambda method, *_: (
            tc.TelegramAPIError(400, "Bad photo") if method == "sendPhoto" else None
        )
        b.dispatch(
            OTHER, "sendMessage", {"chat_id": chat, "text": "M O M E N T U M"}, other
        )
        self.assertEqual([x[0] for x in other.calls[-2:]], ["sendPhoto", "sendMessage"])
        other.fail = lambda method, *_: (
            RuntimeError("network") if method == "sendPhoto" else None
        )
        before = len(other.calls)
        with self.assertRaises(RuntimeError):
            b.dispatch(
                OTHER,
                "sendMessage",
                {"chat_id": chat, "text": "M O M E N T U M"},
                other,
            )
        self.assertEqual(len(other.calls) - before, 1)
        self.assertEqual(other.calls[-1][0], "sendPhoto")
        self.assertTrue(
            b.fits({"text": "<b>" + "Я" * 1024 + "</b>", "parse_mode": "HTML"})
        )
        self.assertFalse(b.fits({"text": "🙂" * 600}))

    def test_transport(self):
        class Response(io.BytesIO):
            pass

        with patch.object(
            tc.urllib.request,
            "urlopen",
            return_value=Response(b'{"ok":true,"result":true}'),
        ) as request:
            self.assertTrue(
                tc.request(
                    FAKE,
                    "setMyProfilePhoto",
                    {"photo": {"type": "static", "photo": "attach://avatar"}},
                    files={"avatar": ("avatar.jpg", b"fixture", "image/jpeg")},
                )
            )
            body = request.call_args.args[0].data
            self.assertIn(b'name="avatar"; filename="avatar.jpg"', body)
            self.assertIn(b"attach://avatar", body)

        def http_error(code, message):
            return urllib.error.HTTPError(
                "https://example.invalid",
                code,
                "fixture",
                None,
                io.BytesIO(json.dumps({"description": message}).encode()),
            )

        with patch.object(
            tc.urllib.request,
            "urlopen",
            side_effect=http_error(400, "Bad Request: message is not modified"),
        ):
            self.assertEqual(
                tc.request(FAKE, "editMessageCaption"), {"not_modified": True}
            )
        with patch.object(
            tc.urllib.request,
            "urlopen",
            side_effect=http_error(400, "Wrong file identifier"),
        ):
            with self.assertRaises(tc.TelegramAPIError):
                tc.request(FAKE, "sendPhoto")
        with patch.object(
            tc.urllib.request, "urlopen", side_effect=http_error(502, "upstream error")
        ):
            with self.assertRaises(RuntimeError) as err:
                tc.request(FAKE, "sendPhoto")
            self.assertNotIsInstance(err.exception, tc.TelegramAPIError)


if __name__ == "__main__":
    unittest.main()
