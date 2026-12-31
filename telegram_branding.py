"""Momentum's local Telegram brand assets and idempotent Bot API profile setup.

Only locally bundled assets are uploaded. An uncertain send is never retried as a
new text/photo, preserving the existing single-bottom navigation policy.
"""

from html import unescape
from pathlib import Path
import hashlib, json, re, time, threading
import momentum as m
import telegram_config as tc

VERSION = "1"
ASSET_DIR = Path(__file__).resolve().parent / "telegram_brand"
DESCRIPTION = "Your personal workspace. Capture tasks, ideas, notes, photos and voice messages; follow priorities, projects and versions; plan your day, calendar and reminders; organize music and track progress with daily recaps."
DESCRIPTION_RU = DESCRIPTION
SHORT_DESCRIPTION = (
    "Tasks, notes, projects, calendar and daily progress. One day or day one."
)
SHORT_DESCRIPTION_RU = SHORT_DESCRIPTION
EN_COMMANDS = {
    "start": "Home",
    "today": "Today's plan",
    "tasks": "All tasks",
    "projects": "My projects",
    "inbox": "Review inbox",
    "ideas": "Ideas",
    "notes": "Notes",
    "recap": "Daily recap",
    "trash": "Trash",
    "version": "Create project version",
    "calendar": "Calendar and reminders",
    "folder": "Create notes folder",
    "music": "Music library",
    "help": "How it works",
}
NAME = "Momentum"
_LOCK = threading.RLock()


def scope(token):
    # The numeric bot id is stable over token rotation. Never persist the token.
    return hashlib.sha256(token.partition(":")[0].encode()).hexdigest()[:20]


def _key(token, kind):
    return "telegram_brand_" + VERSION + ":" + scope(token) + ":" + kind


def _read(key):
    try:
        obj = json.loads(m.config(key, "{}") or "{}")
        return obj if isinstance(obj, dict) else {}
    except (ValueError, TypeError):
        return {}


def _save(key, value):
    m.set_config(key, json.dumps(value, ensure_ascii=False, separators=(",", ":")))


def _asset(name):
    p = ASSET_DIR / (name + ".jpg")
    try:
        b = p.read_bytes()
        if (
            4 <= len(b) <= 9 * 1024 * 1024
            and b.startswith(b"\xff\xd8")
            and b.endswith(b"\xff\xd9")
        ):
            return name, b, hashlib.sha256(b).hexdigest()[:24]
    except OSError:
        pass
    return None


def configure(token, transport, now=None):
    """One profile step per poll, with per-step backoff and stable version.

    Avatar support can vary with Bot API versions. Mark a confirmed unsupported
    method as skipped, never degrade pairing or stop polling. Failed or missing
    assets are retried; successful steps are not repeated on process restart.
    """
    from telegram_ui import localized_commands
    from telegram_l10n import language

    now = time.time() if now is None else now
    avatar = _asset("avatar")
    lang = language()
    commands = localized_commands(lang)
    steps = [
        ("name", "setMyName", {"name": NAME}, None, "name"),
        (
            "description-en",
            "setMyDescription",
            {"description": DESCRIPTION},
            None,
            "desc-en",
        ),
        (
            "description-ru",
            "setMyDescription",
            {"description": DESCRIPTION_RU, "language_code": "ru"},
            None,
            "desc-ru",
        ),
        (
            "short-en",
            "setMyShortDescription",
            {"short_description": SHORT_DESCRIPTION},
            None,
            "short-en",
        ),
        (
            "short-ru",
            "setMyShortDescription",
            {"short_description": SHORT_DESCRIPTION_RU, "language_code": "ru"},
            None,
            "short-ru",
        ),
        # Set both locale overrides and the default; command hints follow
        # Momentum, not the Telegram client's own language. Profile copy stays English.
        (
            "commands-en",
            "setMyCommands",
            {"commands": commands},
            None,
            "commands-default-" + lang,
        ),
        (
            "commands-ru",
            "setMyCommands",
            {"commands": commands, "language_code": "ru"},
            None,
            "commands-ru-" + lang,
        ),
        (
            "commands-locale-en",
            "setMyCommands",
            {"commands": commands, "language_code": "en"},
            None,
            "commands-locale-en-" + lang,
        ),
    ]
    if avatar:
        steps.insert(
            1,
            (
                "avatar",
                "setMyProfilePhoto",
                {"photo": {"type": "static", "photo": "attach://avatar"}},
                {"avatar": ("avatar.jpg", avatar[1], "image/jpeg")},
                avatar[2],
            ),
        )
    key = _key(token, "setup")
    with _LOCK:
        state = _read(key)
        for step, method, payload, files, asset_version in steps:
            # Include content in signature, not just version; updating design or
            # commands later triggers only the changed step.
            sig = hashlib.sha256(
                json.dumps(payload, sort_keys=True, ensure_ascii=False).encode()
                + asset_version.encode()
            ).hexdigest()[:20]
            row = state.get(step, {})
            if row.get("sig") != sig:
                row = {"sig": sig, "attempts": 0, "retry": 0}
            if row.get("done") or row.get("skipped") or row.get("retry", 0) > now:
                continue
            try:
                answer = transport(method, payload, files)
                if answer is not True:
                    raise RuntimeError("Profile update not confirmed")
                row["done"] = True
            except tc.TelegramAPIError as ex:
                if step == "avatar" and ex.unsupported:
                    row["skipped"] = True
                else:
                    row["attempts"] = row.get("attempts", 0) + 1
                    row["retry"] = now + max(
                        min(3600, 15 * 2 ** min(8, row["attempts"] - 1)),
                        ex.retry_after or 0,
                    )
            except Exception:
                row["attempts"] = row.get("attempts", 0) + 1
                row["retry"] = now + min(3600, 15 * 2 ** min(8, row["attempts"] - 1))
            state[step] = row
            _save(key, state)
            return step
    return None


