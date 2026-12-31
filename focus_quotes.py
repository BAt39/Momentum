"""One restrained original English line per motivational edit."""

from pathlib import Path
import json
import subprocess

# The first line is the owner's own wording; the others are original short lines
# about discipline/aspiration, not claims about the owner's results or balances.
QUOTES = (
    ("home", "One day it will be my home."),
    ("view", "Earn the view."),
    ("work", "The work comes before the view."),
    ("quiet", "Build it in the quiet hours."),
    ("next", "Make the next hour count."),
    ("promise", "Keep the promise you made yourself."),
    ("distance", "Discipline travels further than luck."),
    ("city", "The city is ahead. The work is here."),
    ("nobody", "Show up when nobody is watching."),
    ("move", "A dream needs a direction and a routine."),
    ("proof", "Turn your plans into proof."),
    ("today", "Do something today that moves you closer."),
    ("road", "Take the long road on purpose."),
    ("future", "Work like your future matters."),
    ("late", "No applause required."),
    ("quietwins", "Win the hour before you chase the year."),
    ("standards", "Your standards are what you repeat."),
    ("pace", "Quiet progress still changes everything."),
    ("across", "The ocean is not the distance. The work is."),
    ("finish", "Finish what yesterday started."),
    ("build", "Build a life you want to wake up in."),
)
IDS = {i for i, _ in QUOTES}


def history(raw):
    try:
        v = json.loads(raw)
    except (ValueError, TypeError):
        return []
    return (
        [x for x in v if isinstance(x, str) and x in IDS][-20:]
        if isinstance(v, list)
        else []
    )


def choose(previous, rng):
    # Avoid all recently used lines if possible, otherwise never the immediately
    # preceding line. History advances on successful video commit only.
    old = history(previous) if isinstance(previous, str) else list(previous)[-20:]
    candidates = [q for q in QUOTES if q[0] not in old]
    if not candidates:
        candidates = [q for q in QUOTES if not old or q[0] != old[-1]]
    return rng.choice(candidates)


def next_history(raw, quote_id):
    return json.dumps((history(raw) + [quote_id])[-20:], ensure_ascii=False)


def render_caption(root, text, output):
    exe = Path(root).resolve() / "focus-caption"
    if not exe.is_file():
        raise ValueError(
            "Локальный редактор текста для мотивационного видео недоступен."
        )
    subprocess.run(
        [str(exe), text, str(output)], check=True, timeout=12, capture_output=True
    )
    data = Path(output).read_bytes()
    if (
        len(data) < 24
        or data[:8] != b"\x89PNG\r\n\x1a\n"
        or int.from_bytes(data[16:20], "big") != 1024
        or int.from_bytes(data[20:24], "big") != 576
    ):
        raise ValueError("Не удалось создать текст для мотивационного видео.")
