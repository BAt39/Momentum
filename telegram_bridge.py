"""Private Telegram long polling. No webhook or public HTTP port required."""

import json, os, shlex, subprocess, time, urllib.request, urllib.parse, threading, hashlib, sys, contextlib
from pathlib import Path
import momentum as m
from telegram_l10n import tr, error_text, priority_label, report_words, language
import telegram_config as tc
import telegram_ui as tui
import telegram_branding as brand

LOCAL = threading.local()


def token():
    return getattr(LOCAL, "token", None) or tc.current_token()


LABEL = {
    "task": "Задача",
    "idea": "Идея",
    "note": "Заметка",
    "inbox": "Входящие",
    "calendar": "Календарь",
    "reminder": "Напоминание",
}


def api(method, **data):
    selected = token()

    def transport(method, payload, files=None):
        if files:
            return tc.request(selected, method, payload, timeout=45, files=files)
        return tc.request(selected, method, payload, timeout=45)

    return brand.dispatch(selected, method, data, transport)


def reply(chat, text):
    api("sendMessage", chat_id=chat, text=text[:4000])


def download(file_id, name, typ):
    info = api("getFile", file_id=file_id)
    if info.get("file_size", 0) > 20 * 1024 * 1024:
        raise ValueError(tr("Вложение больше 20 МБ"))
    url = (
        "https://api.telegram.org/file/bot"
        + token()
        + "/"
        + urllib.parse.quote(info["file_path"], safe="/")
    )
    with urllib.request.urlopen(url, timeout=40) as r:
        content = r.read(20 * 1024 * 1024 + 1)
    if len(content) > 20 * 1024 * 1024:
        raise ValueError(tr("Вложение больше 20 МБ"))
    return m.attach_bytes(content, name, typ)


def send_recap_video(chat, day=None):
    import uuid, random
    from daily_report import build_report

    r = build_report(m.state(), day)
    if not r["reward_unlocked"]:
        return
    clips = [x for x in r["clips"] if x["path"].endswith(".mp4")]
    if not clips:
        return reply(chat, tr("В библиотеке пока нет MP4 для итогов."))
    previous = m.config("telegram_last_recap_clip", "")
    choice = next(
        (x for x in clips if x["id"] == m.config("recap_active:" + r["date"], "")), None
    ) or random.choice([x for x in clips if x["id"] != previous] or clips)
    if not __import__("re").fullmatch(r"[a-f0-9]{32}\.mp4", choice["path"]):
        return
    try:
        f = m.safe_data_file("media", choice["path"])
    except (OSError, ValueError):
        return reply(chat, tr("Видео недоступно или слишком большое для Telegram."))
    if not f.is_file() or f.stat().st_size > 49 * 1024 * 1024:
        return reply(chat, tr("Видео недоступно или слишком большое для Telegram."))
    boundary = "momentum-" + uuid.uuid4().hex
    parts = []
    for key, value in {
        "chat_id": str(chat),
        "supports_streaming": "true",
        "caption": tr("Momentum · Итоги"),
    }.items():
        parts.append(
            (
                "--"
                + boundary
                + '\r\nContent-Disposition: form-data; name="'
                + key
                + '"\r\n\r\n'
                + value
                + "\r\n"
            ).encode()
        )
    parts.append(
        (
            "--"
            + boundary
            + '\r\nContent-Disposition: form-data; name="video"; filename="momentum.mp4"\r\nContent-Type: video/mp4\r\n\r\n'
        ).encode()
        + f.read_bytes()
        + b"\r\n"
    )
    parts.append(("--" + boundary + "--\r\n").encode())
    req = urllib.request.Request(
        "https://api.telegram.org/bot" + token() + "/sendVideo",
        data=b"".join(parts),
        headers={"Content-Type": "multipart/form-data; boundary=" + boundary},
    )
    try:
        with urllib.request.urlopen(req, timeout=90) as r:
            result = json.load(r)
        if result.get("ok"):
            m.set_config("telegram_last_recap_clip", choice["id"])
            return result.get("result")
    except Exception:
        return reply(
            chat, tr("Не удалось передать видео. Открой библиотеку в Momentum.")
        )


