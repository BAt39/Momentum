"""Local, finite daily repeating tasks. The server calendar is authoritative."""

import datetime as dt
import sqlite3


def init(c):
    c.executescript("""
    CREATE TABLE IF NOT EXISTS recurring_tasks(
        id TEXT PRIMARY KEY, title TEXT NOT NULL, target TEXT NOT NULL DEFAULT '',
        body TEXT NOT NULL DEFAULT '', project TEXT REFERENCES projects(id) ON DELETE SET NULL,
        priority INTEGER NOT NULL CHECK(priority BETWEEN 1 AND 5),
        start_date TEXT NOT NULL,end_date TEXT NOT NULL,created TEXT NOT NULL,stopped_date TEXT
    );
    CREATE TABLE IF NOT EXISTS recurring_days(
        rule_id TEXT NOT NULL REFERENCES recurring_tasks(id) ON DELETE CASCADE,
        day TEXT NOT NULL,entry_id TEXT UNIQUE REFERENCES entries(id) ON DELETE SET NULL,
        missed INTEGER NOT NULL DEFAULT 0 CHECK(missed IN (0,1)), PRIMARY KEY(rule_id,day)
    );
    CREATE INDEX IF NOT EXISTS recurring_days_day ON recurring_days(day);
    """)
    cols = {row["name"] for row in c.execute("PRAGMA table_info(recurring_tasks)")}
    if "version_id" not in cols:
        c.execute(
            "ALTER TABLE recurring_tasks ADD COLUMN version_id TEXT REFERENCES project_versions(id) ON DELETE SET NULL"
        )
    if "template_entry_id" not in cols:
        c.execute(
            "ALTER TABLE recurring_tasks ADD COLUMN template_entry_id TEXT REFERENCES entries(id) ON DELETE SET NULL"
        )


def title_for(rule):
    return rule["title"] + (" · " + rule["target"] if rule["target"] else "")


def parsed(value):
    try:
        return dt.date.fromisoformat(str(value))
    except (ValueError, TypeError):
        raise ValueError("Укажи корректную дату")


def dates_for(rule):
    start = parsed(rule["start_date"])
    end = parsed(rule["end_date"])
    if rule["stopped_date"]:
        end = min(end, parsed(rule["stopped_date"]))
    for i in range(max(0, (end - start).days + 1)):
        yield (start + dt.timedelta(days=i)).isoformat()


def create(d):
    import momentum as m

    title = m.clean(d.get("title"), 160)
    target = m.clean(d.get("target"), 60)
    if not title:
        raise ValueError("Добавь название повторяющейся задачи")
    start = parsed(d.get("start_date") or m.today())
    end = parsed(d.get("end_date"))
    if start < parsed(m.today()) or end < start or (end - start).days > 365:
        raise ValueError("Выбери период от сегодняшнего дня до 366 дней")
    priority = m.valid_priority(d.get("priority", 3))
    project = d.get("project") or None
    rule = dict(
        id=m.uid(),
        title=title,
        target=target,
        body=m.clean(d.get("body")),
        project=project,
        priority=priority,
        start_date=start.isoformat(),
        end_date=end.isoformat(),
        created=m.now(),
        stopped_date=None,
    )
    with m.db() as c:
        c.execute("BEGIN IMMEDIATE")
        c.execute(
            "INSERT INTO recurring_tasks(id,title,target,body,project,priority,start_date,end_date,created,stopped_date) VALUES(:id,:title,:target,:body,:project,:priority,:start_date,:end_date,:created,:stopped_date)",
            rule,
        )
        sync(c, m.today())
    return rule


