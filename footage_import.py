"""Private offline source import: preserve the supplied file, split into clean silent shots."""

from pathlib import Path
import os, json, re, hashlib, subprocess, tempfile, threading, math, shutil
import editorial_catalog
import motion_quality

LOCK = threading.RLock()
EXTENSIONS = {".mp4", ".mov", ".webm", ".mkv", ".m4v"}
MAX_BYTES = 80 * 1024 * 1024
MAX_DURATION = 180.0
FF = "/opt/homebrew/bin/ffmpeg"
FP = "/opt/homebrew/bin/ffprobe"


def command(args, timeout=60):
    return subprocess.run(args, capture_output=True, check=True, timeout=timeout)


def probe(path):
    return json.loads(
        command(
            [
                FP,
                "-v",
                "error",
                "-protocol_whitelist",
                "file,pipe",
                "-format_whitelist",
                "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                "-show_entries",
                "format=duration:stream=codec_type,width,height",
                "-of",
                "json",
                str(path),
            ],
            15,
        ).stdout
    )


def read_json(p, fallback):
    try:
        return json.loads(p.read_text())
    except FileNotFoundError:
        return fallback


def atomic(p, value):
    temp = p.with_name(p.name + ".import-next")
    temp.write_text(json.dumps(value, ensure_ascii=False, indent=2))
    os.replace(temp, p)


def category_for(name, override):
    if override in {
        "car",
        "roller",
        "fashion",
        "nightlife",
        "city",
        "detail",
        "estate",
        "yacht",
        "aircraft",
        "personal",
    }:
        return override
    n = name.casefold()
    patterns = [
        ("roller", r"roller|rolling|night.?drive|автобан|роллер"),
        ("fashion", r"fashion|streetwear|lookbook|девуш|модел"),
        (
            "car",
            r"\bbmw\b|lamborghini|lambo|ferrari|porsche|supercar|\bcar\b|авто|машин",
        ),
        ("nightlife", r"nightlife|nightclub|party|ночная|клуб"),
        ("city", r"skyline|los.?angeles|dubai|city|город"),
        ("detail", r"rolex|watch|cash|money|часы|деньг"),
        ("yacht", r"yacht|яхт"),
        ("aircraft", r"private.?jet|aircraft|самолет"),
    ]
    for cat, pat in patterns:
        if re.search(pat, n):
            return cat
    return "personal"


def find_intervals(path, duration):
    # Scene detection on video only. Reject nearly entirely black title frames,
    # not dark night scenes with visible detail.
    process = command(
        [
            FF,
            "-threads",
            "1",
            "-hide_banner",
            "-protocol_whitelist",
            "file,pipe",
            "-format_whitelist",
            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
            "-i",
            str(path),
            "-an",
            "-vf",
            "scale=320:-2,blackdetect=d=0.16:pix_th=0.023:pic_th=0.985,select='gt(scene,0.23)',showinfo",
            "-f",
            "null",
            "-",
        ],
        65,
    )
    msg = process.stderr.decode(errors="replace")
    raw = [float(v) for v in re.findall(r"pts_time:([0-9.]+)", msg)]
    black = [
        tuple(map(float, v))
        for v in re.findall(r"black_start:([0-9.]+) black_end:([0-9.]+)", msg)
    ]
    ends = [0.0]
    for v in sorted(set(raw)):
        if v > ends[-1] + 0.24 and v < duration - 0.12:
            ends.append(v)
    ends.append(duration)
    parts = []
    for a, b in zip(ends, ends[1:]):
        if any(min(b, hi) - max(a, lo) > (b - a) * 0.70 for lo, hi in black):
            continue
        lo = a + (0.026 if a > 0 else 0)
        hi = b - (0.026 if b < duration else 0)
        if hi - lo < 0.345:
            continue
        number = max(1, math.ceil((hi - lo) / 5.5))
        for i in range(number):
            x = lo + (hi - lo) * i / number
            y = lo + (hi - lo) * (i + 1) / number
            if y - x >= 0.345:
                parts.append((x, y))
    return parts[:90]


