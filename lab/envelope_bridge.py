"""Opt-in local Blood helper; there is no network or dynamic executable discovery."""
from pathlib import Path
import math
import os
import struct
import subprocess

_BINARY = Path(__file__).resolve().parent / "bin" / "envelopes"
_MAX_BYTES = 12_000 * 480 * 2
_HOP_BYTES = 240 * 2


def decode_envelopes(raw):
    if len(raw) > _MAX_BYTES or len(raw) % 2:
        raise ValueError("Invalid signed 16-bit PCM size")
    output = subprocess.check_output(
        [str(_BINARY)], input=raw, timeout=15, stderr=subprocess.PIPE,
        env={"PATH": "/usr/bin:/bin", "LC_ALL": "C"},
    )
    if len(output) != (len(raw) // _HOP_BYTES) * 24:
        raise ValueError("Invalid envelope response length")
    bass, wide, onset = [], [], []
    for a, b, c in struct.iter_unpack("<ddd", output):
        if not all(math.isfinite(x) and x >= 0 for x in (a, b, c)):
            raise ValueError("Invalid envelope value")
        bass.append(a)
        wide.append(b)
        onset.append(c)
    return bass, wide, onset


def try_envelopes(raw):
    if os.environ.get("MOMENTUM_LAB_BLOOD") != "1":
        return None
    if not _BINARY.is_file() or _BINARY.is_symlink():
        return None
    try:
        return decode_envelopes(raw)
    except (OSError, ValueError, subprocess.SubprocessError):
        return None
