#!/usr/bin/env python3
"""Inspect a file/directory and prepare cached preview assets for Gokko Quick Look."""

import argparse
import datetime
import hashlib
import json
import mimetypes
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import zipfile
from pathlib import Path

CACHE_ROOT = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "macshell" / "quicklook"

IMAGE_EXTS = {
    "png", "jpg", "jpeg", "webp", "gif", "bmp", "ico", "svg", "avif", "tif", "tiff", "heic", "heif"
}
ANIMATED_EXTS = {"gif"}
VIDEO_EXTS = {"mp4", "mkv", "webm", "mov", "avi", "m4v", "flv", "wmv", "ts", "mts"}
AUDIO_EXTS = {"mp3", "flac", "ogg", "oga", "opus", "wav", "m4a", "aac", "wma", "alac"}
ARCHIVE_EXTS = {"zip", "jar", "apk", "whl", "tar", "gz", "tgz", "xz", "txz", "bz2", "tbz2", "zst"}
TEXT_EXTS = {
    "txt", "md", "markdown", "json", "jsonc", "jsonl", "yaml", "yml", "toml", "ini", "conf", "cfg",
    "kdl", "lua", "py", "js", "mjs", "cjs", "ts", "tsx", "jsx", "qml", "qs", "rs", "go", "c", "h",
    "cpp", "hpp", "cc", "java", "kt", "kts", "swift", "rb", "php", "sh", "bash", "zsh", "fish",
    "sql", "css", "scss", "html", "htm", "xml", "svg", "csv", "tsv", "env", "gitignore", "dockerfile",
    "log", "service", "timer", "desktop", "nix", "frag", "vert", "glsl"
}


def human_size(n: int) -> str:
    if n < 1024:
        return f"{n} B"
    val = float(n)
    for unit in ("KB", "MB", "GB", "TB"):
        val /= 1024.0
        if val < 1024.0 or unit == "TB":
            return f"{val:.1f} {unit}" if val < 100 else f"{val:.0f} {unit}"
    return f"{n} B"


def fmt_duration(sec: float) -> str:
    if sec <= 0:
        return "0:00"
    total = int(round(sec))
    h, rem = divmod(total, 3600)
    m, s = divmod(rem, 60)
    if h > 0:
        return f"{h}:{m:02d}:{s:02d}"
    return f"{m}:{s:02d}"


def cache_dir_for(path: str, mtime_ns: int, size: int) -> Path:
    key = hashlib.sha1(f"{path}|{mtime_ns}|{size}".encode("utf-8", "replace")).hexdigest()[:20]
    d = CACHE_ROOT / key
    d.mkdir(parents=True, exist_ok=True)
    return d


def run_quiet(cmd: list[str], timeout: float = 5.0) -> str:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
        if res.returncode == 0:
            return res.stdout.strip()
    except Exception:
        pass
    return ""


def probe_mime(path: str, ext: str) -> str:
    guess, _ = mimetypes.guess_type(path)
    if guess:
        return guess
    if ext in TEXT_EXTS:
        return "text/plain"
    if shutil.which("file"):
        out = run_quiet(["file", "--mime-type", "-b", path], timeout=2.0)
        if out:
            return out.split(";")[0].strip()
    return "application/octet-stream"


def probe_media(path: str) -> dict:
    info = {}
    if not shutil.which("ffprobe"):
        return info
    out = run_quiet([
        "ffprobe", "-v", "error",
        "-show_entries", "format=duration:stream=codec_type,codec_name,width,height",
        "-of", "json", path
    ], timeout=4.0)
    if not out:
        return info
    try:
        data = json.loads(out)
        fmt = data.get("format") or {}
        if fmt.get("duration"):
            info["duration"] = float(fmt["duration"])
        for st in data.get("streams") or []:
            if st.get("codec_type") == "video" and st.get("width") and st.get("height"):
                info["width"] = int(st["width"])
                info["height"] = int(st["height"])
                if st.get("codec_name"):
                    info["codec"] = str(st["codec_name"])
                break
            if st.get("codec_type") == "audio" and "codec" not in info and st.get("codec_name"):
                info["codec"] = str(st["codec_name"])
    except Exception:
        pass
    return info


