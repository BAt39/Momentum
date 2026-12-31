"""Earned recap gate: actual task completion is required, not notes or focus sessions."""

import os, sys, tempfile, datetime as dt, threading, urllib.request, urllib.error, json
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
with tempfile.TemporaryDirectory(prefix="momentum-earned-qa-") as tmp:
    os.environ["MOMENTUM_DATA"] = tmp
    import momentum as m, daily_report as dr, telegram_ui as tui

    m.init()
    today = m.today()
    yesterday = (dt.date.fromisoformat(today) - dt.timedelta(days=1)).isoformat()

    def report(day=None):
        return dr.build_report(m.state(), day)

    def keyboard_payload(day=None):
        return str(tui.recap(m.state(), day)[1])

    assert (
        report()["done"] == 0
        and not report()["reward_unlocked"]
        and not report()["clips"]
    )
    assert "recapvideo" not in keyboard_payload()
    m.add_entry({"kind": "idea", "title": "Not a task"})
    m.add_session({"seconds": 1800})
    assert not report()["reward_unlocked"]
    a = m.add_entry({"kind": "task", "title": "Real task, no due date"})
    assert not report()["reward_unlocked"]
    try:
        dr.require_reward(m.state(), today)
        raise AssertionError("reward available before completion")
    except ValueError:
        pass
    m.patch_entry(a["id"], {"done": True})
    assert (
        report()["done"] == 1
        and report()["reward_unlocked"]
        and report()["reward_remaining"] == 0
    )
    assert not report(yesterday)["reward_unlocked"]
    dr.require_reward(m.state(), today)
    # Add a neutral placeholder media record without rendering or playing audio/video.
    m.add_media(b"qa", "test-reward.mp4", "recap")
    assert report()["clips"] and "recapvideo:" + today in keyboard_payload()
    # Reopening the only completed task locks the reward again.
    m.patch_entry(a["id"], {"done": False})
    assert (
        not report()["reward_unlocked"]
        and not report()["clips"]
        and "recapvideo" not in keyboard_payload()
    )
    # A stale callback cannot dispatch a video for an unearned date.
    api_calls = []
    sent = []

    def api(method, **kw):
        api_calls.append(method)
        return {"message_id": 1}

    q = {
        "id": "qa",
        "from": {"id": 1},
        "message": {"chat": {"id": 1, "type": "private"}, "message_id": 1},
        "data": "recapvideo:" + today,
    }
    tui.callback(q, api, lambda _: True, lambda *args: sent.append(args))
    assert not sent
    m.patch_entry(a["id"], {"done": True})
    tui.callback(q, api, lambda _: True, lambda *args: sent.append(args))
    assert sent == [(1, today)]
    # HTTP entry points are enforced even if an old UI sends an action.
    from http.server import ThreadingHTTPServer

    with ThreadingHTTPServer(("127.0.0.1", 0), m.Handler) as server:
        thread = threading.Thread(target=server.serve_forever, daemon=True)
        thread.start()

        def call(path, payload=None):
            req = urllib.request.Request(
                "http://127.0.0.1:" + str(server.server_port) + "/api/" + path,
                data=None if payload is None else json.dumps(payload).encode(),
                headers={
                    "Content-Type": "application/json",
                    "X-Momentum-Key": m.config("csrf"),
                    "X-Momentum-Auth": m.api_key(),
                },
            )
            try:
                with urllib.request.urlopen(req, timeout=3) as r:
                    return r.status, json.loads(r.read())
            except urllib.error.HTTPError as error:
                return error.code, json.loads(error.read())

        try:
            m.patch_entry(a["id"], {"done": False})
            assert call("recap?date=" + today)[1]["active_clip_id"] is None
            for route in ["recap/reroll", "recap/background", "recap/export"]:
                code, result = call(route, {"date": today, "clip_id": "unused"})
                assert code == 400 and "Заверши" in result["error"], (
                    route,
                    code,
                    result,
                )
            m.patch_entry(a["id"], {"done": True})
            assert call("recap?date=" + today)[1]["reward_unlocked"]
            import recap_reroll

            with patch.object(
                recap_reroll, "start", return_value={"status": "running"}
            ) as start:
                assert call("recap/reroll", {"date": today})[0] == 200
                start.assert_called_once()
        finally:
            server.shutdown()
            thread.join()
    print(
        "PASS: report zero/earned/reopened/archive; notes and focus cannot unlock; Telegram stale callback blocked; HTTP report/reroll/background/export enforced"
    )