def configure_entry(c, entry_id, config):
    """Attach the existing entry as the first occurrence, in the caller's transaction.
    No duplicate entry, attachment, or reward is created when enabling recurrence."""
    import momentum as m

    if not isinstance(config, dict) or not isinstance(config.get("enabled"), bool):
        raise ValueError("Неверная настройка повторения")
    day = m.today()
    entry = c.execute(
        "SELECT * FROM entries WHERE id=? AND deleted_at IS NULL", (entry_id,)
    ).fetchone()
    if not entry or entry["kind"] != "task":
        raise ValueError("Повторять можно только задачи")
    link = c.execute(
        "SELECT d.day,d.missed,r.* FROM recurring_days d JOIN recurring_tasks r ON r.id=d.rule_id WHERE d.entry_id=?",
        (entry_id,),
    ).fetchone()
    if not config["enabled"]:
        if link and not link["stopped_date"] and link["end_date"] >= day:
            if link["day"] < day or link["missed"]:
                raise ValueError("Измени повторение в сегодняшней задаче")
            c.execute(
                "UPDATE recurring_tasks SET stopped_date=? WHERE id=?",
                (day, link["id"]),
            )
            # A future first occurrence becomes an ordinary task again, not a lost record.
            if link["day"] > day:
                c.execute("DELETE FROM recurring_days WHERE entry_id=?", (entry_id,))
            c.execute(
                "UPDATE entries SET updated_at=? WHERE id=?", (m.touch(), entry_id)
            )
        return
    title = m.clean(config.get("title", entry["title"]), 240)
    target = m.clean(config.get("target"), 60)
    if not title:
        raise ValueError("Добавь название повторяющейся задачи")
    start = parsed(config.get("start_date") or day)
    end = parsed(config.get("end_date"))
    if end < start or (end - start).days > 365 or end < parsed(day):
        raise ValueError("Выбери период до 366 дней")
    if link:
        if (
            link["missed"]
            or link["day"] < day
            or link["stopped_date"]
            or link["end_date"] < day
        ):
            raise ValueError("Измени повторение в сегодняшней активной задаче")
        if start.isoformat() != link["start_date"]:
            raise ValueError("Дата начала уже действующего повторения фиксирована")
        if end < parsed(link["day"]):
            raise ValueError("Конец периода не может быть раньше текущей отметки")
        c.execute(
            """UPDATE recurring_tasks SET title=?,target=?,body=?,project=?,priority=?,end_date=?,
            version_id=?,template_entry_id=? WHERE id=?""",
            (
                title,
                target,
                entry["body"],
                entry["project"],
                entry["priority"],
                end.isoformat(),
                entry["version_id"],
                entry_id,
                link["id"],
            ),
        )
        first = link["day"]
    else:
        if start < parsed(day):
            raise ValueError("Начало повторения не может быть в прошлом")
        if entry["completed"] and (
            entry["completed"][:10] != day or start.isoformat() != day
        ):
            raise ValueError(
                "Завершённую раньше задачу нельзя превратить в новую ежедневную отметку"
            )
        rid = m.uid()
        first = start.isoformat()
        c.execute(
            """INSERT INTO recurring_tasks(id,title,target,body,project,priority,start_date,end_date,created,stopped_date,version_id,template_entry_id)
            VALUES(?,?,?,?,?,?,?,?,?,NULL,?,?)""",
            (
                rid,
                title,
                target,
                entry["body"],
                entry["project"],
                entry["priority"],
                first,
                end.isoformat(),
                m.now(),
                entry["version_id"],
                entry_id,
            ),
        )
        c.execute(
            "INSERT INTO recurring_days(rule_id,day,entry_id) VALUES(?,?,?)",
            (rid, first, entry_id),
        )
    final_title = title + (" · " + target if target else "")
    c.execute(
        "UPDATE entries SET title=?,due=?,updated_at=? WHERE id=?",
        (final_title, first, m.touch(), entry_id),
    )


def stop(id):
    import momentum as m

    with m.db() as c:
        c.execute("BEGIN IMMEDIATE")
        sync(c, m.today())
        r = c.execute("SELECT id FROM recurring_tasks WHERE id=?", (id,)).fetchone()
        if not r:
            raise ValueError("Повторение не найдено")
        c.execute(
            "UPDATE recurring_tasks SET stopped_date=COALESCE(stopped_date,?) WHERE id=?",
            (m.today(), id),
        )
        c.execute(
            "DELETE FROM recurring_days WHERE rule_id=? AND day>?", (id, m.today())
        )
    return {"ok": True}