def probe_image_size(path: str) -> tuple[int, int]:
    try:
        with open(path, "rb") as f:
            head = f.read(32)
        if head[:8] == b"\x89PNG\r\n\x1a\n" and len(head) >= 24:
            return int.from_bytes(head[16:20], "big"), int.from_bytes(head[20:24], "big")
        if head[:6] in (b"GIF87a", b"GIF89a") and len(head) >= 10:
            return int.from_bytes(head[6:8], "little"), int.from_bytes(head[8:10], "little")
        if head[:2] == b"\xff\xd8":
            with open(path, "rb") as f:
                f.read(2)
                while True:
                    b = f.read(1)
                    while b == b"\xff":
                        b = f.read(1)
                    if not b:
                        break
                    marker = b[0]
                    if marker in (0xD8, 0xD9, 0x01) or (0xD0 <= marker <= 0xD7):
                        continue
                    if marker in (0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF):
                        seg = f.read(7)
                        if len(seg) == 7:
                            return int.from_bytes(seg[5:7], "big"), int.from_bytes(seg[3:5], "big")
                        break
                    seg_len_b = f.read(2)
                    if len(seg_len_b) < 2:
                        break
                    seg_len = int.from_bytes(seg_len_b, "big")
                    if seg_len < 2:
                        break
                    f.seek(seg_len - 2, os.SEEK_CUR)
    except Exception:
        pass
    if shutil.which("magick"):
        out = run_quiet(["magick", "identify", "-format", "%w %h", f"{path}[0]"], timeout=3.0)
        parts = out.split()
        if len(parts) >= 2 and parts[0].isdigit() and parts[1].isdigit():
            return int(parts[0]), int(parts[1])
    m = probe_media(path)
    return int(m.get("width", 0)), int(m.get("height", 0))


def pdf_page_count(path: str) -> int:
    if not shutil.which("pdfinfo"):
        return 1
    out = run_quiet(["pdfinfo", path], timeout=3.0)
    for line in out.splitlines():
        if line.startswith("Pages:"):
            val = line.split(":", 1)[1].strip()
            if val.isdigit():
                return max(1, int(val))
    return 1


def render_pdf_page(path: str, cdir: Path, page: int) -> str:
    if not shutil.which("pdftoppm"):
        return ""
    prefix = cdir / f"page-{page}"
    target = cdir / f"page-{page}.png"
    if target.is_file() and target.stat().st_size > 0:
        return str(target)
    try:
        subprocess.run(
            ["pdftoppm", "-png", "-r", "150", "-f", str(page), "-l", str(page), "-singlefile", path, str(prefix)],
            capture_output=True,
            timeout=10.0,
            check=False,
        )
    except Exception:
        return ""
    return str(target) if target.is_file() else ""


def extract_audio_art(path: str, cdir: Path) -> str:
    if not shutil.which("ffmpeg"):
        return ""
    target = cdir / "cover.jpg"
    if target.is_file() and target.stat().st_size > 0:
        return str(target)
    marker = cdir / "cover.none"
    if marker.exists():
        return ""
    try:
        res = subprocess.run(
            ["ffmpeg", "-y", "-v", "error", "-i", path, "-an", "-vcodec", "mjpeg", "-frames:v", "1", str(target)],
            capture_output=True,
            timeout=4.0,
            check=False,
        )
        if res.returncode == 0 and target.is_file() and target.stat().st_size > 0:
            return str(target)
    except Exception:
        pass
    try:
        marker.touch()
    except Exception:
        pass
    return ""


