"""Explicit reviewed source catalogue. Archive files remain unchanged."""

import json, threading, os
from pathlib import Path

_LOCK = threading.RLock()
_CACHE = {}


def entries(data):
    path = Path(data) / "editorial-selection.json"
    try:
        version = path.stat().st_mtime_ns
    except FileNotFoundError:
        return None
    with _LOCK:
        old = _CACHE.get(path)
        if old and old[0] == version:
            return old[1]
        doc = json.loads(path.read_text())
        rows = doc["approved"]
        _CACHE[path] = (version, rows)
        return rows


def approve_user(data, name):
    path = Path(data) / "editorial-selection.json"
    with _LOCK:
        if not path.exists():
            return
        doc = json.loads(path.read_text())
        doc["approved"].setdefault(
            name,
            {
                "category": "personal",
                "role": "personal",
                "tier": "raw",
                "source_group": name,
            },
        )
        tmp = path.with_suffix(".tmp")
        tmp.write_text(json.dumps(doc, ensure_ascii=False, indent=2))
        os.replace(tmp, path)
        _CACHE.pop(path, None)