def read_samples(root, path, intervals, stage):
    specs = []
    for seq, (a, b) in enumerate(intervals):
        for j, t in enumerate((a + 0.18 * (b - a), a + 0.72 * (b - a))):
            dest = stage / f"sample-{seq:03}-{j}.png"
            command(
                [
                    FF,
                    "-v",
                    "error",
                    "-y",
                    "-ss",
                    f"{t:.5f}",
                    "-protocol_whitelist",
                    "file,pipe",
                    "-format_whitelist",
                    "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                    "-i",
                    str(path),
                    "-map",
                    "0:v:0",
                    "-frames:v",
                    "1",
                    "-vf",
                    r"scale=if(gt(iw\,1080)\,1080\,iw):-2",
                    str(dest),
                ],
                12,
            )
            if dest.exists():
                specs.append(dest)
    tool = root / "native" / "source-probe"
    if not tool.is_file():
        tool = root / "source-probe"
    if not tool.is_file():
        return {}
    output = command([str(tool), *map(str, specs)], 60).stdout.decode(errors="replace")
    result = {}
    for line in output.splitlines():
        try:
            r = json.loads(line)
            i = int(r["file"].split("-")[1])
            result.setdefault(i, []).append(r)
        except (ValueError, KeyError, IndexError):
            continue
    return result


def outro(samples):
    for sample in samples:
        for t in sample.get("text", []):
            normalized = t["text"].lower().replace(" ", "")
            if "discovermorecreators" in normalized or (
                "tiktok" in normalized and 0.30 < t["x"] < 0.65 and 0.22 < t["y"] < 0.77
            ):
                return True
    return False


def filters_for(samples, w, h, category):
    vf = []
    credits = set()
    # OCR bounding boxes are normalized, so the mask also works with 4K footage.
    marks = []
    for sample in samples:
        txt = sample.get("text", [])
        for mark in txt:
            if "tiktok" not in mark["text"].lower().replace(" ", ""):
                continue
            if not (mark["x"] < 0.30 or mark["x"] > 0.65):
                continue
            left = mark["x"] < 0.45
            candidates = [
                t
                for t in txt
                if t["text"].lstrip().startswith("@")
                and (t["x"] < 0.45) == left
                and abs(t["y"] - mark["y"]) < 0.13
            ]
            credits.update(t["text"] for t in candidates)
            boxes = [mark] + candidates
            x0 = min(t["x"] for t in boxes) - 0.018
            x1 = max(t["x"] + t["w"] for t in boxes) + 0.018
            y0 = min(t["y"] for t in boxes) - (0.065 if h > w else 0.095)
            y1 = max(t["y"] + t["h"] for t in boxes) + 0.012
            marks.append((left, x0, y0, x1, y1))
    for side in (True, False):
        same = [m for m in marks if m[0] == side]
        if not same:
            continue
        x = max(2, int(min(m[1] for m in same) * w))
        y = max(2, int(min(m[2] for m in same) * h))
        ww = min(w - x - 2, int(max(m[3] for m in same) * w) - x)
        hh = min(h - y - 2, int(max(m[4] for m in same) * h) - y)
        if ww > 3 and hh > 3 and ww < w * 0.36 and hh < h * 0.24:
            vf.append(f"delogo=x={x}:y={y}:w={ww}:h={hh}:show=0")
    # Prefer the visible face if portrait. Otherwise keep the car/city center
    # low enough to preserve vehicle framing. Never stretch the source.
    if h > w * 1.35:
        cw = w - w % 2
        ch = int(cw * 9 / 16) // 2 * 2
        centers = []
        for sample in samples:
            faces = sample.get("faces", [])
            if faces:
                f = max(faces, key=lambda v: v["w"] * v["h"])
                centers.append(max(0.16, min(0.84, f["y"] - 0.025)))
        cy = (
            sum(centers) / len(centers)
            if centers
            else (0.58 if category in ("car", "roller", "personal") else 0.52)
        )
        y = max(0, min(h - ch, int((cy * h - ch / 2) / 2) * 2))
        vf.append(f"crop={cw}:{ch}:0:{y}")
    vf.extend(
        [
            "scale=1024:576:force_original_aspect_ratio=increase",
            "crop=1024:576",
            "setsar=1",
            "fps=30",
        ]
    )
    return ",".join(vf), sorted(credits)