def read_text_preview(path: str, max_bytes: int, ext: str) -> tuple[str, int, bool]:
    with open(path, "rb") as f:
        raw = f.read(max_bytes + 1)
    truncated = len(raw) > max_bytes
    if truncated:
        raw = raw[:max_bytes]
    if b"\x00" in raw:
        return "", 0, False
    text = raw.decode("utf-8", errors="replace")
    if ext == "json" and not truncated and len(text) < 80000:
        try:
            parsed = json.loads(text)
            text = json.dumps(parsed, indent=2, ensure_ascii=False)
        except Exception:
            pass
    lines = text.splitlines()
    return text, len(lines), truncated


def list_archive(path: str) -> tuple[list[dict], int]:
    entries = []
    total = 0
    lower = path.lower()
    try:
        if lower.endswith((".zip", ".jar", ".apk", ".whl")):
            with zipfile.ZipFile(path, "r") as zf:
                infos = zf.infolist()
                total = len(infos)
                for inf in infos[:80]:
                    entries.append({
                        "name": inf.filename,
                        "isDir": inf.is_dir(),
                        "sizeDisplay": "" if inf.is_dir() else human_size(inf.file_size),
                        "path": "",
                    })
        elif tarfile.is_tarfile(path):
            with tarfile.open(path, "r:*") as tf:
                members = tf.getmembers()
                total = len(members)
                for m in members[:80]:
                    entries.append({
                        "name": m.name,
                        "isDir": m.isdir(),
                        "sizeDisplay": "" if m.isdir() else human_size(m.size),
                        "path": "",
                    })
    except Exception:
        pass
    return entries, total


def list_directory(path: str) -> tuple[list[dict], int]:
    rows = []
    try:
        with os.scandir(path) as it:
            for e in it:
                if e.name.startswith("."):
                    continue
                is_dir = e.is_dir(follow_symlinks=False)
                size_disp = ""
                if not is_dir:
                    try:
                        size_disp = human_size(e.stat(follow_symlinks=False).st_size)
                    except Exception:
                        pass
                rows.append({
                    "name": e.name,
                    "isDir": is_dir,
                    "sizeDisplay": size_disp,
                    "path": e.path,
                })
    except Exception:
        return [], 0
    rows.sort(key=lambda r: (0 if r["isDir"] else 1, r["name"].lower()))
    return rows[:100], len(rows)


def sibling_files(path: Path) -> tuple[list[str], int]:
    parent = path.parent
    if not parent.is_dir():
        return [str(path)], 0
    items = []
    try:
        with os.scandir(parent) as it:
            for e in it:
                if e.name.startswith("."):
                    continue
                if e.is_file(follow_symlinks=True):
                    items.append(e.path)
    except Exception:
        return [str(path)], 0
    items.sort(key=lambda p: os.path.basename(p).lower())
    target = str(path)
    if target not in items:
        items.insert(0, target)
    items = items[:300]
    try:
        idx = items.index(target)
    except ValueError:
        idx = 0
    return items, idx


