"""Telegram presentation strings only: language follows Momentum preferences.

Never translate titles, user notes, transcripts, filenames or project names.
The dictionary is used only for explicit application-authored text literals.
"""

import momentum as m

# Tab-delimited exact UI phrases; explicit \n placeholders retain line breaks.
_TABLE = r"""Задача	Task
Идея	Idea
Заметка	Note
Входящие	Inbox
Главное меню	Home
План на день	Today's plan
Все задачи	All tasks
Мои проекты	My projects
Разобрать входящие	Review inbox
Идеи	Ideas
Заметки	Notes
Итоги дня	Daily recap
Корзина	Trash
Создать версию проекта	Create project version
События календаря	Calendar and reminders
Создать папку заметок	Create notes folder
Музыкальная библиотека	Music library
Как пользоваться	How it works
‹ Меню	‹ Menu
＋ Новая запись	＋ New capture
Сегодня	Today
Задачи	Tasks
Проекты	Projects
Календарь / напоминания	Calendar / reminders
♫ Музыка и эдиты	♫ Music & edits
Личное	Personal
<b>Следующий шаг</b>	<b>Next step</b>
‹ Вчера	‹ Previous day
Следующий ›	Next day ›
нет плана	No plan
<b>Что сделано</b>	<b>Completed</b>
<b>По проектам</b>	<b>By project</b>
🔒 <b>Эдит закрыт</b>	🔒 <b>Edit locked</b>
Заверши хотя бы одну задачу в этот день, чтобы получить награду.	Complete at least one task on this day to earn the reward.
▶ Забрать награду	▶ Claim reward
Активные задачи	Active tasks
Без папки	No folder
вложение	attachment
 · Открыть	 · Open
↶ Вернуть	↶ Reopen
✓ Готово	✓ Done
Пока пусто. Отправь новую запись.	Nothing here yet. Send a new capture.
Версии проекта	Project versions
＋ Запись	＋ Capture
<b>Проекты</b> · 	<b>Projects</b> ·\s
Пока нет проектов. Создай в приложении или через /project Название.	No projects yet. Create one in the app or use /project Name.
\n\nОпредели, насколько важно выполнить её.	\n\nChoose how important this task is.
‹ Запись	‹ Record
<b>Приоритет задачи</b>\n	<b>Task priority</b>\n
Запись не найдена.	Record not found.
Приоритет: 	Priority:\s
Срок: 	Due:\s
Версия: 	Version:\s
✓ Выполнено	✓ Completed
<i>Исходное сообщение:</i>	<i>Original message:</i>
Вложения: 	Attachments:\s
Вложение: 	Attachment:\s
✓ Выполнить	✓ Complete
Завтра	Tomorrow
Без срока	No due date
▰ Приоритет 	▰ Priority\s
Исходное сообщение	Original message
Проект	Project
Тип записи	Record type
Версия	Version
Закреплена	Pinned
<b>Список</b>	<b>Checklist</b>
Дополнить	Append
Закрепить	Pin
Открепить	Unpin
Папка заметки	Note folder
Удалить в корзину	Move to trash
‹ Записи	‹ Records
Неизвестный формат аудио. Отправь MP3, M4A, WAV, FLAC или OGG.	Unsupported audio format. Send MP3, M4A, WAV, FLAC or OGG.
<b>♫  БИБЛИОТЕКА</b>	<b>♫  LIBRARY</b>
<b>Музыка для эдитов</b>	<b>Music for edits</b>
Пока нет музыки. Отправь аудиофайл сюда.	No music yet. Send an audio file here.
＋ Добавить музыку	＋ Add music
<i>Локальные треки доступны для монтажа в Momentum.</i>	<i>Local tracks are available for your Momentum edits.</i>
<b>Добавить музыку</b>\n\nОтправь аудиофайл MP3, M4A, WAV, FLAC, OGG или AAC — он попадёт в библиотеку.\nДля вложения к заметке ответь на неё аудио или напиши подпись «заметка: ...».\n\nSpotify-ссылка сохраняется как закладка: /music https://open.spotify.com/track/...\n\nЛимит скачивания через обычный Telegram Bot API — 20 МБ на файл.	<b>Add music</b>\n\nSend MP3, M4A, WAV, FLAC, OGG or AAC to add it to your library.\nTo attach it to a note, reply with audio or caption it “note: ...”.\n\nSpotify links are bookmarks: /music https://open.spotify.com/track/...\n\nTelegram's download limit is 20 MB per file.
‹ Библиотека	‹ Library
Файл больше 20 МБ. Импортируй его прямо в библиотеку на Mac.	The file is larger than 20 MB. Import it directly into the Mac library.
Библиотека	Library
Некорректное вложение	Invalid attachment
\nДоступна в библиотеке для эдитов.	\nAvailable in your library for edits.
✓ <b>Музыка сохранена</b>\n	✓ <b>Music saved</b>\n
♫ Библиотека	♫ Library
Без проекта	No project
<b>Переместить запись в проект</b>	<b>Move record to project</b>
Назад	Back
<b>Как сохранить эту запись?</b>	<b>How should this record be saved?</b>
<b>Новая запись · правила сортировки</b>	<b>New capture · sorting rules</b>
Отправь текст, голосовое или фото с подписью.	Send text, a voice message, or a photo with a caption.
<b>Задачи</b> — сегодня, завтра, послезавтра, задача, надо, нужно, сделать.\n<code>Сегодня подготовить доклад</code>	<b>Tasks</b> — today, tomorrow, task.\n<code>Today prepare a report</code>
<b>Идеи</b> — идея, предложение.\n<code>Идея для Momentum: новый раздел</code>	<b>Ideas</b> — idea.\n<code>Idea for Momentum: new section</code>
<b>Заметки</b> — заметка, навсегда, запомни, справка.\n<code>Заметка: полезная ссылка</code>	<b>Notes</b> — note.\n<code>Note: useful link</code>
<b>Покупки</b> — список покупок.\n<code>Список покупок: молоко, хлеб</code>	<b>Shopping lists</b> — use the currently supported Russian trigger.\n<code>Список покупок: milk, bread</code>
<b>Календарь</b> — <code>Календарь: завтра в 15:00 тренировка</code>	<b>Calendar</b> — use the currently supported date trigger: <code>Календарь: завтра в 15:00 training</code>
<b>Напоминания</b> — <code>Напомни завтра в 9:00 позвонить</code>	<b>Reminders</b> — use the currently supported date trigger: <code>Напомни завтра в 9:00 make a call</code>
<b>Приоритет</b> — срочно, важно, приоритет 1–5, #p5.	<b>Priority</b> — important, priority 1–5, #p5.
<b>Проекты и версии</b> — название или псевдоним проекта; новая запись идёт в активную версию. Для другой версии: <code>идея для Momentum версия: 0.9.42 — обновить UI</code>. Неизвестная версия попадёт во входящие.	<b>Projects and versions</b> — use a project name or alias. New records go to the active version. To select another: <code>Idea for Momentum version: 0.9.42 — update UI</code>. Unknown versions go to Inbox.
<b>Несколько записей</b> — разделяй команды точкой с запятой. Без понятного триггера запись попадёт во входящие. Исходный текст сохраняется.	<b>Multiple records</b> — separate captures with semicolons. Unclear captures go to Inbox. Your original text is retained.
<b>Твои проекты / псевдонимы</b>	<b>Your projects / aliases</b>
<b>Выбрать папку</b>	<b>Choose folder</b>
\n\nОтправь следующий текст. Он будет добавлен в конец заметки. /cancel — отмена.	\n\nSend the next text. It will be appended to the note. /cancel to cancel.
<b>Дополнить заметку</b>\n	<b>Append to note</b>\n
Отмена	Cancel
\nЗапись и вложения можно восстановить.	\nThe record and its attachments can be restored.
<b>Переместить в корзину?</b>\n	<b>Move to trash?</b>\n
Да, удалить	Yes, move to trash
✓ Запись в корзине.	✓ Record moved to trash.
Восстановить	Restore
Запись больше не существует.	This record no longer exists.
<b>Исходное сообщение</b>\n\n	<b>Original message</b>\n\n
✓ <b>Вложение добавлено</b>\nК записи, на которую ты ответил.	✓ <b>Attachment added</b>\nTo the record you replied to.
Открыть запись	Open record
<b>Новая версия</b>\n/version Название проекта | 0.2 | Название выпуска	<b>New version</b>\n/version Project name | 0.2 | Release name
Проект не найден.	Project not found.
<b>Новая папка</b>\n/folder Название	<b>New folder</b>\n/folder Name
Открыть · 	Open ·\s
Напоминание · 	Reminder ·\s
Календарь · 	Calendar ·\s
\n\nСистемные записи: готовые ожидают переноса в Apple Календарь / Напоминания на Mac. Неясная дата или время остаются черновиком.	\n\nReady items are queued for sync to Apple Calendar / Reminders on your Mac. Unclear dates or times remain drafts.
\n\nВерсии:\n	\n\nVersions:\n
\n\n<b>Распознанный текст</b>\n	\n\n<b>Transcript</b>\n
\n\nЕсли есть ошибка, открой запись и проверь расшифровку в приложении.	\n\nIf anything is wrong, open the record and review the transcript in the app.
Все заметки · 	All notes ·\s
<b>Заметки</b>\nЗаписи, списки и папки. /folder Название — новая папка.	<b>Notes</b>\nRecords, checklists and folders. /folder Name creates a folder.
<b>Календарь и Напоминания</b>	<b>Calendar and reminders</b>
черновик	draft
ожидает синхронизации	awaiting sync
в календаре	in Calendar
в Напоминаниях	in Reminders
☑ Напоминание: 	☑ Reminder:\s
• Событие: 	• Event:\s
Нет будущих событий.	No upcoming events.
\nКалендарь: завтра в 15:00 тренировка.\nНапомни мне завтра в 19:00 купить молоко.	\nSupported capture triggers: Календарь: завтра в 15:00 training.\nНапомни завтра в 19:00 buy milk.
Нужно указать дату и время в приложении	Set the date and time in the app
Ожидает синхронизации с выбранным календарём	Awaiting sync to the selected calendar
Синхронизировано с системным календарём	Synced to the system calendar
Уточни дату или время в приложении	Clarify the date or time in the app
Ожидает синхронизации с Apple Напоминаниями	Awaiting sync to Apple Reminders
Сохранено в Apple Напоминаниях	Saved to Apple Reminders
Календарь	Calendar
Дата не определена	Date not specified
<b>Версии · 	<b>Versions ·\s
Активировать	Activate
Создай через приложение или /version Название проекта | 0.1 | Название выпуска	Create in the app or use /version Project name | 0.1 | Release name
Без версии	No version
<b>Выбрать версию</b>	<b>Choose version</b>
<b>Корзина</b>	<b>Trash</b>
Корзина пуста.	Trash is empty.
Фотоальбом	Photo album
Напоминание	Reminder
Вложение больше 20 МБ	Attachment exceeds 20 MB
В библиотеке пока нет MP4 для итогов.	There are no MP4 recap videos in the library yet.
Видео недоступно или слишком большое для Telegram.	The video is unavailable or too large for Telegram.
Momentum · Итоги	Momentum · Recap
Не удалось передать видео. Открой библиотеку в Momentum.	Couldn't send the video. Open the library in Momentum.
Momentum подключён. /today • /projects • /inbox • /help	Momentum connected. /today • /projects • /inbox • /help
Напиши или надиктуй задачу, идею или заметку. Фото можно отправить с подписью.\n/today — задачи дня\n/projects — проекты\n/inbox — неразобранное\n/done ID — выполнено\n/project Название — создать проект\nПример: «Сегодня сделать уроки; идея для The Hunt Begins: новый моб»	Type or dictate a task, idea or note. Photos can have captions.\n/today — daily tasks\n/projects — projects\n/inbox — unsorted captures\n/done ID — complete a task\n/project Name — create a project\nExample: Today finish homework; idea for The Hunt Begins: new creature
/project Название	/project Name
Проект: 	Project:\s
Проекты\n	Projects\n
Пока нет проектов	No projects yet
\n\n/done ID — завершить задачу	\n\n/done ID — complete a task
Пока пусто.	Nothing here yet.
Задача не найдена	Task not found
Выполнено: 	Completed:\s
Неизвестная команда. /help	Unknown command. /help
Уже сохранено.	Already saved.
Голосовое сообщение — на разбор	Voice message — to review
Фото / вложение	Photo / attachment
Сохранено:\n	Saved:\n
Не удалось обработать запись. Проверь вложение или повтори сообщение.	Couldn't process the record. Check the attachment or try again.
Когда будет время	When there's time
Низкий	Low
Обычный	Normal
Высокий	High
Критичный	Critical
Проект не найден	Project not found
Версия не принадлежит проекту	This version does not belong to the project
Укажи название версии	Enter a version name
Версия с таким названием уже есть	A version with this name already exists
Название папки обязательно	Folder name is required
Папка не найдена	Folder not found
Текст пуст	Text is empty
Заметка не найдена	Note not found
Заметка достигла предельного размера; создай новую	This note reached its size limit; create another one
Пустой пункт	Empty checklist item
Пункт не найден	Checklist item not found
Неверный трек	Invalid track
Трек не найден	Track not found
Трек Telegram	Telegram track
Неподдерживаемое расширение аудио	Unsupported audio extension
Поддерживаются MP3, M4A, WAV, FLAC, OGG, AAC, AIFF	MP3, M4A, WAV, FLAC, OGG, AAC and AIFF are supported
Аудиофайл пуст	The audio file is empty
Нужна обычная ссылка open.spotify.com на песню или плейлист	Use a regular open.spotify.com track or playlist link
Нужна ссылка на песню или плейлист Spotify	Use a Spotify track or playlist link
Добавь текст задачи, не только приоритет	Add the task text, not just its priority
Приоритет должен быть от 1 до 5	Priority must be between 1 and 5
Запись не найдена	Record not found
Итоги будущего дня недоступны	Future daily recaps are unavailable
Заверши хотя бы одну задачу, чтобы открыть эдит итогов.	Complete at least one task to unlock your recap edit.
Добавь текст напоминания	Add reminder text
Укажи разумное время напоминания	Choose a reasonable reminder time
</b> осталось · <b>	</b> remaining · <b>
</b> выполнено	</b> completed
 по плану	 planned
 мин в фокусе	 min focused
Входящие · 	Inbox ·\s
<b>ИТОГИ · 	<b>RECAP ·\s
</b>  выполнено   ·   <b>	</b>  completed   ·   <b>
</b>  по плану	</b>  planned
</b> мин фокуса · 	</b> min focused ·\s
 сессий	 sessions
</b> записей · 	</b> captures ·\s
 идей	 ideas
 локальных треков · 	 local tracks ·\s
 ссылок	 links
… и ещё 	… and\s
</b> · 	</b> ·\s
 активных	 active
Итоги дня\nЗадачи: 	Daily recap\nTasks:\s
\nФокус: 	\nFocus:\s
 мин\nПлан: 	 min\nPlan:\s
 сохранена</b>\n	 saved</b>\n
\nФото: <b>	\nPhotos: <b>

"""
EN = {
    line.split("\t", 1)[0].replace(r"\s", " ").replace("\\n", "\n"): line.split(
        "\t", 1
    )[1]
    .replace("\\n", "\n")
    .replace(r"\s", " ")
    for line in _TABLE.splitlines()
    if "\t" in line
}


