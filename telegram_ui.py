"""Private Momentum Telegram interface. All content is owner-only."""

from html import escape
import datetime as dt
import re, pathlib
import momentum as m
from telegram_l10n import tr, error_text, priority_label, report_words, language

PAGE = 5
KINDS = {"task": "Задача", "idea": "Идея", "note": "Заметка", "inbox": "Входящие"}
COMMANDS = [
    ("start", "Главное меню"),
    ("today", "План на день"),
    ("tasks", "Все задачи"),
    ("projects", "Мои проекты"),
    ("inbox", "Разобрать входящие"),
    ("ideas", "Идеи"),
    ("notes", "Заметки"),
    ("recap", "Итоги дня"),
    ("trash", "Корзина"),
    ("version", "Создать версию проекта"),
    ("calendar", "События календаря"),
    ("folder", "Создать папку заметок"),
    ("music", "Музыкальная библиотека"),
    ("help", "Как пользоваться"),
]


def btn(label, query):
    return {"text": label, "callback_data": query}


def keyboard(*rows):
    return {"inline_keyboard": [list(r) for r in rows if r]}


def esc(s):
    return escape(str(s or ""), quote=False)


def short(s, n=52):
    s = " ".join(str(s or "").split())
    return s if len(s) <= n else s[: n - 1] + "…"


def home_button():
    return btn(tr("‹ Меню"), "home")


def sections():
    return keyboard(
        [btn(tr("＋ Новая запись"), "capture")],
        [btn(tr("Сегодня"), "list:today:0"), btn(tr("Задачи"), "list:tasks:0")],
        [btn(tr("Проекты"), "projects:0"), btn(tr("Входящие"), "list:inbox:0")],
        [btn(tr("Заметки"), "list:notes:0"), btn(tr("Идеи"), "list:ideas:0")],
        [btn(tr("Календарь / напоминания"), "calendar"), btn(tr("Итоги дня"), "recap")],
        [btn(tr("♫ Музыка и эдиты"), "music:0")],
    )


def project_name(s, id):
    return next((p["name"] for p in s["projects"] if p["id"] == id), tr("Личное"))


def active_today(s):
    return [
        e
        for e in s["entries"]
        if e["kind"] == "task"
        and e["due"]
        and e["due"] <= s["today"]
        and not e["completed"]
    ]


def home(s, welcome=False):
    a = s["stats"]
    date = dt.date.fromisoformat(s["today"])
    remaining = sorted(active_today(s), key=m.task_order_key)
    ratio = a["planned_done"] / a["planned"] if a["planned"] else 0
    filled = max(0, min(10, round(ratio * 10)))
    lines = [
        "<b>M O M E N T U M</b>",
        "Welcome to Momentum" if welcome else tr("Сегодня"),
        date.strftime("%d.%m.%Y"),
        "",
        f"<b>{len(remaining)}{tr('</b> осталось · <b>')}{a['done']}{tr('</b> выполнено')}",
        f"<code>{'▰' * filled + '▱' * (10 - filled)}</code>  {a['planned_done']}/{a['planned']}{tr(' по плану')}",
        f"◷ {a['seconds'] // 60}{tr(' мин в фокусе')}",
        "",
    ]
    if remaining:
        next_task = remaining[0]
        lines += [
            tr("<b>Следующий шаг</b>"),
            esc(short(next_task["title"], 110))
            + " · "
            + priority_mark(next_task.get("priority", 3)),
            "",
        ]
    lines += [
        f"{tr('Входящие · ')}{sum((e['kind'] == 'inbox' for e in s['entries']))}",
        "<i>" + esc(s.get("daily_quote") or "One day or day one.") + "</i>",
    ]
    return "\n".join(lines), sections()


def recap(s, day=None):
    from daily_report import build_report

    r = build_report(s, day)
    headline, message = report_words(r)
    ratio = r["planned_done"] / r["planned"] if r["planned"] else 0
    bar = "■" * round(10 * ratio) + "□" * (10 - round(10 * ratio))
    d = dt.date.fromisoformat(r["date"])
    nav = [btn(tr("‹ Вчера"), "recap:" + (d - dt.timedelta(days=1)).isoformat())]
    if r["date"] < r["today"]:
        nav.append(
            btn(tr("Следующий ›"), "recap:" + (d + dt.timedelta(days=1)).isoformat())
        )
    lines = [
        f"{tr('<b>ИТОГИ · ')}{d.strftime('%d.%m.%Y')}</b>",
        "",
        f"<b>{esc(headline)}</b>",
        esc(message),
        "",
        f"<code>{bar}</code>  "
        + (f"{round(ratio * 100)}%" if r["planned"] else tr("нет плана")),
        f"✓ <b>{r['done']}{tr('</b>  выполнено   ·   <b>')}{r['planned_done']}/{r['planned']}{tr('</b>  по плану')}",
        f"◷ <b>{r['focus_seconds'] // 60}{tr('</b> мин фокуса · ')}{r['session_count']}{tr(' сессий')}",
        f"＋ <b>{r['captured']}{tr('</b> записей · ')}{r['ideas']}{tr(' идей')}",
    ]
    if r["completed"]:
        lines += ["", tr("<b>Что сделано</b>")]
        for e in r["completed"][:8]:
            lines.append(
                "✓ "
                + esc(short(e["title"], 90))
                + "  <i>"
                + esc(
                    short(
                        tr("Личное")
                        if not any(
                            x["id"] == e["id"] and x.get("project")
                            for x in s["entries"]
                        )
                        else e["project"],
                        40,
                    )
                )
                + "</i>"
            )
        if len(r["completed"]) > 8:
            lines.append(f"{tr('… и ещё ')}{len(r['completed']) - 8}")
    if r["project_totals"]:
        lines += ["", tr("<b>По проектам</b>")] + [
            "• "
            + esc(short(tr("Личное") if p["id"] == "personal" else p["name"], 50))
            + "  "
            + str(p["count"])
            for p in r["project_totals"][:5]
        ]
    lines += ["", "<i>" + esc(r["quote"]) + "</i>"]
    rows = [nav]
    if not r["reward_unlocked"]:
        lines += [
            "",
            tr("🔒 <b>Эдит закрыт</b>"),
            tr("Заверши хотя бы одну задачу в этот день, чтобы получить награду."),
        ]
    elif r["clips"]:
        rows.append([btn(tr("▶ Забрать награду"), "recapvideo:" + r["date"])])
    rows.append([btn(tr("Сегодня"), "list:today:0"), home_button()])
    return "\n".join(lines), keyboard(*rows)