def visible_text(text, parse_mode=None):
    # Telegram counts the text after entity parsing. UTF-16 is conservative for
    # emoji; no raw HTML or actual caption gets shortened.
    if str(parse_mode or "").lower() == "html":
        return unescape(re.sub(r"<[^>]*>", "", str(text)))
    return str(text)


def fits(data):
    return (
        len(
            visible_text(data.get("text", ""), data.get("parse_mode")).encode(
                "utf-16-le"
            )
        )
        // 2
        <= 1024
    )


def category(data):
    first = (
        visible_text(data.get("text", ""), data.get("parse_mode"))
        .strip()
        .partition("\n")[0]
        .casefold()
    )
    markup = data.get("reply_markup") or {}
    callbacks = [
        str(b.get("callback_data", ""))
        for row in markup.get("inline_keyboard", [])
        for b in row
    ]
    if first.startswith(
        (
            "✓",
            "сохранено",
            "уже сохранено",
            "выполнено",
            "momentum подключён",
            "saved",
            "already saved",
            "completed:",
            "momentum connected",
        )
    ):
        return "receipt"
    if (
        "m o m e n t u m" in first
        or first == "momentum"
        or ("добро пожаловать в momentum" in first or "welcome to momentum" in first)
        or {"capture", "list:today:0", "projects:0", "recap", "music:0"}.issubset(
            callbacks
        )
    ):
        return "home"
    if "итоги" in first or "recap" in first:
        return "recap"
    if any(
        w in first
        for w in (
            "музык",
            "музыка",
            "трек",
            "эдит",
            "библиотек",
            "music",
            "track",
            "library",
            "edit",
        )
    ):
        return "music"
    if any(w in first for w in ("календар", "напоминан", "calendar", "reminder")):
        return "calendar"
    if any(
        w in first for w in ("заметк", "папк", "покупок", "note", "folder", "shopping")
    ):
        return "notes"
    if any(w in first for w in ("проект", "верси", "project", "version")):
        return "projects"
    if any(
        w in first
        for w in (
            "сегодня",
            "задач",
            "план",
            "входящ",
            "today",
            "task",
            "plan",
            "inbox",
        )
    ):
        return "plan"
    if any(
        w in first
        for w in (
            "как пользоваться",
            "помощь",
            "команд",
            "автосортир",
            "how it works",
            "help",
            "sorting rules",
        )
    ):
        return "help"
    if any(
        w in first
        for w in (
            "новая запись",
            "запиши",
            "сохранить эту запись",
            "захват",
            "new capture",
            "how should this record",
        )
    ):
        return "help" if "правил" in first else "capture"
    # Detail titles are arbitrary; infer their navigation family from callbacks.
    if any(x.startswith(("music:", "music-add")) for x in callbacks):
        return "music"
    if any(
        x.startswith(
            ("noteappend:", "notecheck:", "notepin:", "notemove:", "notefolder:")
        )
        for x in callbacks
    ):
        return "notes"
    if any(x.startswith(("done:", "due:", "priority:")) for x in callbacks):
        return "plan"
    if any(x.startswith("calentry:") for x in callbacks) or "calendar" in callbacks:
        return "calendar"
    if any(x.startswith("versions:") for x in callbacks):
        return "projects"
    return "capture" if callbacks else "receipt"


def _cache_key(token, asset):
    return _key(token, "file:" + asset[0] + ":" + asset[2])


def _message_key(data):
    return str(data.get("chat_id")) + ":" + str(data.get("message_id"))


def _mark(token, data, asset):
    try:
        key = _key(token, "messages")
        with _LOCK:
            rows = _read(key)
            ident = _message_key(data)
            rows.pop(ident, None)
            if asset:
                rows[ident] = (
                    asset if isinstance(asset, str) else asset[0] + ":" + asset[2]
                )
            _save(key, dict(list(rows.items())[-2048:]))
    except Exception:
        pass  # Never turn a delivered message into an uncertain retry.


