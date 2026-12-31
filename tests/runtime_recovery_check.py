"""Regression: FFprobe side-data CSV, empty videos, and Telegram retries."""

import os, sys, tempfile, subprocess, datetime as dt, json, unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
TMP = tempfile.TemporaryDirectory()
os.environ["MOMENTUM_DATA"] = TMP.name
import momentum as m, recap_reroll as r, telegram_config as tc, telegram_bridge as b


class Recovery(unittest.TestCase):
    def test_actual_side_data_and_empty(self):
        with tempfile.TemporaryDirectory() as td:
            src = Path(td) / "synthetic.mp4"
            dst = Path(td) / "result.mp4"
            subprocess.run(
                [
                    "ffmpeg",
                    "-v",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    "testsrc2=size=128x72:rate=30:duration=1",
                    "-an",
                    "-c:v",
                    "libx264",
                    "-pix_fmt",
                    "yuv420p",
                    str(src),
                ],
                check=True,
            )
            r.redit.ff(
                "-ss",
                6.833631472535893e-08,
                "-i",
                src,
                "-an",
                "-frames:v",
                10,
                "-c:v",
                "libx264",
                dst,
            )
            self.assertEqual(r.video_frame_count(dst), 10)
            subprocess.run(
                [
                    "ffmpeg",
                    "-v",
                    "error",
                    "-y",
                    "-ss",
                    "9999",
                    "-i",
                    str(src),
                    "-an",
                    "-frames:v",
                    "10",
                    "-c:v",
                    "libx264",
                    str(dst),
                ],
                check=True,
            )
            self.assertEqual(r.video_frame_count(dst), 0)
            manifest = Path(td) / "fake.mp4"
            manifest.write_text("ffconcat version 1.0\nfile '" + str(src) + "'\n")
            with self.assertRaises(subprocess.CalledProcessError):
                r.video_frame_count(manifest)
        with patch.object(
            r.subprocess,
            "check_output",
            side_effect=[
                json.dumps({"streams": [{"nb_frames": "N/A"}]}),
                json.dumps({"streams": [{"nb_read_frames": "12"}]}),
            ],
        ):
            self.assertEqual(r.video_frame_count("fixture.mp4"), 12)

    def test_poll_recovery(self):
        m.init()
        m.set_config("telegram_health", "online")
        m.set_config("telegram_owner", "123")
        key = "test_offset"
        m.set_config(key, 100)
        pending = [{"update_id": 100}, {"update_id": 101}]
        attempt = []

        def dispatch(u, *args):
            attempt.append(u["update_id"])
            if u["update_id"] == 101:
                raise RuntimeError("transient")

        with patch.object(tc, "current_token", return_value="mock"):
            with self.assertRaises(RuntimeError):
                b.process_updates(pending, "mock", key, dispatch)
            self.assertEqual(m.config(key), "101")
            self.assertEqual(m.config("telegram_processing"), "")
            self.assertEqual(m.config("telegram_health"), "online")
            self.assertEqual(m.config("telegram_owner"), "123")
            b.process_updates(
                [pending[1]],
                "mock",
                key,
                lambda u, *args: attempt.append(u["update_id"]),
            )
            self.assertEqual(m.config(key), "102")
            self.assertEqual(attempt, [100, 101, 101])
        now = dt.datetime.now(m.ZONE)
        self.assertEqual(
            tc.effective_health(
                "online", (now - dt.timedelta(seconds=120)).isoformat(), now=now
            ),
            "reconnecting",
        )
        self.assertEqual(
            tc.effective_health("online", now.isoformat(), now=now), "online"
        )
        self.assertEqual(
            tc.effective_health("online", "", now.isoformat(), now=now), "processing"
        )


if __name__ == "__main__":
    unittest.main()
