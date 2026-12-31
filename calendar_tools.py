"""Explicit calendar anchors and a local sync queue. Never guess missing dates."""

from datetime import datetime, date, timedelta, time
import re
import momentum as m


def init(c):
    c.execute(
        """CREATE TABLE IF NOT EXISTS calendar_events(id TEXT PRIMARY KEY,title TEXT NOT NULL,body TEXT NOT NULL,event_date TEXT,start_at TEXT,end_at TEXT,all_day INTEGER NOT NULL DEFAULT 0,status TEXT NOT NULL,source_key TEXT UNIQUE,created TEXT NOT NULL,calendar_ref TEXT)"""
    )
    if "record_kind" not in {
        r["name"] for r in c.execute("PRAGMA table_info(calendar_events)")
    }:
        c.execute(
            "ALTER TABLE calendar_events ADD COLUMN record_kind TEXT NOT NULL DEFAULT 'calendar'"
        )


_FILL = r"^\s*(?:(?:ну|так|вот|короче|пожалуйста|смотри)\b[\s,.:—-]*)*"
_CAL = (
    _FILL
    + r"(?:(?:запиши|добавь|создай|поставь|внеси|записать|добавить|запланируй)\s+(?:мне\s+)?)?(?:в\s+календарь|календарь|календарное событие|событие в календарь)\b"
)
_REM = (
    _FILL
    + r"(?:(?:напомни(?:\s+мне)?|напоминание|(?:запиши|добавь|создай|поставь|сделай)(?:\s+мне)?\s+(?:в\s+напоминания|напоминание)))\b"
)


def anchor_kind(raw):
    if re.match(_REM, raw, re.I):
        return "reminder"
    if re.match(_CAL, raw, re.I):
        return "calendar"
    return None


def is_anchor(raw):
    return anchor_kind(raw) is not None


def parse(raw):
    low = raw.lower()
    d = None
    base = date.fromisoformat(m.today())
    all_day = bool(re.search(r"\b(?:весь день|целый день|на весь день)\b", low))
    if re.search(r"\bпослезавтра\b", low):
        d = base + timedelta(days=2)
    elif re.search(r"\bзавтра\b", low):
        d = base + timedelta(days=1)
    elif re.search(r"\bсегодня\b", low):
        d = base
    else:
        iso = re.search(r"\b\d{4}-\d{2}-\d{2}\b", low)
        if iso:
            try:
                d = date.fromisoformat(iso.group())
            except ValueError:
                pass
        dd = re.search(r"\b(\d{1,2})\.(\d{1,2})(?:\.(\d{4}))?\b", low)
        if not d and dd:
            try:
                d = date(int(dd[3] or base.year), int(dd[2]), int(dd[1]))
            except ValueError:
                pass
        if not d:
            for i, word in enumerate(
                (
                    "понедельник",
                    "вторник",
                    "сред[ау]",
                    "четверг",
                    "пятниц[ау]",
                    "суббот[ау]",
                    "воскресенье",
                )
            ):
                if re.search(r"\b(?:в|на)\s+" + word + r"\b", low):
                    d = base + timedelta(days=(i - base.weekday()) % 7)
                    break
    hour = minute = None
    t = re.search(r"\b(?:в\s*)?([01]?\d|2[0-3]):([0-5]\d)\b", low)
    if t:
        hour = int(t[1])
        minute = int(t[2])
    else:
        t = re.search(
            r"\bв\s+([01]?\d|2[0-3])(?:\s+(?:час(?:а|ов)?))?(?:\s+(утра|дня|вечера))?\b",
            low,
        )
        if t:
            hour = int(t[1])
            minute = 0
            if t[2] in {"дня", "вечера"} and hour < 12:
                hour += 12
            if t[2] == "утра" and hour == 12:
                hour = 0
    duration = 60
    minutes = re.search(r"\b(?:на|длительность)\s+(\d{1,3})\s*мин", low)
    hours = re.search(r"\b(?:на|длительность)\s+(\d{1,2})\s*час", low)
    if minutes:
        duration = max(5, min(720, int(minutes[1])))
    elif hours:
        duration = max(5, min(720, int(hours[1]) * 60))
    start = end = None
    if d and (all_day or hour is not None):
        start = datetime.combine(
            d, time(0 if all_day else hour, 0 if all_day else minute), tzinfo=m.ZONE
        )
        end = (
            start + timedelta(days=1)
            if all_day
            else start + timedelta(minutes=duration)
        )
    title = re.sub(_CAL + r"\s*[:—, -]*", "", raw, flags=re.I)
    title = re.sub(
        r"\b(?:сегодня|завтра|послезавтра|весь день|целый день)\b",
        "",
        title,
        flags=re.I,
    )
    title = re.sub(r"\b(?:в\s*)?\d{1,2}:\d{2}\b", "", title)
    title = re.sub(
        r"\bв\s+\d{1,2}(?:\s+час(?:а|ов)?)?(?:\s+(?:утра|дня|вечера))?\b",
        "",
        title,
        flags=re.I,
    )
    title = re.sub(r"\b\d{4}-\d{2}-\d{2}\b|\b\d{1,2}\.\d{1,2}(?:\.\d{4})?\b", "", title)
    title = (
        m.auto_title(title.strip(" ,:—-"), "task")
        if title.strip(" ,:—-")
        else "Событие"
    )
    return {
        "title": title,
        "body": m.clean(raw),
        "event_date": d.isoformat() if d else None,
        "start_at": start.isoformat(timespec="seconds") if start else None,
        "end_at": end.isoformat(timespec="seconds") if end else None,
        "all_day": int(all_day),
        "status": "ready" if start else "draft",
    }