def _remember_file(token, asset, result):
    try:
        photos = result.get("photo", []) if isinstance(result, dict) else []
        if photos and photos[-1].get("file_id"):
            m.set_config(_cache_key(token, asset), photos[-1]["file_id"])
    except Exception:
        pass


def _known(token, data):
    try:
        return _read(_key(token, "messages")).get(_message_key(data))
    except Exception:
        return None


def _definite_photo_failure(ex):
    return isinstance(ex, tc.TelegramAPIError) and ex.code in {400, 404, 413, 415, 422}


def _photo_request(token, asset, transport, build):
    """Try cached file ID; invalidate definitively rejected IDs and upload once."""
    key = _cache_key(token, asset)
    cached = m.config(key, "")
    if cached:
        try:
            method, payload = build(cached)
            return transport(method, payload, None)
        except tc.TelegramAPIError as ex:
            if not (_definite_photo_failure(ex) and ex.invalid_file):
                raise
            m.set_config(key, "")
    method, payload = build("attach://brand")
    # Direct sendPhoto consumes the photo upload field; nested InputMedia and
    # InputProfilePhoto use attach:// references to a distinctly named part.
    part = "photo" if method == "sendPhoto" else "brand"
    if part == "photo":
        payload.pop("photo", None)
    result = transport(
        method, payload, {part: (asset[0] + ".jpg", asset[1], "image/jpeg")}
    )
    _remember_file(token, asset, result)
    return result


def dispatch(token, method, data, transport):
    """Wrap only text/caption transport. Existing owner checks, receipts, and menu
    replacement remain in telegram_ui; no branding calls bypass them."""
    if method == "deleteMessage":
        result = transport(method, data, None)
        if result is True:
            _mark(token, data, None)
        return result
    if method not in {"sendMessage", "editMessageText"}:
        return transport(method, data, None)
    text = data.get("text")
    if not isinstance(text, str) or not text:
        return transport(method, data, None)
    known = _known(token, data) if method == "editMessageText" else None
    eligible = fits(data)
    asset = (
        (
            _asset(category(data))
            or _asset("home" if method == "editMessageText" else "receipt")
        )
        if eligible
        else None
    )
    if method == "editMessageText":
        if known == "plain:long" and asset:
            raise ValueError("MENU_RECREATE")
        if not known:
            # Old plain menu from a previous app version: migrate it once, using
            # the normal send-first/retire-old menu path. Permanent receipts
            # (including pre-brand albums) continue editing as ordinary text.
            from telegram_ui import menu_key

            if asset and str(m.config(menu_key(data.get("chat_id")), "")) == str(
                data.get("message_id")
            ):
                raise ValueError("MENU_RECREATE")
            return transport(method, data, None)
        if known.startswith("plain:"):
            return transport(method, data, None)
        if not eligible:
            raise ValueError("MENU_RECREATE")
    args = {
        k: v
        for k, v in data.items()
        if k
        not in {"text", "entities", "disable_web_page_preview", "link_preview_options"}
    }
    args["caption"] = text
    if "entities" in data:
        args["caption_entities"] = data["entities"]
    if method == "sendMessage":

        def plain(reason):
            result = transport(method, data, None)
            if isinstance(result, dict) and isinstance(result.get("message_id"), int):
                _mark(
                    token,
                    dict(data, message_id=result["message_id"]),
                    "plain:" + reason,
                )
            return result

        if not asset:
            return plain("long" if not eligible else "missing")

        def build(photo):
            return "sendPhoto", dict(args, photo=photo)

        try:
            result = _photo_request(token, asset, transport, build)
        except tc.TelegramAPIError as ex:
            if _definite_photo_failure(ex):
                return plain("rejected")
            raise
        if isinstance(result, dict) and isinstance(result.get("message_id"), int):
            _mark(token, dict(data, message_id=result["message_id"]), asset)
        return result
    if asset and known != asset[0] + ":" + asset[2]:

        def build(photo):
            media = {"type": "photo", "media": photo, "caption": text}
            for k in ("parse_mode", "caption_entities"):
                if k in args:
                    media[k] = args[k]
            return "editMessageMedia", {
                k: v
                for k, v in args.items()
                if k not in {"caption", "parse_mode", "caption_entities"}
            } | {"media": media}

        try:
            result = _photo_request(token, asset, transport, build)
            _mark(token, data, asset)
            return result
        except tc.TelegramAPIError as ex:
            if not _definite_photo_failure(ex):
                raise
            # API definitely rejected the visual replacement; keep the actual
            # existing image and edit its caption. Never discard full text.
    return transport("editMessageCaption", args, None)
