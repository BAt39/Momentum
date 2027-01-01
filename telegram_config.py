"""Private bot credentials, runtime status, owner pairing. No token in API responses."""

import os, re, secrets, threading, json, urllib.request, urllib.error, contextlib, datetime as dt
import momentum as m

LOCK = threading.RLock()
TOKEN_PATTERN = re.compile(r"^[0-9]{5,20}:[A-Za-z0-9_-]{20,100}$")


def current_token():
    with LOCK:
        try:
            return (m.DATA / "telegram.token").read_text().strip()
        except FileNotFoundError:
            return os.environ.get("TELEGRAM_BOT_TOKEN", "").strip()


class TelegramAPIError(RuntimeError):
    """A definite Telegram API rejection, never a transport/unknown outcome."""

    def __init__(self, code, description="", retry_after=None):
        self.code = int(code)
        self.retry_after = retry_after
        # Keep raw Telegram descriptions and credentials out of user/log output.
        description = str(description).lower()
        self.invalid_file = any(
            x in description
            for x in (
                "wrong file identifier",
                "file_id",
                "file identifier",
                "wrong remote file",
            )
        )
        self.unsupported = self.code == 404 or any(
            x in description
            for x in (
                "method not found",
                "method is not found",
                "method is not supported",
                "unknown method",
            )
        )
        super().__init__("Telegram вернул ошибку HTTP " + str(self.code))


def _rejected(method, code, result):
    description = str(result.get("description", "")).lower()
    if (
        code == 400
        and method == "answerCallbackQuery"
        and ("query is too old" in description or "query id is invalid" in description)
    ):
        return True
    if code == 400 and method in {
        "editMessageText",
        "editMessageCaption",
        "editMessageMedia",
        "editMessageReplyMarkup",
    }:
        if "message is not modified" in description:
            return {"not_modified": True}
        if any(
            s in description
            for s in (
                "message to edit not found",
                "message can't be edited",
                "message can not be edited",
            )
        ):
            raise ValueError("MENU_RECREATE") from None
    if code == 401:
        raise ValueError("Telegram отклонил токен. Проверь BotFather.") from None
    if code == 409:
        raise RuntimeError(
            "Конфликт: бот уже работает в другом процессе или через webhook."
        ) from None
    raise TelegramAPIError(
        code, description, result.get("parameters", {}).get("retry_after")
    ) from None


def _multipart(data, files):
    boundary = "momentum-" + secrets.token_hex(18)
    parts = []

    def field(name):
        if not re.fullmatch(r"[A-Za-z0-9_]+", name):
            raise ValueError("Invalid multipart field")
        return name

    for k, v in (data or {}).items():
        k = field(k)
        value = (
            v
            if isinstance(v, str)
            else json.dumps(v, ensure_ascii=False, separators=(",", ":"))
        )
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n'.encode()
            + value.encode()
            + b"\r\n"
        )
    for k, (filename, content, mime) in files.items():
        k = field(k)
        if not re.fullmatch(r"[A-Za-z0-9_.-]+", filename) or not re.fullmatch(
            r"[A-Za-z0-9.+-]+/[A-Za-z0-9.+-]+", mime
        ):
            raise ValueError("Invalid multipart file name or type")
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"; filename="{filename}"\r\nContent-Type: {mime}\r\n\r\n'.encode()
            + content
            + b"\r\n"
        )
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), "multipart/form-data; boundary=" + boundary


def request(token, method, data=None, timeout=40, *, files=None):
    if not TOKEN_PATTERN.fullmatch(token):
        raise ValueError("Неверный формат токена BotFather")
    body, content_type = (
        _multipart(data, files)
        if files
        else (json.dumps(data or {}).encode(), "application/json")
    )
    try:
        req = urllib.request.Request(
            "https://api.telegram.org/bot" + token + "/" + method,
            body,
            {"Content-Type": content_type},
        )
        with urllib.request.urlopen(req, timeout=timeout) as response:
            result = json.load(response)
    except urllib.error.HTTPError as error:
        try:
            result = json.load(error)
        except Exception:
            result = {}
        # A proxy/server failure may be an unknown outcome (e.g. accepted send,
        # response lost), so don't let branding retry it as a different message.
        if error.code >= 500:
            raise RuntimeError("Не удалось подтвердить ответ Telegram.") from None
        return _rejected(method, error.code, result)
    except Exception:
        raise RuntimeError(
            "Не удалось связаться с Telegram. Проверь доступ к сети."
        ) from None
    if not isinstance(result, dict):
        raise RuntimeError("Telegram не подтвердил запрос")
    if not result.get("ok"):
        code = result.get("error_code")
        if isinstance(code, int) and 400 <= code < 500:
            return _rejected(method, code, result)
        raise RuntimeError("Telegram не подтвердил запрос")
    if "result" not in result:
        raise RuntimeError("Telegram не подтвердил запрос")
    return result["result"]


