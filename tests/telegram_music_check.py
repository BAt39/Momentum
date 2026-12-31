import os, sys, tempfile, unittest, io, wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, telegram_ui as ui, music_library as ml
from telegram_bridge import is_owner, process


class MusicTest(unittest.TestCase):
    def test_music_note_separation(self):
        m.init()
        m.set_config("telegram_owner", "123")
        m.set_config("telegram_username", "mock_bot")
        stream = io.BytesIO()
        with wave.open(stream, "wb") as w:
            w.setparams((1, 2, 8000, 800, "NONE", "not compressed"))
            w.writeframes(b"\0" * 1600)
        data = stream.getvalue()
        calls = []
        downloads = []

        def api(method, **kw):
            calls.append((method, kw))
            return {"message_id": 100 + len(calls)}

        def fetch(fid, name, typ):
            downloads.append(fid)
            return m.attach_bytes(data, name, typ)

        def legacy(msg, send=None):
            return process(
                msg,
                send=send or (lambda *a: None),
                fetch=fetch,
                stt=lambda a: "Сегодня проверить ранг, приоритет пять",
            )

        def message(id, number, audio=None, caption="", reply=None, **extra):
            obj = {
                "from": {"id": id},
                "chat": {"id": id, "type": "private"},
                "message_id": number,
                "caption": caption,
                **extra,
            }
            if audio:
                obj["audio"] = audio
            if reply:
                obj["reply_to_message"] = {"message_id": reply}
            return {"message": obj}

        track = {
            "file_id": "local-test",
            "mime_type": "audio/wav",
            "file_name": "silent-fixture.wav",
            "file_size": len(data),
        }
        ui.dispatch(message(999, 1, track), api, is_owner, legacy, fetch)
        self.assertEqual(downloads, [])
        ui.dispatch(message(123, 2, track), api, is_owner, legacy, fetch)
        self.assertEqual(len(ml.rows()), 1)
        self.assertEqual(len(m.state()["entries"]), 0)
        self.assertEqual((m.DATA / "music" / ml.rows()[0]["path"]).read_bytes(), data)
        self.assertTrue(
            any(
                "Музыка сохранена" in kwargs.get("text", "")
                for method, kwargs in calls
                if method == "sendMessage"
            )
        )
        ui.dispatch(message(123, 2, track), api, is_owner, legacy, fetch)
        self.assertEqual(len(ml.rows()), 1)
        self.assertEqual(len(downloads), 1)
        ui.dispatch(
            message(123, 3, track, caption="Заметка: аудио референс"),
            api,
            is_owner,
            legacy,
            fetch,
        )
        note = m.state()["entries"][0]
        self.assertEqual(note["kind"], "note")
        self.assertEqual(len(note["attachments"]), 1)
        self.assertEqual(len(ml.rows()), 1)
        m.link_telegram(123, 222, note["id"])
        ui.dispatch(message(123, 4, track, reply=222), api, is_owner, legacy, fetch)
        self.assertEqual(len(m.state()["entries"][0]["attachments"]), 2)
        self.assertEqual(len(ml.rows()), 1)
        ui.dispatch(
            message(123, 5, track, caption="В библиотеку", reply=222),
            api,
            is_owner,
            legacy,
            fetch,
        )
        self.assertEqual(len(ml.rows()), 2)
        ui.dispatch(message(123, 6, document=track), api, is_owner, legacy, fetch)
        self.assertEqual(len(ml.rows()), 3)
        ui.dispatch(
            message(
                123,
                7,
                caption="/music https://open.spotify.com/track/1234567890123456789012",
            ),
            api,
            is_owner,
            legacy,
            fetch,
        )
        self.assertEqual(len(ml.rows()), 4)
        self.assertEqual(sum(r["kind"] == "link" for r in ml.rows()), 1)
        self.assertIn("БИБЛИОТЕКА", calls[-1][1]["text"])
        ui.dispatch(
            message(123, 8, track | {"file_size": 21 * 1024 * 1024}),
            api,
            is_owner,
            legacy,
            fetch,
        )
        self.assertIn("больше 20 МБ", calls[-1][1]["text"])
        ui.dispatch(
            message(123, 9, voice={"file_id": "voice"}), api, is_owner, legacy, fetch
        )
        self.assertEqual(len(ml.rows()), 4)
        self.assertTrue(
            any(
                x["kind"] == "task" and x["priority"] == 5 for x in m.state()["entries"]
            )
        )
        m.init()
        self.assertEqual(len(ml.rows()), 4)


if __name__ == "__main__":
    unittest.main()