def transcribe(att):
    command = os.environ.get("MOMENTUM_TRANSCRIBE_CMD")
    if command:
        args = shlex.split(command)
    elif tc.built_in_voice():
        args = [str(tc.voice_python()), str(m.ROOT / "transcribe.py")]
    else:
        return ""
    args.append(str(m.safe_data_file("files", att["attachment"])))
    env = dict(
        {
            k: os.environ[k]
            for k in ("PATH", "HOME", "TMPDIR", "LANG", "LC_ALL")
            if k in os.environ
        },
        HF_HUB_OFFLINE="1",
        HF_HUB_DISABLE_TELEMETRY="1",
        OMP_NUM_THREADS="2",
        MOMENTUM_WHISPER_MODEL=os.environ.get(
            "MOMENTUM_WHISPER_MODEL",
            str(tc.model_path() or m.ROOT / "models" / "whisper-base"),
        ),
        MOMENTUM_VOICE_LANGUAGE=m.config("voice_language", "ru"),
        MOMENTUM_VOICE_PROMPT="Momentum. "
        + ", ".join(p["name"] for p in m.projects())[:300],
    )
    if Path(args[0]) == m.ROOT / "python" / "bin" / "python3.12":
        env["PYTHONHOME"] = str(m.ROOT / "python")
    result = subprocess.run(
        args, capture_output=True, text=True, timeout=240, check=True, env=env
    )
    return result.stdout.strip()[:12000]


def is_owner(msg):
    owner = os.environ.get("TELEGRAM_OWNER_ID") or m.config("telegram_owner")
    return (
        bool(owner)
        and str(msg.get("from", {}).get("id")) == str(owner)
        and msg.get("chat", {}).get("type") == "private"
    )


def process(msg, send=reply, fetch=download, stt=transcribe):
    if msg.get("chat", {}).get("type") != "private":
        return
    chat = msg["chat"]["id"]
    raw = msg.get("text") or msg.get("caption") or ""
    cmd = raw.split(maxsplit=1)
    command = cmd[0].lower() if cmd else ""
    if not is_owner(msg):
        if (
            not (os.environ.get("TELEGRAM_OWNER_ID") or m.config("telegram_owner"))
            and command == "/start"
            and len(cmd) == 2
            and tc.pair_code()
            and __import__("hmac").compare_digest(cmd[1], tc.pair_code())
        ):
            m.set_config("telegram_owner", msg["from"]["id"])
            m.set_config("telegram_pair", "")
            send(chat, tr("Momentum подключён. /today • /projects • /inbox • /help"))
        return
    if command in {"/start", "/help"}:
        return send(
            chat,
            tr(
                "Напиши или надиктуй задачу, идею или заметку. Фото можно отправить с подписью.\n/today — задачи дня\n/projects — проекты\n/inbox — неразобранное\n/done ID — выполнено\n/project Название — создать проект\nПример: «Сегодня сделать уроки; идея для Studio: новая функция»"
            ),
        )
    s = m.state()
    if command == "/project":
        if len(cmd) < 2:
            return send(chat, tr("/project Название"))
        return send(chat, tr("Проект: ") + m.new_project(cmd[1])["name"])
    if command == "/projects":
        return send(
            chat,
            tr("Проекты\n")
            + ("\n".join(p["name"] for p in s["projects"]) or tr("Пока нет проектов")),
        )
    if command in {"/today", "/inbox", "/tasks", "/notes", "/ideas"}:
        entries = s["entries"]
        if command == "/today":
            entries = [
                e
                for e in entries
                if e["kind"] == "task"
                and e["due"]
                and e["due"] <= s["today"]
                and not e["completed"]
            ]
        elif command == "/inbox":
            entries = [e for e in entries if e["kind"] == "inbox"]
        elif command == "/tasks":
            entries = [e for e in entries if e["kind"] == "task" and not e["completed"]]
        else:
            entries = [
                e
                for e in entries
                if e["kind"]
                == {" /notes": "note", "/notes": "note", "/ideas": "idea"}[command]
            ]
        return send(
            chat,
            (
                "\n".join(
                    f"{e['id']}  {e['title']}"
                    for e in sorted(entries, key=m.task_order_key)[:25]
                )
                or tr("Пока пусто.")
            )
            + tr("\n\n/done ID — завершить задачу"),
        )
    if command == "/done":
        if len(cmd) < 2:
            return send(chat, "/done ID")
        matches = [e for e in s["entries"] if e["id"] == cmd[1] and e["kind"] == "task"]
        if not matches:
            return send(chat, tr("Задача не найдена"))
        m.patch_entry(cmd[1], {"done": True})
        return send(chat, tr("Выполнено: ") + matches[0]["title"])
    if command == "/recap":
        a = s["stats"]
        return send(
            chat,
            f"{tr('Итоги дня\nЗадачи: ')}{a['done']}{tr('\nФокус: ')}{a['seconds'] // 60}{tr(' мин\nПлан: ')}{a['planned_done']}/{a['planned']}",
        )
    if command.startswith("/"):
        return send(chat, tr("Неизвестная команда. /help"))
    key = f"tg:{chat}:{msg['message_id']}"
    existing = [
        e for e in s["entries"] if (e.get("source_key") or "").startswith(key + ":")
    ]
    if existing or any(
        (e.get("source_key") or "").startswith(key + ":")
        for e in s.get("calendar_events", [])
    ):
        return send(chat, tr("Уже сохранено."))
    att = None
    if msg.get("photo"):
        photo = msg["photo"][-1]
        att = fetch(photo["file_id"], "telegram-photo.jpg", "image/jpeg")
    elif msg.get("voice"):
        att = fetch(msg["voice"]["file_id"], "telegram-voice.ogg", "audio/ogg")
        try:
            raw = stt(att) or raw
        except Exception:
            pass
    elif msg.get("audio"):
        f = msg["audio"]
        att = fetch(f["file_id"], tui.audio_name(f), f.get("mime_type") or "audio/mpeg")
    elif msg.get("document"):
        f = msg["document"]
        att = fetch(
            f["file_id"],
            f.get("file_name", "attachment.bin"),
            f.get("mime_type", "application/octet-stream"),
        )
    if not raw and att:
        raw = (
            tr("Голосовое сообщение — на разбор")
            if msg.get("voice")
            else tr("Фото / вложение")
        )
    if not raw:
        return
    entries = m.route(
        raw,
        "telegram",
        key,
        att,
        default_kind="note" if tui.telegram_audio(msg) else "inbox",
    )
    names = {p["id"]: p["name"] for p in m.projects()}
    send(
        chat,
        tr("Сохранено:\n")
        + "\n".join(
            f"{tr(LABEL[e['kind']])} · {names.get(e['project'], tr('Личное'))} — {e['title']}"
            + (" (" + e["due"] + ")" if e["due"] else "")
            + (f" · {e.get('priority', 3)}/5" if e["kind"] == "task" else "")
            for e in entries
        ),
    )