def connect(value):
    token = value.strip()
    if not TOKEN_PATTERN.fullmatch(token):
        raise ValueError("Вставь полный токен, полученный в BotFather.")
    try:
        bot = request(token, "getMe", timeout=12)
        if not bot.get("is_bot") or not bot.get("username"):
            raise ValueError("Токен не принадлежит боту.")
        webhook = request(token, "getWebhookInfo", timeout=12)
        if webhook.get("url"):
            raise ValueError(
                "У бота активен webhook. Используй отдельного бота Momentum, чтобы не нарушить существующую интеграцию."
            )
    except RuntimeError as e:
        raise ValueError(str(e)) from None
    with LOCK:
        if current_token() != token:
            # Never migrate owner or offsets silently from another bot.
            m.set_config("telegram_owner", "")
            m.set_config("telegram_pair", secrets.token_urlsafe(18))
        elif not (
            m.config("telegram_owner") or os.environ.get("TELEGRAM_OWNER_ID")
        ) and not m.config("telegram_pair"):
            m.set_config("telegram_pair", secrets.token_urlsafe(18))
        target = m.DATA / "telegram.token"
        fd = os.open(str(target) + ".new", os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.fchmod(fd, 0o600)
            os.write(fd, token.encode())
        finally:
            os.close(fd)
        os.replace(str(target) + ".new", target)
        m.set_config("telegram_username", bot["username"])
        m.set_config("telegram_health", "verified")
    return status()


def pair_code():
    return m.config("telegram_pair") or os.environ.get("TELEGRAM_PAIR_CODE", "")


def model_directory(name):
    if name not in {"base", "small", "turbo"}:
        return None
    for root in (m.DATA.parent / "models", m.ROOT / "models"):
        path = root / ("whisper-" + name)
        if (path / "model.bin").is_file() and (path / "tokenizer.json").is_file():
            return path
    return None


def model_path():
    for name in dict.fromkeys(
        (m.config("voice_model", "turbo"), "turbo", "small", "base")
    ):
        path = model_directory(name)
        if path is not None:
            return path
    return None


def voice_python():
    # The public installer ships only the core runtime. A user-installed
    # voice environment stays outside the signed app and survives updates.
    for root in (m.DATA.parent / "voice-venv", m.ROOT / ".venv", m.ROOT / "python"):
        python = root / "bin" / ("python3.12" if root.name == "python" else "python")
        packages = root / "lib" / "python3.12" / "site-packages"
        if python.is_file() and (packages / "faster_whisper" / "__init__.py").is_file():
            return python
    return None


def built_in_voice():
    return voice_python() is not None and model_path() is not None


def voice_available():
    return bool(os.environ.get("MOMENTUM_TRANSCRIBE_CMD")) or built_in_voice()


def effective_health(health, last_poll, processing="", now=None):
    now = now or dt.datetime.now(m.ZONE)

    def seconds(value):
        try:
            return (now - dt.datetime.fromisoformat(value)).total_seconds()
        except (ValueError, TypeError):
            return float("inf")

    if processing and seconds(processing) < 300:
        return "processing"
    if health == "online" and seconds(last_poll) > 90:
        return "reconnecting"
    return health


def status():
    configured = bool(current_token())
    owner = bool(m.config("telegram_owner") or os.environ.get("TELEGRAM_OWNER_ID"))
    return {
        "configured": configured,
        "owner": owner,
        "voice": voice_available(),
        "username": m.config("telegram_username", ""),
        "pair_code": pair_code() if configured and not owner else "",
        "health": effective_health(
            m.config("telegram_health", "idle"),
            m.config("telegram_last_poll", ""),
            m.config("telegram_processing", ""),
        )
        if configured
        else "idle",
        "last_poll": m.config("telegram_last_poll", "") if configured else "",
        "voice_language": m.config("voice_language", "ru"),
        "voice_model": model_path().name.replace("whisper-", "")
        if model_path()
        else "",
        "voice_models": [
            name
            for name in ("base", "small", "turbo")
            if model_directory(name) is not None
        ],
    }


def disconnect():
    with LOCK:
        if os.environ.get("TELEGRAM_BOT_TOKEN"):
            raise ValueError(
                "Токен задан в окружении сервера. Удали его из server.env и перезапусти."
            )
        with contextlib.suppress(FileNotFoundError):
            (m.DATA / "telegram.token").unlink()
        for key in [
            "telegram_owner",
            "telegram_pair",
            "telegram_username",
            "telegram_health",
            "telegram_last_poll",
            "telegram_processing",
        ]:
            m.set_config(key, "")
    return status()