def sync(c, day):
    """Call inside write transaction. Backfill missed calendar days even after sleep/offline."""
    import momentum as m

    c.execute(
        """UPDATE recurring_days SET missed=1 WHERE day<? AND missed=0
        AND NOT EXISTS(SELECT 1 FROM entries WHERE entries.id=recurring_days.entry_id AND completed IS NOT NULL AND deleted_at IS NULL)""",
        (day,),
    )
    existing = {
        (r["rule_id"], r["day"])
        for r in c.execute("SELECT rule_id,day FROM recurring_days")
    }
    for rule in c.execute(
        "SELECT * FROM recurring_tasks WHERE start_date<=?", (day,)
    ).fetchall():
        for d in dates_for(rule):
            if d > day:
                break
            if (rule["id"], d) in existing:
                continue
            if d < day:
                c.execute(
                    "INSERT INTO recurring_days(rule_id,day,missed) VALUES(?,?,1)",
                    (rule["id"], d),
                )
                continue
            eid = m.uid()
            c.execute(
                """INSERT INTO entries(id,kind,title,body,project,due,created,completed,source,original,source_key,priority,updated_at,version_id)
                VALUES(?,'task',?,?,?,?,?,NULL,'desktop','',?,?,?,?)""",
                (
                    eid,
                    title_for(rule),
                    rule["body"],
                    rule["project"],
                    d,
                    m.now(),
                    "repeat:" + rule["id"] + ":" + d,
                    rule["priority"],
                    m.touch(),
                    rule["version_id"],
                ),
            )
            # Reuse actual attachment references; no file duplication or Telegram source-key reuse.
            if rule["template_entry_id"]:
                for f in c.execute(
                    "SELECT * FROM entry_files WHERE entry_id=? ORDER BY created,id",
                    (rule["template_entry_id"],),
                ).fetchall():
                    c.execute(
                        "INSERT INTO entry_files(id,entry_id,attachment,attachment_name,attachment_type,caption,source_key,created) VALUES(?,?,?,?,?,?,NULL,?)",
                        (
                            m.uid(),
                            eid,
                            f["attachment"],
                            f["attachment_name"],
                            f["attachment_type"],
                            f["caption"],
                            m.now(),
                        ),
                    )
                c.execute(
                    """UPDATE entries SET attachment=(SELECT attachment FROM entry_files WHERE entry_id=? ORDER BY created,id LIMIT 1),
                    attachment_name=(SELECT attachment_name FROM entry_files WHERE entry_id=? ORDER BY created,id LIMIT 1),
                    attachment_type=(SELECT attachment_type FROM entry_files WHERE entry_id=? ORDER BY created,id LIMIT 1) WHERE id=?""",
                    (eid, eid, eid, eid),
                )
            c.execute(
                "INSERT INTO recurring_days(rule_id,day,entry_id) VALUES(?,?,?)",
                (rule["id"], d, eid),
            )


def snapshots(c, day):
    history = {}
    for row in c.execute(
        """SELECT d.*,e.completed,e.deleted_at FROM recurring_days d LEFT JOIN entries e ON e.id=d.entry_id ORDER BY d.day"""
    ):
        state = (
            "missed"
            if row["missed"]
            else "done"
            if row["completed"] and not row["deleted_at"]
            else "scheduled"
            if row["day"] > day
            else "pending"
        )
        history[(row["rule_id"], row["day"])] = dict(
            day=row["day"], status=state, entry_id=row["entry_id"]
        )
    series = []
    missed = []
    for rule in c.execute(
        "SELECT * FROM recurring_tasks ORDER BY created DESC,id"
    ).fetchall():
        days = []
        for d in dates_for(rule):
            info = history.get(
                (rule["id"], d), dict(day=d, status="scheduled", entry_id=None)
            )
            days.append(info)
            if info["status"] == "missed":
                missed.append(
                    dict(
                        id=rule["id"] + "-" + d,
                        kind="task",
                        title=title_for(rule),
                        project=rule["project"],
                        due=d,
                        created=d,
                        completed=None,
                        recurrence_day=d,
                    )
                )
        r = dict(rule)
        r["days"] = days
        r["completed_count"] = sum(x["status"] == "done" for x in days)
        r["missed_count"] = sum(x["status"] == "missed" for x in days)
        r["active"] = not rule["stopped_date"] and rule["end_date"] >= day
        series.append(r)
    return series, missed


def guard_entry(c, id, data, fields):
    import momentum as m

    row = c.execute(
        "SELECT day,missed FROM recurring_days WHERE entry_id=?", (id,)
    ).fetchone()
    if not row:
        return
    if ("completed" in fields) and (row["day"] != m.today() or row["missed"]):
        raise ValueError("Прошедший день повторения закрыт")
    if fields.get("kind", "task") != "task" or (
        "due" in fields and fields["due"] != row["day"]
    ):
        raise ValueError("День повторения фиксирован; измени период отдельно")


def guard_trash(c, id):
    if c.execute("SELECT 1 FROM recurring_days WHERE entry_id=?", (id,)).fetchone():
        raise ValueError(
            "Ежедневные отметки не удаляются. Останови повторение в разделе задач."
        )