def language():
    return "en" if m.config("interface_language", "ru") == "en" else "ru"


def tr(ru, lang=None):
    return EN.get(ru, ru) if (lang or language()) == "en" else ru


def error_text(value):
    value = str(value)
    if language() != "en":
        return value
    # Only known system errors are translated. An unknown exception is kept out
    # of the message rather than accidentally translating/publishing user text.
    return EN.get(
        value, "Could not complete the request. Please check the entry and try again."
    )


def priority_label(level):
    return tr(m.PRIORITY_LABELS[level])


def report_words(report):
    if language() != "en":
        return report["headline"], report["message"]
    # The backend report contains fixed prose and counts, never user titles.
    headline = report["headline"]
    n = report["done"]
    return {
        "План выполнен.": (
            "Plan complete.",
            "You completed every planned task. Keep that pace.",
        ),
        "Движение есть.": (
            "Progress made.",
            f"You completed {n} task"
            + ("" if n == 1 else "s")
            + ". Unfinished work remains in your plan for tomorrow.",
        ),
        "Время вложено.": (
            "Time invested.",
            "You made time for focused work. Completing a task is the next step.",
        ),
        "Мысли обрели форму.": (
            "Thoughts take shape.",
            "Your new captures are in your workspace. Choose one and turn it into action.",
        ),
        "Начни с малого.": (
            "Start small.",
            "No completed tasks or focus sessions yet. One deliberate step can change the day.",
        ),
    }.get(headline, (headline, report["message"]))