# Parse the same explicit commands from text and local speech transcription.
_NUMBERS = {
    "одну": 1,
    "один": 1,
    "одна": 1,
    "две": 2,
    "два": 2,
    "три": 3,
    "четыре": 4,
    "пять": 5,
    "шесть": 6,
    "семь": 7,
    "восемь": 8,
    "девять": 9,
    "десять": 10,
    "одиннадцать": 11,
    "двенадцать": 12,
    "тринадцать": 13,
    "четырнадцать": 14,
    "пятнадцать": 15,
    "шестнадцать": 16,
    "семнадцать": 17,
    "восемнадцать": 18,
    "девятнадцать": 19,
    "двадцать": 20,
    "тридцать": 30,
    "сорок": 40,
    "пятьдесят": 50,
    "шестьдесят": 60,
}
_NUMBER = r"(?:\d{1,3}|" + "|".join(sorted(_NUMBERS, key=len, reverse=True)) + r")"


def _number(s):
    return int(s) if s.isdigit() else _NUMBERS[s.lower()]


def _spoken_time(s):
    return re.sub(
        r"\bв\s+(" + _NUMBER + r")(?=\s+(?:час(?:а|ов)?|утра|дня|вечера)\b)",
        lambda x: "в " + str(_number(x[1])),
        s,
        flags=re.I,
    )


def parse_reminder(raw):
    content = re.sub(_REM + r"\s*[:—, -]*", "", raw, flags=re.I).strip()
    if not content:
        raise ValueError("Добавь текст напоминания")
    normalized = _spoken_time(content)
    relative = re.search(
        r"\bчерез\s+(?:("
        + _NUMBER
        + r")\s*)?(минут(?:у|ы)?|час(?:а|ов)?|день|дня|дней)\b",
        normalized,
        re.I,
    )
    if relative:
        n = _number(relative[1]) if relative[1] else 1
        unit = relative[2].lower()
        delta = (
            timedelta(minutes=n)
            if unit.startswith("мин")
            else timedelta(hours=n)
            if unit.startswith("час")
            else timedelta(days=n)
        )
        # Reject zero/implausible delays instead of silently making a past alert.
        if not 0 < delta.total_seconds() <= 366 * 86400:
            raise ValueError("Укажи разумное время напоминания")
        start = datetime.now(m.ZONE) + delta
        title = normalized[: relative.start()] + normalized[relative.end() :]
        return dict(
            title=m.auto_title(title.strip(" ,:—-"), "task"),
            body=m.clean(raw),
            event_date=start.date().isoformat(),
            start_at=start.isoformat(timespec="seconds"),
            end_at=None,
            all_day=0,
            status="ready",
        )
    e = parse("Календарь: " + normalized)
    e["body"] = m.clean(raw)
    e["end_at"] = None
    if e["start_at"]:
        e["status"] = "ready"
    elif e["event_date"]:
        # Date only: legitimate all-day reminder, but do not ignore an explicit unparsed time.
        if re.search(
            r"\b(?:в\s+(?:"
            + _NUMBER
            + r"|пол\w*|перв\w*|втор\w*|трет\w*)|утром|вечером|днём|ночью)\b|\d{1,2}:\d{2}",
            normalized,
            re.I,
        ):
            e["status"] = "draft"
        else:
            e["status"] = "ready"
            e["all_day"] = 1
    elif re.search(
        r"\b(?:через|завтра|сегодня|послезавтра|следующ\w*|утром|вечером|днём|ночью|в\s+\d{1,2})\b|\d{1,2}[:.]\d{1,2}",
        normalized,
        re.I,
    ):
        e["status"] = "draft"
    else:
        e["status"] = "ready"
        e["all_day"] = 0
    return e