def import_video(data, name, category="auto", data_root=None, app_root=None):
    """Atomic visibility: no clip becomes selectable until the complete import is verified."""
    import momentum as m

    data_root = Path(data_root or m.DATA)
    app_root = Path(app_root or m.ROOT)
    suffix = Path(name).suffix.lower()
    if suffix not in EXTENSIONS:
        raise ValueError("Нужен видеофайл MP4, MOV, WebM или MKV")
    if len(data) > MAX_BYTES:
        raise ValueError("Видео больше 80 МБ")
    if not data:
        raise ValueError("Пустой видеофайл")
    digest = hashlib.sha256(data).hexdigest()
    cat = category_for(name, category)
    original_dir = data_root / "footage-originals"
    dest = data_root / "footage"
    original_dir.mkdir(parents=True, exist_ok=True)
    dest.mkdir(parents=True, exist_ok=True)
    label = Path(name).name[:180]
    with LOCK:
        index_path = data_root / "footage-imports.json"
        index = read_json(index_path, {})
        if digest in index:
            old = index[digest]
            if all((dest / n).is_file() for n in old.get("files", [])):
                return {
                    "name": label,
                    "clips": len(old["files"]),
                    "added": 0,
                    "duplicate": True,
                }
        original = original_dir / (digest[:24] + suffix)
        if not original.exists():
            temp = original.with_suffix(".part")
            temp.write_bytes(data)
            os.replace(temp, original)
        try:
            info = probe(original)
            duration = float(info["format"]["duration"])
            vs = [v for v in info["streams"] if v["codec_type"] == "video"]
            if not vs or not math.isfinite(duration) or duration < 0.36:
                raise ValueError("Файл не содержит пригодного видео")
            if duration > MAX_DURATION:
                raise ValueError(
                    "Для тестового импорта выбирай видео до трёх минут. Оригинал сохранён."
                )
            intervals = find_intervals(original, duration)
            if not intervals:
                raise ValueError("Не нашёл пригодные сцены. Оригинал сохранён.")
            with tempfile.TemporaryDirectory(prefix="momentum-source-import-") as td:
                stage = Path(td)
                samples = read_samples(app_root, original, intervals, stage)
                items = []
                for seq, (a, b) in enumerate(intervals):
                    evidence = samples.get(seq, [])
                    if outro(evidence):
                        continue
                    # Probe effective orientation from the actual decoded frame.
                    f = evidence[0] if evidence else {}
                    w0, h0 = int(vs[0]["width"]), int(vs[0]["height"])
                    if (
                        f.get("width", 0)
                        and f.get("height", 0)
                        and (f["height"] > f["width"]) != (h0 > w0)
                    ):
                        w0, h0 = h0, w0
                    vf, credits = filters_for(evidence, w0, h0, cat)
                    output = stage / f"cut-{seq:03}.mp4"
                    command(
                        [
                            FF,
                            "-v",
                            "error",
                            "-y",
                            "-threads",
                            "2",
                            "-ss",
                            f"{a:.6f}",
                            "-protocol_whitelist",
                            "file,pipe",
                            "-format_whitelist",
                            "mov,mp4,m4a,3gp,3g2,mj2,matroska,webm,ogg,mp3,wav,flac,aac,aiff,image2,image2pipe,png_pipe,jpeg_pipe",
                            "-i",
                            str(original),
                            "-map",
                            "0:v:0",
                            "-an",
                            "-t",
                            f"{b - a:.6f}",
                            "-vf",
                            vf,
                            "-c:v",
                            "libx264",
                            "-preset",
                            "veryfast",
                            "-crf",
                            "20",
                            "-pix_fmt",
                            "yuv420p",
                            "-movflags",
                            "+faststart",
                            str(output),
                        ],
                        30,
                    )
                    metadata = probe(output)
                    length = float(metadata["format"]["duration"])
                    if (
                        metadata["streams"]
                        != [{"codec_type": "video", "width": 1024, "height": 576}]
                        or length < 0.325
                    ):
                        continue
                    motion_windows = motion_quality.approved_ranges(output, length)
                    if not motion_windows:
                        continue
                    identifier = hashlib.sha256(output.read_bytes()).hexdigest()[:20]
                    filename = (
                        f"{identifier}-personal-import-{digest[:12]}-{seq:03}.mp4"
                    )
                    items.append(
                        (
                            output,
                            dict(
                                file=filename,
                                category=cat,
                                role=cat,
                                tier="larp",
                                source_group="user-import:" + digest,
                                personal_reference=True,
                                debug_import=True,
                                original_hash=digest,
                                source_filename=label,
                                source_time=[round(a, 4), round(b, 4)],
                                duration=length,
                                motion_windows=motion_windows,
                                source="user-provided local file",
                                author=credits,
                                license="user-provided for personal editing",
                                audio="silent import",
                                camera_fit=False,
                            ),
                        )
                    )
                if not items:
                    raise ValueError(
                        "Не осталось чистых видеосцен с настоящим движением после отбора. Оригинал сохранён."
                    )
                with editorial_catalog._LOCK:
                    records = read_json(data_root / "footage-provenance.json", [])
                    by = {r["file"]: r for r in records}
                    catalog = read_json(
                        data_root / "editorial-selection.json",
                        {"version": 1, "approved": {}},
                    )
                    approved = catalog["approved"]
                    # For a fresh install without a preexisting curated catalog, preserve
                    # existing user-imported files in the pool.
                    if not (data_root / "editorial-selection.json").exists():
                        for p in dest.glob("*.mp4"):
                            approved[p.name] = {
                                "category": "personal",
                                "role": "personal",
                                "tier": "raw",
                                "source_group": p.name,
                            }
                    windows = read_json(data_root / "shot-windows.json", {})
                    names = []
                    added = 0
                    for p, r in items:
                        n = r["file"]
                        names.append(n)
                        if not (dest / n).exists():
                            shutil.copy2(p, dest / n)
                            added += 1
                        by[n] = r
                        approved[n] = {
                            k: r[k]
                            for k in (
                                "category",
                                "role",
                                "tier",
                                "source_group",
                                "personal_reference",
                                "debug_import",
                            )
                        }
                        windows[n] = r["motion_windows"]
                    atomic(data_root / "footage-provenance.json", list(by.values()))
                    atomic(data_root / "shot-windows.json", windows)
                    catalog["archive_count"] = max(
                        0, len(list(dest.glob("*.mp4"))) - len(approved)
                    )
                    atomic(data_root / "editorial-selection.json", catalog)
                    editorial_catalog._CACHE.pop(
                        data_root / "editorial-selection.json", None
                    )
                    index[digest] = {
                        "original": original.name,
                        "name": label,
                        "files": names,
                        "category": cat,
                    }
                    atomic(index_path, index)
                return {
                    "name": label,
                    "clips": len(names),
                    "added": added,
                    "duplicate": False,
                }
        except subprocess.TimeoutExpired:
            raise ValueError(
                "Нарезка заняла слишком долго. Оригинал сохранён, попробуй более короткое видео."
            )
        except subprocess.CalledProcessError:
            raise ValueError(
                "Не удалось декодировать или нарезать видео. Оригинал сохранён."
            )
