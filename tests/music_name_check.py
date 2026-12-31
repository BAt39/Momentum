import os, sys, tempfile, unittest, subprocess, shutil
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, music_library as ml, telegram_ui as ui


class MusicNames(unittest.TestCase):
    def test_names(self):
        self.assertEqual(
            ui.audio_name(
                {
                    "file_name": "track.m4a",
                    "title": "Real Title",
                    "performer": "Artist",
                    "mime_type": "audio/mp4",
                }
            ),
            "Real Title - Artist.m4a",
        )
        self.assertEqual(
            ui.audio_name({"file_name": "My File.mp3", "mime_type": "audio/mpeg"}),
            "My File.mp3",
        )
        self.assertEqual(
            ui.audio_name(
                {
                    "title": "Other Title",
                    "performer": "Artist",
                    "mime_type": "audio/mpeg",
                }
            ),
            "Other Title - Artist.mp3",
        )
        self.assertEqual(
            ui.audio_name({"file_name": "track.m4a", "mime_type": "audio/mp4"}),
            "track.m4a",
        )
        self.assertEqual(
            ui.audio_name(
                {
                    "file_name": "song.mp3",
                    "title": "Artist - Song",
                    "performer": "Artist",
                    "mime_type": "audio/mpeg",
                }
            ),
            "Artist - Song.mp3",
        )
        self.assertNotIn(
            "/",
            ui.audio_name(
                {
                    "file_name": "track.m4a",
                    "title": "A/B",
                    "performer": "Artist",
                    "mime_type": "audio/mp4",
                }
            ),
        )
        m.init()
        ffmpeg = shutil.which("ffmpeg") or "/opt/homebrew/bin/ffmpeg"
        file = Path(TMP.name) / "fixture.m4a"
        subprocess.run(
            [
                ffmpeg,
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "anullsrc=r=8000:cl=mono",
                "-t",
                "0.1",
                "-c:a",
                "aac",
                "-metadata",
                "title=Fixture Title",
                "-metadata",
                "artist=Fixture Artist",
                str(file),
            ],
            check=True,
            timeout=15,
        )
        data = file.read_bytes()
        item = ml.add_local(data, "track.m4a", "tg-music:mock:123:1")
        keep = ml.add_local(data, "Original name.m4a", "tg-music:mock:123:2")
        manual = ml.add_local(data, "track.m4a")
        self.assertEqual(
            ml.repair_telegram_names(), ["Fixture Title - Fixture Artist.m4a"]
        )
        self.assertEqual(ml.repair_telegram_names(), [])
        rows = {r["id"]: r for r in ml.rows()}
        self.assertEqual(rows[item["id"]]["name"], "Fixture Title - Fixture Artist.m4a")
        self.assertEqual(rows[keep["id"]]["name"], "Original name.m4a")
        self.assertEqual(rows[manual["id"]]["name"], "track.m4a")
        self.assertEqual(
            (m.DATA / "music" / rows[item["id"]]["path"]).read_bytes(), data
        )


if __name__ == "__main__":
    unittest.main()
