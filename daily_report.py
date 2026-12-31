"""One report model shared by desktop, web, and Telegram. No invented statistics."""

from datetime import date, timedelta

QUOTES = [
    "One day or day one.",
    "If I play, I play to win.",
    "Build what you want to become.",
    "The quiet hours count.",
    "Keep the promise you made yourself.",
    "Earn your next chapter.",
    "Work for the life you want.",
    "Discipline over excuses.",
    "I didn't wake up to be fucking average.",
    "Stay hungry. Stay quiet.",
    "No audience needed.",
    "Make the next move count.",
    "The future is earned in silence.",
    "Comfort is not the destination.",
    "Let your work speak.",
    "Bet on your own discipline.",
    "You owe yourself the effort.",
    "Every hour is a decision.",
    "Turn pressure into progress.",
    "Make ordinary days matter.",
    "Keep showing up.",
    "The distance closes with work.",
    "Dream bigger. Work quieter.",
    "Your next chapter starts here.",
    "Win the hour in front of you.",
    "Earn a life you don't escape from.",
    "Focus is a form of freedom.",
    "Make the hard choice today.",
    "Build it before you talk about it.",
    "Get closer, not louder.",
    "A promise is a plan in motion.",
    "No shortcuts to the life you want.",
]


def quote_for(day, offset=0):
    return QUOTES[(date.fromisoformat(day).toordinal() + int(offset)) % len(QUOTES)]


def reward_unlocked(s, day=None):
    """The reward is earned by at least one currently completed real task on this date."""
    d = date.fromisoformat(day or s["today"]).isoformat()
    return d <= s["today"] and any(
        e["kind"] == "task"
        and (e.get("completed") or "")[:10] == d
        and e["created"][:10] <= d
        for e in s["entries"]
    )


def require_reward(s, day=None):
    if not reward_unlocked(s, day):
        raise ValueError("Заверши хотя бы одну задачу, чтобы открыть эдит итогов.")


def build_report(s, day=None):
    today = date.fromisoformat(s["today"])
    target = date.fromisoformat(day or s["today"])
    if target > today:
        raise ValueError("Итоги будущего дня недоступны")
    d = target.isoformat()
    tasks = [
        e
        for e in s["entries"]
        if e["kind"] == "task"
        and e["created"][:10] <= d
        and (not e.get("recurrence_day") or e["recurrence_day"] == d)
    ]
    tasks += [e for e in s.get("recurring_missed", []) if e["due"] == d]
    completed = sorted(
        [e for e in tasks if (e.get("completed") or "")[:10] == d],
        key=lambda e: e["completed"],
    )
    planned = [
        e
        for e in tasks
        if e.get("due")
        and e["due"] <= d
        and (not e.get("completed") or e["completed"][:10] >= d)
    ]
    plan_done = [e for e in planned if (e.get("completed") or "")[:10] == d]
    unfinished = [
        e for e in planned if not e.get("completed") or e["completed"][:10] > d
    ]
    sessions = sorted(
        [x for x in s["sessions"] if x["finished"][:10] == d],
        key=lambda x: x["finished"],
    )
    focus = sum(int(x["seconds"]) for x in sessions)
    captures = [e for e in s["entries"] if e["created"][:10] == d]
    projects = {p["id"]: p for p in s["projects"]}

    def named(id):
        return projects.get(id, {}).get("name", "Личное")

    project_counts = {}
    for e in completed:
        id = e.get("project") or ""
        project_counts[id] = project_counts.get(id, 0) + 1
    distribution = sorted(
        [
            {
                "id": id or "personal",
                "name": named(id),
                "color": projects.get(id, {}).get("color", "#A8BBAB"),
                "count": count,
            }
            for id, count in project_counts.items()
        ],
        key=lambda p: (-p["count"], p["name"]),
    )
    hist = []
    for i in range(6, -1, -1):
        day_i = (target - timedelta(days=i)).isoformat()
        hist.append(
            {
                "date": day_i,
                "count": sum(
                    e["kind"] == "task" and (e.get("completed") or "")[:10] == day_i
                    for e in s["entries"]
                ),
                "seconds": sum(
                    x["seconds"] for x in s["sessions"] if x["finished"][:10] == day_i
                ),
            }
        )
    cumulative = [{"hour": 0, "count": 0}]
    n = 0
    for h in range(24):
        n += sum(int(e["completed"][11:13]) == h for e in completed)
        cumulative.append({"hour": h + 1, "count": n})
    ideas = sum(e["kind"] == "idea" for e in captures)
    notes = sum(e["kind"] == "note" for e in captures)
    if completed and planned and len(plan_done) == len(planned):
        headline = "План выполнен."
        message = "Ты закрыл все задачи, которые были в плане. Сохрани этот темп."
    elif completed:
        headline = "Движение есть."
        n = len(completed)
        word = (
            "задачу"
            if n % 10 == 1 and n % 100 != 11
            else "задачи"
            if 2 <= n % 10 <= 4 and not 12 <= n % 100 <= 14
            else "задач"
        )
        message = f"Ты завершил {n} {word}. Незавершённое осталось в плане, его можно продолжить завтра."
    elif focus:
        headline = "Время вложено."
        message = "Сегодня ты выделил время на концентрированную работу. Завершение задачи — следующий шаг."
    elif captures:
        headline = "Мысли обрели форму."
        message = (
            "Новые записи уже в пространстве. Выбери одну и преврати её в действие."
        )
    else:
        headline = "Начни с малого."
        message = "Пока нет завершённых задач или сессий фокуса. Один осознанный шаг уже меняет день."
    return {
        "date": d,
        "today": s["today"],
        "headline": headline,
        "message": message,
        "quote": quote_for(d, int(s.get("recap_quote_step", 0))),
        "done": len(completed),
        "planned": len(planned),
        "planned_done": len(plan_done),
        "focus_seconds": focus,
        "session_count": len(sessions),
        "captured": len(captures),
        "ideas": ideas,
        "notes": notes,
        "remaining": len(unfinished),
        "completed": [
            {
                "id": e["id"],
                "title": e["title"],
                "project": named(e.get("project")),
                "completed": e["completed"],
            }
            for e in completed
        ],
        "project_totals": distribution,
        "history": hist,
        "timeline": cumulative,
        "reward_unlocked": bool(completed),
        "reward_remaining": max(0, 1 - len(completed)),
        "clips": [x for x in s["media"] if x["theme"] == "recap"] if completed else [],
    }
