import os, tempfile, sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory() as folder:
    os.environ["MOMENTUM_DATA"] = folder
    import momentum as m, music_library as music, recap_reroll as reroll

    m.init()
    a = music.add_local(b"fixture-a", "Original.wav", "tg-music:1")
    b = music.add_local(b"fixture-b", "Second.wav")
    link = music.add_link(
        "https://open.spotify.com/track/0123456789abcdefgh", "Bookmark"
    )
    assert len(music.rows()) == 3
    assert music.remove(a["id"])["ok"]
    assert {x["id"] for x in music.rows()} == {b["id"], link["id"]}
    assert [x["id"] for x in reroll._tracks()] == [b["id"]]
    assert (Path(folder) / "music" / a["path"]).read_bytes() == b"fixture-a"
    assert music.remove(a["id"])["ok"]
    assert (
        music.add_local(b"fixture-a", "Original.wav", "tg-music:1")["id"] == a["id"]
        and len(music.rows()) == 2
    )
    try:
        music.generate({"track_id": a["id"]})
        assert False
    except ValueError:
        pass
    try:
        reroll._requested_tracks(a["id"])
        assert False
    except ValueError:
        pass
    music.remove(link["id"])
    assert len(music.rows()) == 1
    assert music.add_link(link["link"])["id"] == link["id"] and len(music.rows()) == 2
    try:
        music.remove("../wrong")
        assert False
    except ValueError:
        pass
    print(
        "PASS local track & bookmark removal, archived source retained safely, random and explicit rendering exclude removed tracks, duplicate import/Spotify restore"
    )