def page_items(items, index):
    pages = max(1, (len(items) + PAGE - 1) // PAGE)
    index = max(0, min(index, pages - 1))
    return items[index * PAGE : (index + 1) * PAGE], index, pages


def List(s, mode, index=0):
    all = s["entries"]
    if mode == "today":
        items = active_today(s)
        title = tr("Сегодня")
    elif mode == "tasks":
        items = [e for e in all if e["kind"] == "task" and not e["completed"]]
        title = tr("Активные задачи")
    elif mode in ("ideas", "notes", "inbox"):
        items = [
            e
            for e in all
            if e["kind"] == {"ideas": "idea", "notes": "note", "inbox": "inbox"}[mode]
        ]
        title = {"ideas": tr("Идеи"), "notes": tr("Заметки"), "inbox": tr("Входящие")}[
            mode
        ]
    elif mode.startswith("p-"):
        id = mode[2:]
        title = project_name(s, id)
        items = [e for e in all if e["project"] == id]
    elif mode.startswith("nf-"):
        fid = mode[3:]
        folder = next((x for x in s.get("note_folders", []) if x["id"] == fid), None)
        title = folder["name"] if folder else tr("Без папки")
        items = [
            e
            for e in all
            if e["kind"] == "note" and (e.get("note_folder") or "none") == fid
        ]
    elif mode.startswith("v-"):
        vid = mode[2:]
        v = next((x for x in s.get("versions", []) if x["id"] == vid), None)
        if not v:
            return home(s)
        title = project_name(s, v["project_id"]) + " · " + v["label"]
        items = [e for e in all if e.get("version_id") == vid]
    else:
        return home(s)
    items.sort(key=m.task_order_key)
    selection, index, pages = page_items(items, index)
    lines = [f"<b>{esc(title)}{tr('</b> · ')}{len(items)}", ""]
    rows = []
    for i, e in enumerate(selection, 1 + index * PAGE):
        mark = "✓" if e["completed"] else ("○" if e["kind"] == "task" else "·")
        lines.append(f"{mark} <b>{i:02}.</b> {esc(short(e['title'], 110))}")
        meta = [project_name(s, e["project"]), tr(KINDS[e["kind"]])]
        if e["kind"] == "task":
            meta.insert(0, priority_mark(e.get("priority", 3)))
        v = next(
            (x for x in s.get("versions", []) if x["id"] == e.get("version_id")), None
        )
        if v:
            meta.append(v["label"])
        if e["due"]:
            meta.append(e["due"][8:10] + "." + e["due"][5:7])
        if e["attachment"]:
            meta.append(tr("вложение"))
        lines.append("    <i>" + esc(" · ".join(meta)) + "</i>")
        row = [btn(str(i).zfill(2) + tr(" · Открыть"), "entry:" + e["id"])]
        if e["kind"] == "task":
            row.append(
                btn(
                    tr("↶ Вернуть") if e["completed"] else tr("✓ Готово"),
                    ("undo:" if e["completed"] else "done:") + e["id"],
                )
            )
        rows.append(row)
    if not selection:
        lines.append(tr("Пока пусто. Отправь новую запись."))
    nav = []
    if index:
        nav.append(btn("‹", "list:" + mode + ":" + str(index - 1)))
    if pages > 1:
        nav.append(btn(f"{index + 1}/{pages}", "noop"))
    if index + 1 < pages:
        nav.append(btn("›", "list:" + mode + ":" + str(index + 1)))
    if nav:
        rows.append(nav)
    if mode.startswith("p-"):
        rows.append([btn(tr("Версии проекта"), "versions:" + mode[2:] + ":0")])
    rows.append([btn(tr("＋ Запись"), "capture"), home_button()])
    return "\n".join(lines), keyboard(*rows)


def projects(s, index=0):
    items, index, pages = page_items(s["projects"], index)
    lines = [tr("<b>Проекты</b> · ") + str(len(s["projects"])), ""]
    rows = []
    for p in items:
        n = sum(
            e["project"] == p["id"] and e["kind"] == "task" and not e["completed"]
            for e in s["entries"]
        )
        v = next(
            (x for x in s.get("versions", []) if x["id"] == p.get("active_version")),
            None,
        )
        lines.append(
            f"• <b>{esc(short(p['name'], 100))}{tr('</b> · ')}{n}{tr(' активных')}"
            + (" · " + esc(v["label"]) if v else "")
        )
        rows.append([btn(short(p["name"], 42) + f" · {n}", "list:p-" + p["id"] + ":0")])
    if not items:
        lines.append(
            tr("Пока нет проектов. Создай в приложении или через /project Название.")
        )
    nav = []
    if index:
        nav.append(btn("‹", "projects:" + str(index - 1)))
    if index + 1 < pages:
        nav.append(btn("›", "projects:" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows.append([home_button()])
    return "\n".join(lines), keyboard(*rows)


def priority_mark(level):
    return "▰" * level + "▱" * (5 - level) + " " + str(level) + "/5"


def priority_menu(eid, level):
    return (
        tr("<b>Приоритет задачи</b>\n")
        + priority_mark(level)
        + " · "
        + priority_label(level)
        + tr("\n\nОпредели, насколько важно выполнить её."),
        keyboard(
            *[
                [
                    btn(
                        ("✓ " if i == level else "")
                        + str(i)
                        + " · "
                        + priority_label(i),
                        "setpriority:" + eid + ":" + str(i),
                    )
                ]
                for i in range(5, 0, -1)
            ],
            [btn(tr("‹ Запись"), "entry:" + eid)],
        ),
    )


def detail(s, eid):
    e = next((x for x in s["entries"] if x["id"] == eid), None)
    if not e:
        return (tr("Запись не найдена."), keyboard([home_button()]))
    lines = [
        f"<b>{esc(tr(KINDS[e['kind']]))} · {esc(project_name(s, e['project']))}</b>",
        "",
        esc(short(e["title"], 240)),
    ]
    if e["kind"] == "task":
        lines.append(
            tr("Приоритет: ")
            + priority_mark(e.get("priority", 3))
            + " · "
            + priority_label(e.get("priority", 3))
        )
    if e["due"]:
        lines.append(tr("Срок: ") + esc(e["due"]))
    v = next((x for x in s.get("versions", []) if x["id"] == e.get("version_id")), None)
    if v:
        lines.append(tr("Версия: ") + esc(v["label"]))
    if e["completed"]:
        lines.append(tr("✓ Выполнено"))
    if e["body"]:
        lines.extend(["", esc(short(e["body"], 900))])
    has_original = bool(
        e["original"] and e["original"] != e["body"] and e["original"] != e["title"]
    )
    if has_original and e["kind"] != "task":
        lines.extend(
            ["", tr("<i>Исходное сообщение:</i>"), esc(short(e["original"], 500))]
        )
    files = e.get("attachments") or []
    if files:
        lines.append(tr("Вложения: ") + str(len(files)))
        lines.extend("• " + esc(short(f["attachment_name"], 70)) for f in files[:4])
    elif e["attachment"]:
        lines.append(tr("Вложение: ") + esc(short(e["attachment_name"], 90)))
    rows = []
    if e["kind"] == "task":
        rows.append(
            [
                btn(
                    tr("↶ Вернуть") if e["completed"] else tr("✓ Выполнить"),
                    ("undo:" if e["completed"] else "done:") + eid,
                )
            ]
        )
        rows.append(
            [
                btn(tr("Сегодня"), "due:" + eid + ":today"),
                btn(tr("Завтра"), "due:" + eid + ":tomorrow"),
                btn(tr("Без срока"), "due:" + eid + ":none"),
            ]
        )
        rows.append(
            [
                btn(
                    tr("▰ Приоритет ") + str(e.get("priority", 3)) + "/5",
                    "priority:" + eid,
                )
            ]
        )
        if has_original:
            rows.append([btn(tr("Исходное сообщение"), "original:" + eid)])
    rows.append(
        [btn(tr("Проект"), "move:" + eid + ":0"), btn(tr("Тип записи"), "kind:" + eid)]
    )
    if e.get("project") and any(
        v["project_id"] == e["project"] for v in s.get("versions", [])
    ):
        rows.append([btn(tr("Версия"), "entryversions:" + eid + ":0")])
    if e["kind"] == "note":
        if e.get("pinned"):
            lines.append(tr("Закреплена"))
        items = [x for x in s.get("note_items", []) if x["entry_id"] == eid]
        if items:
            lines += ["", tr("<b>Список</b>")]
            for item in items[:10]:
                lines.append(
                    ("☑ " if item["done"] else "☐ ") + esc(short(item["title"], 70))
                )
                rows.append(
                    [
                        btn(
                            ("✓ " if item["done"] else "○ ") + short(item["title"], 36),
                            "notecheck:" + item["id"] + ":" + eid,
                        )
                    ]
                )
        rows.append(
            [
                btn(tr("Дополнить"), "noteappend:" + eid),
                btn(
                    tr("Закрепить") if not e.get("pinned") else tr("Открепить"),
                    "notepin:" + eid,
                ),
            ]
        )
        rows.append([btn(tr("Папка заметки"), "notemove:" + eid)])
    rows.append([btn(tr("Удалить в корзину"), "trash-confirm:" + eid)])
    rows.append(
        [
            btn(
                tr("‹ Записи"),
                "list:"
                + (
                    "tasks"
                    if e["kind"] == "task"
                    else "ideas"
                    if e["kind"] == "idea"
                    else "notes"
                    if e["kind"] == "note"
                    else "inbox"
                )
                + ":0",
            ),
            home_button(),
        ]
    )
    return "\n".join(lines), keyboard(*rows)


AUDIO_EXTENSIONS = {".mp3", ".m4a", ".wav", ".flac", ".ogg", ".aac", ".aiff", ".opus"}


def telegram_audio(msg):
    if msg.get("audio"):
        return msg["audio"]
    d = msg.get("document")
    if d and (
        str(d.get("mime_type", "")).startswith("audio/")
        or pathlib.Path(d.get("file_name", "")).suffix.lower() in AUDIO_EXTENSIONS
    ):
        return d
    return None


def audio_name(audio):
    import music_library as ml

    filename = audio.get("file_name") or ""
    ext = pathlib.Path(filename).suffix.lower()
    if ext not in AUDIO_EXTENSIONS:
        typ = str(audio.get("mime_type", "")).lower().split(";")[0]
        ext = {
            "audio/mpeg": ".mp3",
            "audio/mp4": ".m4a",
            "audio/x-m4a": ".m4a",
            "audio/wav": ".wav",
            "audio/x-wav": ".wav",
            "audio/flac": ".flac",
            "audio/ogg": ".ogg",
            "audio/opus": ".opus",
            "audio/aac": ".aac",
            "audio/aiff": ".aiff",
        }.get(typ)
        if not ext:
            raise ValueError(
                tr("Неизвестный формат аудио. Отправь MP3, M4A, WAV, FLAC или OGG.")
            )
    # Telegram's audio player displays title + performer, not the technical filename.
    title = audio.get("title")
    performer = audio.get("performer")
    if title and not ml.generic_name(title):
        name = ml.display_filename(title, performer, ext)
        if name:
            return name
    if filename and not ml.generic_name(filename):
        return (
            ml.display_filename(pathlib.Path(filename).name, None, ext)
            or tr("Трек Telegram") + ext
        )
    return (
        ml.display_filename(
            pathlib.Path(filename).stem or tr("Трек Telegram"), None, ext
        )
        or tr("Трек Telegram") + ext
    )


def music_screen(s, index=0):
    tracks = s.get("music_tracks", [])
    items, index, pages = page_items(tracks, index)
    local = sum(t["kind"] == "local" for t in tracks)
    lines = [
        tr("<b>♫  БИБЛИОТЕКА</b>"),
        f"{local}{tr(' локальных треков · ')}{len(tracks) - local}{tr(' ссылок')}",
        "",
        tr("<b>Музыка для эдитов</b>"),
    ]
    rows = []
    for i, t in enumerate(items, 1 + index * PAGE):
        lines.append(
            f"{'♫' if t['kind'] == 'local' else '↗'}  <b>{i:02}.</b> "
            + esc(short(t["name"], 100))
        )
        if t["kind"] == "link" and t.get("link"):
            rows.append([{"text": short(t["name"], 35), "url": t["link"]}])
    if not tracks:
        lines.append(tr("Пока нет музыки. Отправь аудиофайл сюда."))
    nav = []
    if index:
        nav.append(btn("‹", "music:" + str(index - 1)))
    if pages > 1:
        nav.append(btn(f"{index + 1}/{pages}", "noop"))
    if index + 1 < pages:
        nav.append(btn("›", "music:" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows += [[btn(tr("＋ Добавить музыку"), "music-add")], [home_button()]]
    lines += ["", tr("<i>Локальные треки доступны для монтажа в Momentum.</i>")]
    return "\n".join(lines), keyboard(*rows)


def music_help():
    return (
        tr(
            "<b>Добавить музыку</b>\n\nОтправь аудиофайл MP3, M4A, WAV, FLAC, OGG или AAC — он попадёт в библиотеку.\nДля вложения к заметке ответь на неё аудио или напиши подпись «заметка: ...».\n\nSpotify-ссылка сохраняется как закладка: /music https://open.spotify.com/track/...\n\nЛимит скачивания через обычный Telegram Bot API — 20 МБ на файл."
        ),
        keyboard([btn(tr("‹ Библиотека"), "music:0"), home_button()]),
    )


def import_telegram_music(msg, api, fetch):
    import music_library as ml

    chat = msg["chat"]["id"]
    audio = telegram_audio(msg)
    key = f"tg-music:{m.config('telegram_username', '')}:{chat}:{msg['message_id']}"
    if ml.find_source(key):
        return
    if audio.get("file_size", 0) > 20 * 1024 * 1024:
        return send_screen(
            api,
            chat,
            (
                tr("Файл больше 20 МБ. Импортируй его прямо в библиотеку на Mac."),
                keyboard([btn(tr("Библиотека"), "music:0"), home_button()]),
            ),
        )
    name = audio_name(audio)
    att = fetch(audio["file_id"], name, audio.get("mime_type") or "audio/mpeg")
    # fetch creates a private, unlinked staging attachment; never uses a remote music URL.
    if not re.fullmatch(r"[a-f0-9]{32}\.[a-z0-9]{1,8}", att.get("attachment", "")):
        raise ValueError(tr("Некорректное вложение"))
    path = m.DATA / "files" / att["attachment"]
    if ml.generic_name(name) or pathlib.Path(name).stem.casefold() in {
        "трек telegram",
        "telegram track",
    }:
        name = ml.embedded_audio_name(path, pathlib.Path(name).suffix.lower()) or name
    row = ml.add_local(path.read_bytes(), name, source_key=key)
    path.unlink(missing_ok=True)
    return api(
        "sendMessage",
        chat_id=chat,
        text=tr("✓ <b>Музыка сохранена</b>\n")
        + esc(row["name"])
        + tr("\nДоступна в библиотеке для эдитов."),
        parse_mode="HTML",
        reply_markup=keyboard([btn(tr("♫ Библиотека"), "music:0"), home_button()]),
    )


def move(s, eid, index=0):
    if not any(e["id"] == eid for e in s["entries"]):
        return home(s)
    ps, index, pages = page_items(s["projects"], index)
    rows = [[btn(short(p["name"], 36), "assign:" + eid + ":" + p["id"])] for p in ps]
    rows.insert(0, [btn(tr("Без проекта"), "assign:" + eid + ":none")])
    nav = []
    if index:
        nav.append(btn("‹", "move:" + eid + ":" + str(index - 1)))
    if index + 1 < pages:
        nav.append(btn("›", "move:" + eid + ":" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows.append([btn(tr("Назад"), "entry:" + eid), home_button()])
    return (tr("<b>Переместить запись в проект</b>"), keyboard(*rows))


def kind_menu(eid):
    return (
        tr("<b>Как сохранить эту запись?</b>"),
        keyboard(
            [
                btn(tr("Задача"), "setkind:" + eid + ":task"),
                btn(tr("Идея"), "setkind:" + eid + ":idea"),
            ],
            [
                btn(tr("Заметка"), "setkind:" + eid + ":note"),
                btn(tr("Входящие"), "setkind:" + eid + ":inbox"),
            ],
            [btn(tr("Назад"), "entry:" + eid), home_button()],
        ),
    )


def capture():
    lines = [
        tr("<b>Новая запись · правила сортировки</b>"),
        tr("Отправь текст, голосовое или фото с подписью."),
        "",
        tr(
            "<b>Задачи</b> — сегодня, завтра, послезавтра, задача, надо, нужно, сделать.\n<code>Сегодня подготовить доклад</code>"
        ),
        tr(
            "<b>Идеи</b> — идея, предложение.\n<code>Идея для Momentum: новый раздел</code>"
        ),
        tr(
            "<b>Заметки</b> — заметка, навсегда, запомни, справка.\n<code>Заметка: полезная ссылка</code>"
        ),
        tr(
            "<b>Покупки</b> — список покупок.\n<code>Список покупок: молоко, хлеб</code>"
        ),
        tr("<b>Календарь</b> — <code>Календарь: завтра в 15:00 тренировка</code>"),
        tr("<b>Напоминания</b> — <code>Напомни завтра в 9:00 позвонить</code>"),
        tr("<b>Приоритет</b> — срочно, важно, приоритет 1–5, #p5."),
        tr(
            "<b>Проекты и версии</b> — название или псевдоним проекта; новая запись идёт в активную версию. Для другой версии: <code>идея для Momentum версия: 0.9.42 — обновить UI</code>. Неизвестная версия попадёт во входящие."
        ),
        tr(
            "<b>Несколько записей</b> — разделяй команды точкой с запятой. Без понятного триггера запись попадёт во входящие. Исходный текст сохраняется."
        ),
    ]
    ps = m.projects()
    if ps:
        lines.extend(
            ["", tr("<b>Твои проекты / псевдонимы</b>")]
            + [
                esc(
                    short(
                        p["name"]
                        + ((" · " + p["aliases"]) if p.get("aliases") else ""),
                        100,
                    )
                )
                for p in ps[:12]
            ]
        )
    return "\n\n".join(lines), keyboard([home_button()])


def menu_key(chat):
    return (
        "telegram_menu_message:" + m.config("telegram_username", "") + ":" + str(chat)
    )


def visible_key(chat):
    return "telegram_bottom:" + m.config("telegram_username", "") + ":" + str(chat)


def mark_visible(chat, message_id):
    if not isinstance(message_id, int) or message_id <= 0:
        return
    key = visible_key(chat)
    old = m.config(key, "0")
    if message_id > int(old if old.isdigit() else 0):
        m.set_config(key, message_id)


def send_screen(api, chat, screen, edit=None, after_message=None, refresh=False):
    """Place explicit commands below the command; buttons edit the active menu."""
    text, markup = screen
    params = {
        "chat_id": chat,
        "text": text,
        "parse_mode": "HTML",
        "reply_markup": markup,
        "link_preview_options": {"is_disabled": True},
    }
    key = menu_key(chat)
    stored = m.config(key, "")
    target = int(stored) if stored.isdigit() else None
    bottom = m.config(visible_key(chat), "0")
    latest = max(int(bottom) if bottom.isdigit() else 0, after_message or 0)
    move = refresh or (
        latest > 0
        and (
            target is None
            or target < latest
            or (after_message is not None and target <= after_message)
        )
    )
    if target and not move:
        try:
            result = api("editMessageText", message_id=target, **params)
            return (
                result
                if isinstance(result, dict) and result.get("message_id")
                else {"message_id": target}
            )
        except ValueError as e:
            if str(e) != "MENU_RECREATE":
                raise
            # Explicitly deleted/expired message; create a replacement.
        except RuntimeError:
            # Retry a transient edit against the same message instead of silently
            # ignoring commands or creating duplicate menus.
            raise
    result = api("sendMessage", **params)
    if isinstance(result, dict) and result.get("message_id"):
        new_id = result["message_id"]
        m.set_config(key, new_id)
        mark_visible(chat, new_id)
        # Only retire our previous navigation message, never a capture receipt.
        # A failed cleanup must not prevent delivery of the new menu.
        if target and target != new_id:
            try:
                api("deleteMessage", chat_id=chat, message_id=target)
            except Exception:
                try:
                    api(
                        "editMessageReplyMarkup",
                        chat_id=chat,
                        message_id=target,
                        reply_markup={"inline_keyboard": []},
                    )
                except Exception:
                    pass
            m.clear_telegram_link(chat, target)
    return result


def callback(query, api, is_owner, send_video=None):
    message = query.get("message") or {}
    actor = query.get("from", {})
    chat = message.get("chat", {})
    if not is_owner({"from": actor, "chat": chat}) or chat.get("id") != actor.get("id"):
        return
    api("answerCallbackQuery", callback_query_id=query["id"])
    payload = str(query.get("data") or "")
    parts = payload.split(":")
    action = parts[0]
    s = m.state()
    try:
        if action == "noop":
            return
        if action == "home":
            screen = home(s)
        elif action == "recap":
            screen = recap(s, parts[1] if len(parts) == 2 else None)
        elif action == "recapvideo":
            target = parts[1] if len(parts) == 2 else s["today"]
            from daily_report import reward_unlocked

            if not reward_unlocked(s, target):
                send_screen(api, chat["id"], recap(s, target), refresh=True)
                return
            if send_video:
                outcome = send_video(chat["id"], target)
                if isinstance(outcome, dict):
                    mark_visible(chat["id"], outcome.get("message_id"))
                send_screen(api, chat["id"], recap(m.state(), target), refresh=True)
            return
        elif action == "capture":
            screen = capture()
        elif action == "list" and len(parts) == 3:
            screen = List(s, parts[1], int(parts[2]))
        elif action == "projects" and len(parts) == 2:
            screen = projects(s, int(parts[1]))
        elif action == "calendar":
            screen = calendar_screen(s)
        elif action == "music" and len(parts) == 2:
            screen = music_screen(s, int(parts[1]))
        elif action == "music-add":
            screen = music_help()
        elif action == "calentry" and len(parts) == 2:
            screen = calendar_detail(s, parts[1])
        elif action == "notesfolders":
            screen = notes_folders(s)
        elif action == "notecheck" and len(parts) == 3:
            item = next(
                (
                    x
                    for x in s.get("note_items", [])
                    if x["id"] == parts[1] and x["entry_id"] == parts[2]
                ),
                None,
            )
            if not item:
                return
            __import__("note_tools").set_item(item["id"], not bool(item["done"]))
            screen = detail(m.state(), parts[2])
        elif action == "notepin" and len(parts) == 2:
            e = next(
                (
                    x
                    for x in s["entries"]
                    if x["id"] == parts[1] and x["kind"] == "note"
                ),
                None,
            )
            if not e:
                return
            m.patch_entry(e["id"], {"pinned": not bool(e.get("pinned"))})
            screen = detail(m.state(), e["id"])
        elif action == "notemove" and len(parts) == 2:
            e = next(
                (
                    x
                    for x in s["entries"]
                    if x["id"] == parts[1] and x["kind"] == "note"
                ),
                None,
            )
            if not e:
                return
            rows = [[btn(tr("Без папки"), "notefolder:" + e["id"] + ":none")]] + [
                [btn(short(f["name"], 40), "notefolder:" + e["id"] + ":" + f["id"])]
                for f in s.get("note_folders", [])[:20]
            ]
            rows.append([btn(tr("Назад"), "entry:" + e["id"])])
            screen = (tr("<b>Выбрать папку</b>"), keyboard(*rows))
        elif action == "notefolder" and len(parts) == 3:
            m.patch_entry(
                parts[1], {"note_folder": None if parts[2] == "none" else parts[2]}
            )
            screen = detail(m.state(), parts[1])
        elif action == "noteappend" and len(parts) == 2:
            e = next(
                (
                    x
                    for x in s["entries"]
                    if x["id"] == parts[1] and x["kind"] == "note"
                ),
                None,
            )
            if not e:
                return
            m.set_config(
                "telegram_pending_append:" + str(chat["id"]),
                __import__("json").dumps(
                    {"id": e["id"], "expires": __import__("time").time() + 600}
                ),
            )
            screen = (
                tr("<b>Дополнить заметку</b>\n")
                + esc(short(e["title"], 100))
                + tr(
                    "\n\nОтправь следующий текст. Он будет добавлен в конец заметки. /cancel — отмена."
                ),
                keyboard([btn(tr("Отмена"), "notecancel")]),
            )
        elif action == "notecancel":
            m.set_config("telegram_pending_append:" + str(chat["id"]), "")
            screen = notes_folders(s)
        elif action == "versions" and len(parts) == 3:
            screen = project_versions(s, parts[1], int(parts[2]))
        elif action == "vactivate" and len(parts) == 3:
            __import__("project_history").activate(parts[1], parts[2])
            screen = project_versions(m.state(), parts[1])
        elif action == "entryversions" and len(parts) == 3:
            screen = entry_versions(s, parts[1], int(parts[2]))
        elif action == "vassign" and len(parts) == 3:
            e = next((x for x in s["entries"] if x["id"] == parts[1]), None)
            if not e:
                return
            m.patch_entry(
                parts[1], {"version_id": None if parts[2] == "none" else parts[2]}
            )
            screen = detail(m.state(), parts[1])
        elif action == "trash":
            screen = trash_screen(int(parts[1]) if len(parts) == 2 else 0)
        elif action == "trash-confirm" and len(parts) == 2:
            e = next((x for x in s["entries"] if x["id"] == parts[1]), None)
            if not e:
                return
            screen = (
                tr("<b>Переместить в корзину?</b>\n")
                + esc(short(e["title"], 150))
                + tr("\nЗапись и вложения можно восстановить."),
                keyboard(
                    [
                        btn(tr("Да, удалить"), "trash-do:" + e["id"]),
                        btn(tr("Отмена"), "entry:" + e["id"]),
                    ]
                ),
            )
        elif action == "trash-do" and len(parts) == 2:
            if not any(x["id"] == parts[1] for x in s["entries"]):
                return
            m.trash_entry(parts[1])
            screen = (
                tr("✓ Запись в корзине."),
                keyboard(
                    [
                        btn(tr("Восстановить"), "restore:" + parts[1]),
                        btn(tr("Корзина"), "trash:0"),
                    ],
                    [home_button()],
                ),
            )
        elif action == "restore" and len(parts) == 2:
            if not any(x["id"] == parts[1] for x in m.trash_entries()):
                return
            m.restore_entry(parts[1])
            screen = detail(m.state(), parts[1])
        elif (
            action
            in {
                "entry",
                "done",
                "undo",
                "due",
                "move",
                "assign",
                "kind",
                "setkind",
                "priority",
                "setpriority",
                "original",
            }
            and len(parts) >= 2
        ):
            eid = parts[1]
            e = next((x for x in s["entries"] if x["id"] == eid), None)
            if not e:
                screen = (tr("Запись больше не существует."), keyboard([home_button()]))
            elif action == "entry":
                screen = detail(s, eid)
            elif action == "original" and len(parts) == 2:
                screen = (
                    tr("<b>Исходное сообщение</b>\n\n")
                    + esc(short(e.get("original") or e.get("body") or "", 3000)),
                    keyboard([btn(tr("‹ Запись"), "entry:" + eid)]),
                )
            elif action == "priority" and e["kind"] == "task" and len(parts) == 2:
                screen = priority_menu(eid, e.get("priority", 3))
            elif (
                action == "setpriority"
                and e["kind"] == "task"
                and len(parts) == 3
                and parts[2] in {"1", "2", "3", "4", "5"}
            ):
                m.patch_entry(eid, {"priority": int(parts[2])})
                screen = detail(m.state(), eid)
            elif action in {"done", "undo"} and e["kind"] == "task":
                if bool(e["completed"]) != (action == "done"):
                    m.patch_entry(eid, {"done": action == "done"})
                screen = detail(m.state(), eid)
            elif (
                action == "due"
                and e["kind"] == "task"
                and len(parts) == 3
                and parts[2] in {"today", "tomorrow", "none"}
            ):
                due = (
                    None
                    if parts[2] == "none"
                    else (
                        dt.date.fromisoformat(s["today"])
                        + dt.timedelta(days=parts[2] == "tomorrow")
                    ).isoformat()
                )
                m.patch_entry(eid, {"due": due})
                screen = detail(m.state(), eid)
            elif action == "move" and len(parts) == 3:
                screen = move(s, eid, int(parts[2]))
            elif (
                action == "assign"
                and len(parts) == 3
                and (
                    parts[2] == "none"
                    or any(p["id"] == parts[2] for p in s["projects"])
                )
            ):
                m.patch_entry(
                    eid, {"project": None if parts[2] == "none" else parts[2]}
                )
                screen = detail(m.state(), eid)
            elif action == "kind":
                screen = kind_menu(eid)
            elif action == "setkind" and len(parts) == 3 and parts[2] in KINDS:
                data = {"kind": parts[2]}
                if parts[2] != "task":
                    data.update({"due": None, "done": False})
                m.patch_entry(eid, data)
                screen = detail(m.state(), eid)
            else:
                screen = detail(s, eid)
        else:
            return
    except (ValueError, TypeError, IndexError):
        return
    result = send_screen(api, chat["id"], screen, edit=message.get("message_id"))
    target = result.get("message_id") if isinstance(result, dict) else None
    if target:
        if (
            action in {"entry", "done", "undo", "due", "assign", "setkind"}
            and len(parts) >= 2
            and any(e["id"] == parts[1] for e in m.state()["entries"])
        ):
            m.link_telegram(chat["id"], target, parts[1])
        else:
            m.clear_telegram_link(chat["id"], target)


def dispatch(update, api, is_owner, legacy, fetch=None, send_video=None):
    """Keep the one navigation panel below captures and bot receipts."""
    msg = update.get("message")
    cb = update.get("callback_query")
    candidate = (
        msg
        if msg
        else {
            "from": cb.get("from", {}),
            "chat": (cb.get("message") or {}).get("chat", {}),
        }
        if cb
        else {}
    )
    if not is_owner(candidate):
        return _dispatch(update, api, is_owner, legacy, fetch, send_video)
    chat = candidate["chat"]["id"]
    if msg:
        mark_visible(chat, msg.get("message_id"))

    def tracked_api(method, **kw):
        result = api(method, **kw)
        if method in {
            "sendMessage",
            "sendPhoto",
            "sendVideo",
            "sendDocument",
            "sendAudio",
            "sendVoice",
        } and isinstance(result, dict):
            mark_visible(chat, result.get("message_id"))
        return result

    result = _dispatch(update, tracked_api, is_owner, legacy, fetch, send_video)
    # A receipt is permanent, but the navigation panel must stay at the bottom.
    # Only one panel survives; albums downloaded from the same batch share it.
    if msg:
        bottom = m.config(visible_key(chat), "0")
        menu = m.config(menu_key(chat), "0")
        if bottom.isdigit() and (
            not menu or not menu.isdigit() or int(menu) < int(bottom)
        ):
            send_screen(tracked_api, chat, home(m.state()))
    return result


def _dispatch(update, api, is_owner, legacy, fetch=None, send_video=None):
    if "callback_query" in update:
        return callback(update["callback_query"], api, is_owner, send_video)
    msg = update.get("message")
    if not msg:
        return
    if not is_owner(msg):
        # Suppress the legacy pairing receipt: a newly authenticated owner sees
        # one welcome panel below their /start, not two overlapping messages.
        legacy(msg, send=lambda *_: None)
        if is_owner(msg):
            send_screen(
                api,
                msg["chat"]["id"],
                home(m.state(), welcome=True),
                after_message=msg["message_id"],
            )
        return
    chat = msg["chat"]["id"]
    raw = msg.get("text") or msg.get("caption") or ""
    command = raw.split(maxsplit=1)[0].split("@")[0].lower() if raw.strip() else ""
    s = m.state()
    pending_key = "telegram_pending_append:" + str(chat)
    try:
        pending = __import__("json").loads(m.config(pending_key, "") or "{}")
    except Exception:
        pending = {}
    if command == "/cancel":
        m.set_config(pending_key, "")
        return send_screen(api, chat, home(s), after_message=msg["message_id"])
    append_key = f"tg-append:{chat}:{msg['message_id']}"
    if __import__("note_tools").append_seen(append_key):
        return
    if (
        pending
        and pending.get("expires", 0) > __import__("time").time()
        and raw.strip()
        and not command.startswith("/")
        and not msg.get("photo")
        and not msg.get("voice")
        and not msg.get("document")
        and not msg.get("audio")
    ):
        m.set_config(pending_key, "")
        try:
            __import__("note_tools").append(pending["id"], raw, append_key)
        except ValueError as ex:
            return send_screen(
                api, chat, (esc(error_text(ex)), keyboard([home_button()]))
            )
        return send_screen(api, chat, detail(m.state(), pending["id"]))
    if msg.get("media_group_id") and msg.get("photo") and fetch:
        return capture_album(msg, api, fetch)
    linked = (
        m.telegram_link(chat, msg["reply_to_message"]["message_id"])
        if msg.get("reply_to_message", {}).get("message_id")
        else None
    )
    music_audio = telegram_audio(msg)
    explicit_music = bool(
        re.match(
            r"^\s*(?:в\s+библиотеку|библиотека|музыка|трек|to\s+library|library|music|track)\b",
            raw,
            re.I,
        )
    )
    explicit_note = bool(
        re.match(
            r"^\s*(?:заметк[ауи]|вложение|в заметку|идея|задача|note|attachment|idea|task)\b",
            raw,
            re.I,
        )
    )
    if music_audio and fetch and (explicit_music or (not linked and not explicit_note)):
        try:
            return import_telegram_music(msg, api, fetch)
        except ValueError as ex:
            return send_screen(
                api,
                chat,
                (
                    esc(error_text(ex)),
                    keyboard([btn(tr("♫ Библиотека"), "music:0"), home_button()]),
                ),
            )
    if (
        linked
        and fetch
        and any(msg.get(k) for k in ("photo", "voice", "document", "audio"))
    ):
        key = f"tg-attachment:{chat}:{msg['message_id']}"
        if m.attachment_seen(key):
            return
        if msg.get("photo"):
            f = msg["photo"][-1]
            att = fetch(f["file_id"], "telegram-photo.jpg", "image/jpeg")
        elif msg.get("voice"):
            f = msg["voice"]
            att = fetch(f["file_id"], "telegram-voice.ogg", "audio/ogg")
        elif msg.get("audio"):
            f = msg["audio"]
            att = fetch(f["file_id"], audio_name(f), f.get("mime_type") or "audio/mpeg")
        else:
            f = msg["document"]
            att = fetch(
                f["file_id"],
                f.get("file_name", "attachment.bin"),
                f.get("mime_type", "application/octet-stream"),
            )
        m.attach_to_entry(linked, att, raw, key)
        result = api(
            "sendMessage",
            chat_id=chat,
            text=tr("✓ <b>Вложение добавлено</b>\nК записи, на которую ты ответил."),
            parse_mode="HTML",
            reply_markup=keyboard(
                [btn(tr("Открыть запись"), "entry:" + linked), home_button()]
            ),
        )
        if result and result.get("message_id"):
            m.link_telegram(chat, result["message_id"], linked)
        return
    screen = None
    if command in {"/start", "/menu"}:
        screen = home(s, welcome=command == "/start")
    elif command == "/recap":
        screen = recap(s)
    elif command == "/projects":
        screen = projects(s)
    elif command == "/help":
        screen = capture()
    elif command == "/trash":
        screen = trash_screen(0)
    elif command == "/version":
        pieces = [x.strip() for x in raw.partition(" ")[2].split("|", 2)]
        if len(pieces) < 2:
            screen = (
                tr(
                    "<b>Новая версия</b>\n/version Название проекта | 0.2 | Название выпуска"
                ),
                keyboard([home_button()]),
            )
        else:
            p = next(
                (
                    x
                    for x in s["projects"]
                    if x["name"].casefold() == pieces[0].casefold()
                ),
                None,
            )
            if not p:
                screen = (tr("Проект не найден."), keyboard([home_button()]))
            else:
                try:
                    __import__("project_history").create_version(
                        p["id"], pieces[1], pieces[2] if len(pieces) > 2 else ""
                    )
                    screen = project_versions(m.state(), p["id"])
                except ValueError as ex:
                    screen = (esc(error_text(ex)), keyboard([home_button()]))
    elif command == "/music":
        url = raw.partition(" ")[2].strip()
        if url:
            try:
                __import__("music_library").add_link(url)
                screen = music_screen(m.state())
            except ValueError as ex:
                screen = (
                    esc(error_text(ex)),
                    keyboard([btn(tr("Библиотека"), "music:0"), home_button()]),
                )
        else:
            screen = music_screen(s)
    elif command == "/notes":
        screen = notes_folders(s)
    elif command == "/calendar":
        screen = calendar_screen(s)
    elif command == "/folder":
        name = raw.partition(" ")[2].strip()
        if name:
            __import__("note_tools").create_folder(name)
            screen = notes_folders(m.state())
        else:
            screen = (
                tr("<b>Новая папка</b>\n/folder Название"),
                keyboard([home_button()]),
            )
    elif command in {"/today", "/tasks", "/ideas", "/inbox"}:
        screen = List(s, command[1:])
    if screen:
        result = send_screen(api, chat, screen, after_message=msg["message_id"])
        if isinstance(result, dict) and result.get("message_id"):
            m.clear_telegram_link(chat, result["message_id"])
        return result
    # A typing indicator acknowledges that local speech recognition is working.
    if msg.get("voice"):
        try:
            api("sendChatAction", chat_id=chat, action="typing")
        except Exception:
            pass

    # Preserve the capture pipeline, then give one-tap editing of the captured entries.
    def send(chat, text):
        prefix = f"tg:{chat}:{msg['message_id']}:"
        es = [
            e
            for e in m.state()["entries"]
            if (e.get("source_key") or "").startswith(prefix)
        ]
        rows = [
            [btn(tr("Открыть · ") + short(e["title"], 36), "entry:" + e["id"])]
            for e in es[:5]
        ]
        events = [
            x
            for x in m.state().get("calendar_events", [])
            if (x.get("source_key") or "").startswith(prefix)
        ]
        if events:
            rows.extend(
                [
                    [
                        btn(
                            (
                                tr("Напоминание · ")
                                if x.get("record_kind") == "reminder"
                                else tr("Календарь · ")
                            )
                            + short(x["title"], 30),
                            "calentry:" + x["id"],
                        )
                    ]
                    for x in events[:3]
                ]
            )
            text += tr(
                "\n\nСистемные записи: готовые ожидают переноса в Apple Календарь / Напоминания на Mac. Неясная дата или время остаются черновиком."
            )
        rows.append([home_button()])
        versions = {v["id"]: v["label"] for v in m.state().get("versions", [])}
        version_lines = [
            short(e["title"], 55) + " → " + versions[e["version_id"]]
            for e in es
            if e.get("version_id") in versions
        ]
        if version_lines:
            text += tr("\n\nВерсии:\n") + "\n".join(version_lines[:5])
        formatted = esc(text[:2600])
        if msg.get("voice") and (es or events):
            transcript = (
                es[0].get("original") or ""
                if es
                else " ".join(x["body"] for x in events)
            )
            formatted += tr("\n\n<b>Распознанный текст</b>\n") + esc(
                short(transcript, 950)
            )
            formatted += tr(
                "\n\nЕсли есть ошибка, открой запись и проверь расшифровку в приложении."
            )
        result = api(
            "sendMessage",
            chat_id=chat,
            text=formatted,
            parse_mode="HTML",
            reply_markup=keyboard(*rows),
        )
        if len(es) == 1 and result and result.get("message_id"):
            m.link_telegram(chat, result["message_id"], es[0]["id"])
        return result

    legacy(msg, send=send)


def notes_folders(s):
    notes = [e for e in s["entries"] if e["kind"] == "note"]
    rows = [[btn(tr("Все заметки · ") + str(len(notes)), "list:notes:0")]]
    for f in s.get("note_folders", [])[:20]:
        n = sum(e.get("note_folder") == f["id"] for e in notes)
        rows.append(
            [btn(short(f["name"], 35) + " · " + str(n), "list:nf-" + f["id"] + ":0")]
        )
    rows.append([btn(tr("Без папки"), "list:nf-none:0"), home_button()])
    return tr(
        "<b>Заметки</b>\nЗаписи, списки и папки. /folder Название — новая папка."
    ), keyboard(*rows)


def calendar_screen(s):
    es = [
        x
        for x in s.get("calendar_events", [])
        if not x.get("event_date") or x["event_date"] >= s["today"]
    ][:12]
    lines = [tr("<b>Календарь и Напоминания</b>"), ""]
    rows = []
    for e in es:
        status = {
            "draft": tr("черновик"),
            "ready": tr("ожидает синхронизации"),
            "synced": tr("в календаре"),
        }.get(e["status"], e["status"])
        lines.append(
            (
                tr("☑ Напоминание: ")
                if e.get("record_kind") == "reminder"
                else tr("• Событие: ")
            )
            + esc(short(e["title"], 80))
            + " · "
            + esc(
                tr("в Напоминаниях")
                if e.get("record_kind") == "reminder" and e["status"] == "synced"
                else status
            )
        )
        rows.append([btn(short(e["title"], 42), "calentry:" + e["id"])])
    if not es:
        lines.append(tr("Нет будущих событий."))
    lines.append(
        tr(
            "\nКалендарь: завтра в 15:00 тренировка.\nНапомни мне завтра в 19:00 купить молоко."
        )
    )
    rows.append([home_button()])
    return "\n".join(lines), keyboard(*rows)


def calendar_detail(s, id):
    e = next((x for x in s.get("calendar_events", []) if x["id"] == id), None)
    if not e:
        return calendar_screen(s)
    status = {
        "draft": tr("Нужно указать дату и время в приложении"),
        "ready": tr("Ожидает синхронизации с выбранным календарём"),
        "synced": tr("Синхронизировано с системным календарём"),
    }[e["status"]]
    if e.get("record_kind") == "reminder":
        status = {
            "draft": tr("Уточни дату или время в приложении"),
            "ready": tr("Ожидает синхронизации с Apple Напоминаниями"),
            "synced": tr("Сохранено в Apple Напоминаниях"),
        }[e["status"]]
    return (
        "<b>"
        + esc(e["title"])
        + "</b>\n"
        + esc(
            (
                e["start_at"]
                or e["event_date"]
                or (
                    tr("Без срока")
                    if e.get("record_kind") == "reminder" and e["status"] != "draft"
                    else tr("Дата не определена")
                )
            ).replace("T", " ")[:16]
        )
        + "\n"
        + esc(status)
        + "\n\n"
        + esc(short(e["body"], 700)),
        keyboard([btn(tr("Календарь"), "calendar"), home_button()]),
    )


def project_versions(s, pid, index=0):
    p = next((p for p in s["projects"] if p["id"] == pid), None)
    if not p:
        return home(s)
    items, index, pages = page_items(
        [v for v in s.get("versions", []) if v["project_id"] == pid], index
    )
    lines = [tr("<b>Версии · ") + esc(p["name"]) + "</b>", ""]
    rows = []
    for v in reversed(items):
        active = p.get("active_version") == v["id"]
        lines.append(
            ("● " if active else "○ ")
            + esc(v["label"])
            + (" · " + esc(short(v["title"], 70)) if v["title"] else "")
        )
        row = [btn(short(v["label"], 25), "list:v-" + v["id"] + ":0")]
        if not active:
            row.append(btn(tr("Активировать"), "vactivate:" + pid + ":" + v["id"]))
        rows.append(row)
    if not items:
        lines.append(
            tr(
                "Создай через приложение или /version Название проекта | 0.1 | Название выпуска"
            )
        )
    nav = []
    if index:
        nav.append(btn("‹", "versions:" + pid + ":" + str(index - 1)))
    if index + 1 < pages:
        nav.append(btn("›", "versions:" + pid + ":" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows.append([btn(tr("Назад"), "list:p-" + pid + ":0"), home_button()])
    return "\n".join(lines), keyboard(*rows)


def entry_versions(s, eid, index=0):
    e = next((e for e in s["entries"] if e["id"] == eid), None)
    if not e:
        return home(s)
    vs, index, pages = page_items(
        [v for v in s.get("versions", []) if v["project_id"] == e.get("project")], index
    )
    rows = [[btn(tr("Без версии"), "vassign:" + eid + ":none")]]
    rows.extend(
        [[btn(short(v["label"], 35), "vassign:" + eid + ":" + v["id"])] for v in vs]
    )
    nav = []
    if index:
        nav.append(btn("‹", "entryversions:" + eid + ":" + str(index - 1)))
    if index + 1 < pages:
        nav.append(btn("›", "entryversions:" + eid + ":" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows.append([btn(tr("Назад"), "entry:" + eid), home_button()])
    return tr("<b>Выбрать версию</b>"), keyboard(*rows)


def trash_screen(index=0):
    items, index, pages = page_items(m.trash_entries(), index)
    lines = [tr("<b>Корзина</b>"), ""]
    rows = []
    for e in items:
        lines.append("• " + esc(short(e["title"], 100)))
        rows.append([btn("↶ " + short(e["title"], 38), "restore:" + e["id"])])
    if not items:
        lines.append(tr("Корзина пуста."))
    nav = []
    if index:
        nav.append(btn("‹", "trash:" + str(index - 1)))
    if index + 1 < pages:
        nav.append(btn("›", "trash:" + str(index + 1)))
    if nav:
        rows.append(nav)
    rows.append([home_button()])
    return "\n".join(lines), keyboard(*rows)


def capture_album(msg, api, fetch):
    chat = msg["chat"]["id"]
    group = str(msg["media_group_id"])
    caption = msg.get("caption", "").strip()
    key = f"tg-album-file:{chat}:{msg['message_id']}"
    if m.attachment_seen(key):
        return
    a = m.album(chat, group)
    if not a:
        raw = caption or tr("Фотоальбом")
        e = m.route(
            raw,
            "telegram",
            f"tg-album:{chat}:{group}",
            single=True,
            default_kind="note",
        )[0]
        m.album_create(chat, group, e["id"], bool(caption))
        a = m.album(chat, group)
    elif caption and not a["caption_seen"]:
        m.route(
            caption,
            "telegram",
            single=True,
            default_kind="note",
            existing_id=a["entry_id"],
        )
        m.album_update(chat, group, caption_seen=True)
        a = m.album(chat, group)
    photo = msg["photo"][-1]
    att = fetch(photo["file_id"], "telegram-photo.jpg", "image/jpeg")
    m.attach_to_entry(a["entry_id"], att, caption, key)
    e = next((x for x in m.state()["entries"] if x["id"] == a["entry_id"]), None)
    if not e:
        return
    count = len(e.get("attachments") or [])
    text = f"✓ <b>{esc(tr(KINDS[e['kind']]))}{tr(' сохранена</b>\n')}{esc(short(e['title'], 180))}{tr('\nФото: <b>')}{count}</b>"
    markup = keyboard([btn(tr("Открыть запись"), "entry:" + e["id"]), home_button()])
    if a["receipt"] and a["receipt"] > 0:
        try:
            api(
                "editMessageText",
                chat_id=chat,
                message_id=a["receipt"],
                text=text,
                parse_mode="HTML",
                reply_markup=markup,
            )
        except Exception:
            pass
    elif a["receipt"] is None:
        # Mark attempted before sending; stale retry never spams another receipt.
        m.album_update(chat, group, receipt=-1)
        result = api(
            "sendMessage",
            chat_id=chat,
            text=text,
            parse_mode="HTML",
            reply_markup=markup,
        )
        if isinstance(result, dict) and result.get("message_id"):
            m.album_update(chat, group, receipt=result["message_id"])
            m.link_telegram(chat, result["message_id"], e["id"])


def localized_commands(lang=None):
    return [{"command": k, "description": tr(v, lang)} for k, v in COMMANDS]


def configure_menu(api):
    from telegram_branding import DESCRIPTION, SHORT_DESCRIPTION

    api("setMyCommands", commands=localized_commands())
    api("setMyDescription", description=DESCRIPTION)
    api("setMyShortDescription", short_description=SHORT_DESCRIPTION)
