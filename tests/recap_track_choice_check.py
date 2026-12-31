"""Isolated recap-track choice checks. No recordings are generated or downloaded."""

import os, sys, tempfile
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

with tempfile.TemporaryDirectory(prefix="momentum-recap-track-qa-") as tmp:
    os.environ["MOMENTUM_DATA"] = tmp
    import momentum as m, recap_reroll as r, music_library as music

    m.init()
    # Opaque placeholders; mocked analysis verifies dispatch without rendering music.
    a = music.add_local(b"fixture-a", "First recording.wav")
    b = music.add_local(b"fixture-b", "Chosen recording.wav")
    missing = music.add_local(b"fixture-missing", "Unavailable recording.wav")
    (m.DATA / "music" / missing["path"]).unlink()
    bookmark = music.add_link(
        "https://open.spotify.com/track/0123456789abcdefgh", "Bookmark"
    )
    for n in range(8):
        (m.DATA / "footage" / f"fixture-{n}.mp4").touch()
    prior = "previous-verified-clip"
    m.set_config("recap_active:" + m.today(), prior)
    m.set_config("recap_last_track", b["id"])
    assert [t["id"] for t in r._ordered_tracks()] == [a["id"], b["id"]], (
        "Random mode should avoid previous track"
    )
    assert [t["id"] for t in r._ordered_tracks(b["id"])] == [b["id"]], (
        "An explicit track can be chosen again"
    )

    def reject(track_id):
        try:
            r.start(m.today(), track_id)
        except ValueError:
            pass
        else:
            raise AssertionError(f"Unexpectedly accepted {track_id!r}")

    with patch.object(r.threading, "Thread") as thread:
        for bad in [bookmark["id"], missing["id"], "nonexistent", "", {}, 42]:
            reject(bad)
        thread.assert_not_called()
        assert r.active_clip(m.today()) == prior
        j = r.start(m.today(), b["id"])
        assert j["track"] == b["name"] and j["requested_track_id"] == b["id"]
        assert thread.call_args.kwargs["args"] == (j["id"], m.today(), b["id"])
        assert r.start(m.today(), b["id"])["id"] == j["id"]
        reject(a["id"])
        reject(None)
        assert thread.call_count == 1 and r.active_clip(m.today()) == prior
        attempted = []

        def broken_analysis(track, path):
            attempted.append(track["id"])
            raise ValueError("fixture analysis intentionally fails")

        with patch.object(r, "analyze_track", side_effect=broken_analysis):
            r.worker(j["id"], m.today(), b["id"])
        assert attempted == [b["id"]], (
            "Explicit selection must never silently use a different recording"
        )
        assert r.status(j["id"])["status"] == "failed"
        assert "выбранного трека" in r.status(j["id"])["error"].lower()
        assert r.active_clip(m.today()) == prior
        j2 = r.start(m.today())
        assert j2["requested_track_id"] is None
        attempted.clear()
        with patch.object(r, "analyze_track", side_effect=broken_analysis):
            r.worker(j2["id"], m.today())
        assert attempted == [a["id"], b["id"]], (
            "Random mode retains fallback among local tracks"
        )
        assert r.status(j2["id"])["status"] == "failed"
        assert r.active_clip(m.today()) == prior, (
            "A failed render must keep the previous active background"
        )
    print(
        "PASS: optional track validation, random compatibility, requested track dispatch, duplicate-job safety, no wrong-track fallback, previous background retained"
    )