def create(raw, source_key=None):
    kind = anchor_kind(raw) or "calendar"
    e = parse_reminder(raw) if kind == "reminder" else parse(_spoken_time(raw))
    e["body"] = m.clean(raw)
    e.update(
        {
            "id": m.uid(),
            "source_key": source_key,
            "created": m.now(),
            "calendar_ref": None,
            "record_kind": kind,
        }
    )
    with m.db() as c:
        if source_key:
            r = c.execute(
                "SELECT * FROM calendar_events WHERE source_key=?", (source_key,)
            ).fetchone()
            if r:
                return dict(r)
        c.execute(
            "INSERT INTO calendar_events(id,title,body,event_date,start_at,end_at,all_day,status,source_key,created,calendar_ref,record_kind) VALUES(:id,:title,:body,:event_date,:start_at,:end_at,:all_day,:status,:source_key,:created,:calendar_ref,:record_kind)",
            e,
        )
    return e


def list_events():
    with m.db() as c:
        return m.rows(
            c,
            "SELECT * FROM calendar_events ORDER BY COALESCE(start_at,created),created",
        )


def _manual_fields(data, kind):
    title = m.clean(data.get("title"), 140)
    if not title:
        raise ValueError("Название обязательно")
    all_day = int(bool(data.get("all_day")))
    start = datetime.fromisoformat(data["start_at"]) if data.get("start_at") else None
    if start and start.tzinfo is None:
        start = start.replace(tzinfo=m.ZONE)
    event_date = (
        start.astimezone(m.ZONE).date().isoformat() if start else data.get("event_date")
    )
    if event_date:
        date.fromisoformat(event_date)
    end = None
    if kind == "calendar":
        if not start or not data.get("end_at"):
            raise ValueError("Укажи начало и конец события")
        end = datetime.fromisoformat(data["end_at"])
        if end.tzinfo is None:
            end = end.replace(tzinfo=m.ZONE)
        if end <= start:
            raise ValueError("Окончание должно быть позже начала")
    elif all_day:
        start = None
        if not event_date:
            raise ValueError("Укажи дату напоминания")
    return dict(
        title=title,
        body=m.clean(data.get("body")),
        event_date=event_date,
        start_at=start.isoformat(timespec="seconds") if start else None,
        end_at=end.isoformat(timespec="seconds") if end else None,
        all_day=all_day,
        status="ready",
    )


def edit(id, data):
    with m.db() as c:
        current = c.execute(
            "SELECT * FROM calendar_events WHERE id=?", (id,)
        ).fetchone()
        if not current:
            raise ValueError("Запись не найдена")
        if current["status"] == "synced":
            raise ValueError(
                "Запись уже синхронизирована. Редактируй её в системном приложении."
            )
        e = _manual_fields(data, current["record_kind"])
        e["id"] = id
        c.execute(
            "UPDATE calendar_events SET title=:title,body=:body,event_date=:event_date,start_at=:start_at,end_at=:end_at,all_day=:all_day,status=:status WHERE id=:id",
            e,
        )
        return dict(
            c.execute("SELECT * FROM calendar_events WHERE id=?", (id,)).fetchone()
        )


def manual(data):
    kind = data.get("record_kind", "calendar")
    if kind not in {"calendar", "reminder"}:
        raise ValueError("Неизвестный тип записи")
    e = _manual_fields(data, kind)
    e.update(
        id=m.uid(),
        source_key=None,
        created=m.now(),
        calendar_ref=None,
        record_kind=kind,
    )
    with m.db() as c:
        c.execute(
            "INSERT INTO calendar_events(id,title,body,event_date,start_at,end_at,all_day,status,source_key,created,calendar_ref,record_kind) VALUES(:id,:title,:body,:event_date,:start_at,:end_at,:all_day,:status,:source_key,:created,:calendar_ref,:record_kind)",
            e,
        )
    return e


def synced(id, ref):
    ref = m.clean(ref, 500)
    if not ref:
        raise ValueError("Нет подтверждения календаря")
    with m.db() as c:
        if not c.execute(
            "UPDATE calendar_events SET status='synced',calendar_ref=? WHERE id=? AND status IN ('ready','synced')",
            (ref, id),
        ).rowcount:
            raise ValueError("Событие не готово к синхронизации")
    return {"ok": True}