def inspect_path(raw_path: str, page: int, max_bytes: int, include_siblings: bool) -> dict:
    p = Path(os.path.expanduser(raw_path))
    try:
        resolved = p.resolve(strict=True)
    except Exception:
        return {"ok": False, "error": f"Path not found: {raw_path}", "path": raw_path, "name": p.name or raw_path}

    path_str = str(resolved)
    st = resolved.stat()
    perms = stat.filemode(st.st_mode)
    mtime = datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M")
    ext = resolved.suffix.lstrip(".").lower()

    out = {
        "ok": True,
        "path": path_str,
        "name": resolved.name or path_str,
        "parent": str(resolved.parent),
        "ext": ext,
        "sizeBytes": st.st_size,
        "sizeDisplay": human_size(st.st_size),
        "mtime": mtime,
        "perms": perms,
        "mime": "inode/directory" if resolved.is_dir() else probe_mime(path_str, ext),
        "kind": "binary",
        "width": 0,
        "height": 0,
        "animated": False,
        "duration": 0,
        "durationDisplay": "",
        "codec": "",
        "pageCount": 1,
        "page": 1,
        "pageImage": "",
        "albumArt": "",
        "textContent": "",
        "lineCount": 0,
        "truncated": False,
        "entries": [],
        "totalEntries": 0,
    }

    if include_siblings:
        sibs, idx = sibling_files(resolved)
        out["siblings"] = sibs
        out["siblingIndex"] = idx

    if resolved.is_dir():
        entries, total = list_directory(path_str)
        out["kind"] = "dir"
        out["entries"] = entries
        out["totalEntries"] = total
        out["sizeDisplay"] = f"{total} item" if total == 1 else f"{total} items"
        return out

    mime = out["mime"]
    cdir = cache_dir_for(path_str, st.st_mtime_ns, st.st_size)

    if ext in IMAGE_EXTS or (mime.startswith("image/") and ext != "svg"):
        if ext == "svg":
            # SVG can render directly as Image in Qt, or inspect text
            w, h = probe_image_size(path_str)
            out.update({"kind": "image", "width": w, "height": h, "animated": False})
            return out
        w, h = probe_image_size(path_str)
        out.update({
            "kind": "image",
            "width": w,
            "height": h,
            "animated": ext in ANIMATED_EXTS,
        })
        return out

    if ext == "pdf" or mime == "application/pdf":
        pages = pdf_page_count(path_str)
        cur = max(1, min(page, pages))
        img = render_pdf_page(path_str, cdir, cur)
        if cur + 1 <= pages:
            render_pdf_page(path_str, cdir, cur + 1)
        out.update({
            "kind": "pdf",
            "pageCount": pages,
            "page": cur,
            "pageImage": img,
        })
        return out

    if ext in VIDEO_EXTS or mime.startswith("video/"):
        m = probe_media(path_str)
        dur = float(m.get("duration", 0))
        out.update({
            "kind": "video",
            "width": int(m.get("width", 0)),
            "height": int(m.get("height", 0)),
            "duration": dur,
            "durationDisplay": fmt_duration(dur),
            "codec": str(m.get("codec", "")),
        })
        return out

    if ext in AUDIO_EXTS or mime.startswith("audio/"):
        m = probe_media(path_str)
        dur = float(m.get("duration", 0))
        art = extract_audio_art(path_str, cdir)
        out.update({
            "kind": "audio",
            "duration": dur,
            "durationDisplay": fmt_duration(dur),
            "codec": str(m.get("codec", "")),
            "albumArt": art,
        })
        return out

    if ext in ARCHIVE_EXTS or mime in ("application/zip", "application/x-tar", "application/gzip", "application/x-xz", "application/x-bzip2"):
        entries, total = list_archive(path_str)
        if total > 0 or ext in ("zip", "tar", "tgz", "txz"):
            out.update({"kind": "archive", "entries": entries, "totalEntries": total})
            return out

    if ext in TEXT_EXTS or mime.startswith("text/") or mime in ("application/json", "application/xml", "application/javascript", "application/x-shellscript", "inode/x-empty"):
        txt, lines, trunc = read_text_preview(path_str, max_bytes, ext)
        if txt != "" or st.st_size == 0:
            out.update({
                "kind": "text",
                "textContent": txt,
                "lineCount": lines,
                "truncated": trunc,
            })
            return out

    # Fallback: try reading small non-binary files as text
    if st.st_size <= max_bytes:
        txt, lines, trunc = read_text_preview(path_str, max_bytes, ext)
        if txt != "":
            out.update({
                "kind": "text",
                "textContent": txt,
                "lineCount": lines,
                "truncated": trunc,
            })
            return out

    return out


def main() -> int:
    parser = argparse.ArgumentParser(description="Inspect path for Gokko Quick Look")
    parser.add_argument("path", help="File or directory path")
    parser.add_argument("--page", type=int, default=1, help="PDF page number (1-based)")
    parser.add_argument("--max-bytes", type=int, default=65536, help="Max text bytes to read")
    parser.add_argument("--siblings", action="store_true", help="Include sibling file list")
    args = parser.parse_args()

    res = inspect_path(args.path, args.page, args.max_bytes, args.siblings)
    print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