def process_updates(pending, selected, key, dispatch=None):
    """Acknowledge only updates that completed; keep transient failures queued.
    The polling connection remains healthy even if a single handler fails."""
    dispatch = dispatch or tui.dispatch
    for u in pending:
        if tc.current_token() != selected:
            return
        m.set_config("telegram_processing", m.now())
        try:
            try:
                dispatch(u, api, is_owner, process, download, send_recap_video)
            except ValueError:
                if u.get("message") and is_owner(u["message"]):
                    reply(
                        u["message"]["chat"]["id"],
                        tr(
                            "Не удалось обработать запись. Проверь вложение или повтори сообщение."
                        ),
                    )
            m.set_config(key, u["update_id"] + 1)
        finally:
            m.set_config("telegram_processing", "")


def run():
    # Long poll only the selected account. Network errors and handler errors are
    # separate, with persistent offsets and automatic reconnection after sleep.
    failures = 0
    selected = None
    with contextlib.suppress(Exception):
        m.set_config("telegram_processing", "")
    while True:
        t = None
        try:
            t = tc.current_token()
            if not t:
                failures = 0
                selected = None
                time.sleep(2)
                continue
            if t != selected:
                failures = 0
                selected = t
            LOCAL.token = t
            key = "tg_offset_" + hashlib.sha256(t.encode()).hexdigest()[:16]
            value = m.config(key, "0")
            if not str(value).isdigit():
                raise ValueError("Invalid stored Telegram update offset")
            offset = int(value)

            # Profile updates are idempotent and individually retried. They never
            # change pairing, source offsets, or the long-poll health state.
            def configure_transport(method, payload, files=None):
                if files:
                    return tc.request(t, method, payload, timeout=12, files=files)
                return tc.request(t, method, payload, timeout=12)

            profile_step = None
            if tc.current_token() == t:
                with contextlib.suppress(Exception):
                    profile_step = brand.configure(t, configure_transport)
            try:
                # During onboarding interleave real updates with the next setup
                # step quickly; otherwise keep the normal 20-second long poll.
                pending = api(
                    "getUpdates",
                    offset=offset,
                    timeout=2 if profile_step else 20,
                    allowed_updates=["message", "callback_query"],
                )
            except Exception as error:
                failures += 1
                if tc.current_token() == t:
                    m.set_config(
                        "telegram_health",
                        "offline" if failures >= 3 else "reconnecting",
                    )
                print(
                    "Telegram poll failed:",
                    type(error).__name__,
                    file=sys.stderr,
                    flush=True,
                )
                time.sleep(min(20, 2 ** min(failures, 4)))
                continue
            if tc.current_token() != t:
                continue
            failures = 0
            m.set_config("telegram_health", "online")
            m.set_config("telegram_last_poll", m.now())
            try:
                process_updates(pending, t, key)
            except Exception as error:
                # Preserve the last successful offset. A DB/Telegram failure is retried,
                # not silently discarded and not reported as a disconnected bot.
                print(
                    "Telegram update failed; will retry:",
                    type(error).__name__,
                    file=sys.stderr,
                    flush=True,
                )
                time.sleep(3)
        except Exception as error:
            # Even errors reading persisted state must not terminate the polling thread.
            print(
                "Telegram worker recovery:",
                type(error).__name__,
                file=sys.stderr,
                flush=True,
            )
            time.sleep(5)
        finally:
            LOCAL.token = None
