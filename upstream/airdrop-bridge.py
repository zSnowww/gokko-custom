#!/usr/bin/env python3
"""Zero-dependency bridge between Gokko Bar and official `localsend-cli`.

Drives `localsend-cli` inside a pseudo-terminal using only Python stdlib so it
needs no external packages (such as pyte), while preserving full v2.2 protocol
compatibility (TLS, checksums, chunked streams, pairing).

Usage:
  airdrop-bridge.py receive --output DIR [--alias NAME] [--port PORT]
  airdrop-bridge.py send --target IP [--alias NAME] FILE [FILE ...]
"""
import argparse
import ctypes
import fcntl
import json
import os
import pty
import re
import select
import shutil
import signal
import socket
import struct
import sys
import termios
import time
from pathlib import Path

PTY_COLS = 220
PTY_ROWS = 48

ENTER_ALT = b"\x1b[?1049h"
LEAVE_ALT = b"\x1b[?1049l"

TOKEN_RE = re.compile(
    rb"\x1b\[[0-9;?]*[a-zA-Z]"
    rb"|\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)"
    rb"|\x1b."
    rb"|\r\n|\r|\n"
    rb"|[^\x1b\r\n]+"
)
CSI_RE = re.compile(rb"^\x1b\[([0-9;?]*)([a-zA-Z])$")
ERASE_LINE_RE = re.compile(rb"^\x1b\[[0-9]*K$")

DEVICE_ROW_RE = re.compile(r"^\s*\[(\d+|-)\]\s+(.*?)\s+\(([^()]+)\)\s*$")
DISCOVERY_RE = re.compile(r"^D \[(\d+|-)\]\s+(.+?)\s+\(([^()]+)\)$")
FILES_HEADER_RE = re.compile(r"^ {2}Files \((\d+), ([^)]+)\):$")
FILE_ITEM_RE = re.compile(r"^ {4}(.+) \(([^()]+)\)$")
FILE_MORE_RE = re.compile(r"^ {4}\.\.\. and (\d+) more$")
ACCEPT_PROMPT_RE = re.compile(r"^ {2}Accept\? Y/N")
MESSAGE_START_RE = re.compile(r"^R (.+): Message received$")
RECEIVED_SUMMARY_RE = re.compile(
    r"^R (.+): Received (\d+) files?\s*\(([^,]+), took ([^)]+)\)(?:, (\d+) failed)?$"
)
ABORTED_RE = re.compile(r"^R (.+): Aborted by sender$")
CANCELLED_MIDWAY_RE = re.compile(
    r"^R (.+): Cancelled by sender \((\d+) of (\d+) files? received\)$"
)
CANCELLED_LOCAL_RE = re.compile(
    r"^R (.+): cancelled \((\d+) of (\d+) files? received\)$"
)
SEND_DONE_RE = re.compile(r"^S (.+): Sent (\d+) files?\s*\(([^,]+), took ([^)]+)\)$")
SEND_ERROR_RE = re.compile(
    r"^S (.+): (No dialable address|Cancelled.*|Declined|"
    r"PIN required.*|Blocked by another session|Too many requests|"
    r"Request failed.*|Failed to upload.*|receiver accepted \d+ of \d+ files|"
    r"all files were declined)$"
)
SEND_GENERIC_ERROR_RE = re.compile(
    r"^S (No device on \[\d\]|A send is already in progress|No files selected|"
    r"Skipping unreadable file:.*)$"
)


def emit(event, **fields):
    payload = {"event": event}
    payload.update({k: v for k, v in fields.items() if v is not None})
    sys.stdout.write(json.dumps(payload) + "\n")
    sys.stdout.flush()


def find_binary():
    which = shutil.which("localsend-cli")
    if which:
        return which
    home = os.path.expanduser("~/.local/bin/localsend-cli")
    if os.path.isfile(home) and os.access(home, os.X_OK):
        return home
    return None


def default_alias():
    prefs = Path.home() / ".local" / "share" / "org.localsend.localsend_app" / "shared_preferences.json"
    try:
        if prefs.exists():
            data = json.loads(prefs.read_text(encoding="utf-8"))
            alias = data.get("flutter.ls_alias")
            if isinstance(alias, str) and alias.strip():
                return alias.strip()
    except Exception:
        pass
    return socket.gethostname()


def approx_bytes(display):
    m = re.match(r"^([\d.]+)\s*([A-Za-z]+)$", (display or "").strip())
    if not m:
        return 0
    value = float(m.group(1))
    mult = {"B": 1, "KB": 1000, "MB": 1000**2, "GB": 1000**3, "TB": 1000**4}
    return int(value * mult.get(m.group(2).upper(), 1))


class PtyChild:
    def __init__(self, argv):
        self.pid, self.master_fd = pty.fork()
        if self.pid == 0:
            env = os.environ.copy()
            env["TERM"] = "xterm-256color"
            try:
                os.execvpe(argv[0], argv, env)
            except OSError as exc:
                sys.stderr.write(f"exec failed: {exc}\n")
            os._exit(127)
        winsize = struct.pack("HHHH", PTY_ROWS, PTY_COLS, 0, 0)
        try:
            fcntl.ioctl(self.master_fd, termios.TIOCSWINSZ, winsize)
        except OSError:
            pass

    def write(self, data: bytes):
        try:
            os.write(self.master_fd, data)
        except OSError:
            pass

    def read(self, n=65536):
        try:
            return os.read(self.master_fd, n)
        except OSError:
            return b""

    def poll(self):
        try:
            pid, status = os.waitpid(self.pid, os.WNOHANG)
        except ChildProcessError:
            return 0
        if pid == 0:
            return None
        if os.WIFEXITED(status):
            return os.WEXITSTATUS(status)
        return 1

    def terminate(self):
        try:
            os.kill(self.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass


class VtScreen:
    """Minimal VT100 grid buffer in stdlib for ratatui alt-screen lists."""

    def __init__(self, cols=PTY_COLS, rows=PTY_ROWS):
        self.cols = cols
        self.rows = rows
        self.grid = [[" "] * cols for _ in range(rows)]
        self.r = 0
        self.c = 0
        self._tail = b""

    def feed(self, data: bytes):
        chunk = self._tail + data
        self._tail = b""
        pos, n = 0, len(chunk)
        while pos < n:
            m = TOKEN_RE.match(chunk, pos)
            if not m:
                break
            tok = m.group(0)
            pos = m.end()
            self._handle(tok)
        self._tail = chunk[pos:]

    def _handle(self, tok: bytes):
        if tok == b"\r\n":
            self.c = 0
            self.r = min(self.rows - 1, self.r + 1)
        elif tok == b"\n":
            self.r = min(self.rows - 1, self.r + 1)
        elif tok == b"\r":
            self.c = 0
        elif tok.startswith(b"\x1b"):
            cm = CSI_RE.match(tok)
            if not cm:
                return
            params_raw, cmd = cm.group(1), cm.group(2)
            if params_raw.startswith(b"?"):
                return
            nums = []
            for p in params_raw.decode("ascii", "ignore").split(";"):
                nums.append(int(p) if p.isdigit() else 0)
            if cmd in (b"H", b"f"):
                row = (nums[0] if len(nums) >= 1 and nums[0] > 0 else 1) - 1
                col = (nums[1] if len(nums) >= 2 and nums[1] > 0 else 1) - 1
                self.r = max(0, min(self.rows - 1, row))
                self.c = max(0, min(self.cols - 1, col))
            elif cmd == b"G":
                col = (nums[0] if nums and nums[0] > 0 else 1) - 1
                self.c = max(0, min(self.cols - 1, col))
            elif cmd == b"A":
                self.r = max(0, self.r - (nums[0] or 1))
            elif cmd == b"B":
                self.r = min(self.rows - 1, self.r + (nums[0] or 1))
            elif cmd == b"C":
                self.c = min(self.cols - 1, self.c + (nums[0] or 1))
            elif cmd == b"D":
                self.c = max(0, self.c - (nums[0] or 1))
            elif cmd == b"J":
                mode = nums[0] if nums else 0
                if mode == 2:
                    self.grid = [[" "] * self.cols for _ in range(self.rows)]
                elif mode == 0:
                    for x in range(self.c, self.cols):
                        self.grid[self.r][x] = " "
                    for y in range(self.r + 1, self.rows):
                        self.grid[y] = [" "] * self.cols
            elif cmd == b"K":
                mode = nums[0] if nums else 0
                if mode == 2:
                    self.grid[self.r] = [" "] * self.cols
                elif mode == 1:
                    for x in range(0, min(self.cols, self.c + 1)):
                        self.grid[self.r][x] = " "
                else:
                    for x in range(self.c, self.cols):
                        self.grid[self.r][x] = " "
        else:
            for ch in tok.decode("utf-8", "replace"):
                if 0 <= self.r < self.rows and 0 <= self.c < self.cols:
                    self.grid[self.r][self.c] = ch
                    self.c += 1

    def device_rows(self):
        rows = []
        for row_chars in self.grid:
            line = "".join(row_chars).strip(" │─┌┐└┘├┤")
            m = DEVICE_ROW_RE.match(line)
            if not m:
                continue
            slot, alias, hosts = m.groups()
            if hosts.strip().lower() == "offline":
                continue
            rows.append({
                "slot": slot,
                "alias": alias.strip(),
                "hosts": [h.strip() for h in hosts.split(",") if h.strip()],
            })
        return rows


class ReceiveEventParser:
    def __init__(self, output_dir="~/Downloads"):
        self._mode = "idle"
        self._incoming = None
        self._message = None
        self._message_at = 0.0
        self._seen_ready = False
        self._output_dir = os.path.expanduser(output_dir)
        self._last_incoming_files = []

    def feed_line(self, line):
        if self._mode == "incoming_files":
            self._feed_incoming(line)
        elif self._mode == "message":
            self._feed_message(line)
        else:
            self._feed_idle(line)

    def flush_message(self):
        if self._mode == "message" and self._message is not None:
            msg = self._message
            self._mode = "idle"
            self._message = None
            while msg["lines"] and msg["lines"][-1] == "":
                msg["lines"].pop()
            emit("text", sender=msg["sender"], text="\n".join(msg["lines"]))

    def maybe_flush_message(self, idle_secs=0.14):
        if self._mode == "message" and self._message is not None:
            if (time.monotonic() - self._message_at) >= idle_secs:
                self.flush_message()

    def flush(self):
        self.flush_message()
        self._mode = "idle"
        self._message = None
        self._incoming = None

    def _feed_idle(self, line):
        if not self._seen_ready and line == "Ready to accept requests.":
            self._seen_ready = True
            emit("ready")
            return

        m = DISCOVERY_RE.match(line)
        if m:
            slot, alias, host = m.groups()
            emit("device", alias=alias.strip(), ip=host.strip(), port=53317, slot=slot)
            return

        m = MESSAGE_START_RE.match(line)
        if m:
            self._mode = "message"
            self._message = {"sender": m.group(1), "lines": []}
            self._message_at = time.monotonic()
            return

        if line.startswith("R ") and ": " not in line[2:]:
            self._incoming = {"sender": line[2:], "files": [], "stage": "files_header"}
            self._mode = "incoming_files"
            return

        self._feed_known_single_line(line)

    def _feed_incoming(self, line):
        inc = self._incoming
        if inc["stage"] == "files_header":
            if line.strip() == "":
                return
            m = FILES_HEADER_RE.match(line)
            if m:
                inc["count"] = int(m.group(1))
                inc["total_display"] = m.group(2)
                inc["stage"] = "file_items"
                return
            self._mode = "idle"
            self._incoming = None
            self._feed_known_single_line(f"R {inc['sender']}")
            self._feed_idle(line)
            return
        if inc["stage"] == "file_items":
            m = FILE_ITEM_RE.match(line)
            if m:
                name, size_display = m.groups()
                inc["files"].append({
                    "name": name,
                    "size": approx_bytes(size_display),
                    "sizeDisplay": size_display,
                })
                self._last_incoming_files = [f["name"] for f in inc["files"]]
                return
            if FILE_MORE_RE.match(line):
                return
            if line.strip() == "":
                inc["stage"] = "accept_prompt"
                return
            self._mode = "idle"
            self._incoming = None
            self._feed_idle(line)
            return
        if inc["stage"] == "accept_prompt":
            if ACCEPT_PROMPT_RE.match(line):
                self._last_incoming_files = [f["name"] for f in inc["files"]]
                emit(
                    "incoming",
                    sender=inc["sender"],
                    files=inc["files"],
                    fileCount=inc["count"],
                    totalSizeDisplay=inc.get("total_display"),
                )
                self._mode = "idle"
                self._incoming = None
                return
            self._mode = "idle"
            self._incoming = None
            self._feed_idle(line)

    def _feed_message(self, line):
        if line.startswith("  "):
            self._message["lines"].append(line[2:])
            self._message_at = time.monotonic()
            return
        if line == "":
            self._message["lines"].append("")
            self._message_at = time.monotonic()
            return
        self.flush_message()
        self._feed_idle(line)

    def _resolve_saved_paths(self, expected_count):
        paths = []
        if os.path.isdir(self._output_dir):
            for name in self._last_incoming_files:
                cand = os.path.join(self._output_dir, name)
                if os.path.exists(cand) and cand not in paths:
                    paths.append(cand)
            if not paths:
                cutoff = time.time() - 45.0
                recent = []
                try:
                    for entry in os.scandir(self._output_dir):
                        st = entry.stat()
                        ts = max(st.st_ctime, st.st_mtime)
                        if ts >= cutoff and not entry.name.startswith("."):
                            recent.append((ts, entry.path))
                    recent.sort(key=lambda x: x[0], reverse=True)
                    limit = max(1, int(expected_count or 1))
                    paths = [p for _, p in recent[:limit]]
                except Exception:
                    pass
        self._last_incoming_files = []
        return paths

    def _feed_known_single_line(self, line):
        m = RECEIVED_SUMMARY_RE.match(line)
        if m:
            sender, count, size_display, duration, failed = m.groups()
            cnt = int(count)
            paths = self._resolve_saved_paths(cnt)
            emit(
                "saved",
                sender=sender,
                fileCount=cnt,
                failedCount=int(failed) if failed else 0,
                sizeDisplay=size_display,
                duration=duration,
                outputDir=self._output_dir,
                paths=paths,
                names=[os.path.basename(p) for p in paths],
                summary=line[2:],
            )
            return
        m = ABORTED_RE.match(line)
        if m:
            emit("cancelled", sender=m.group(1), reason="aborted_by_sender")
            return
        m = CANCELLED_MIDWAY_RE.match(line) or CANCELLED_LOCAL_RE.match(line)
        if m:
            sender, received, total = m.groups()
            emit("cancelled", sender=sender, receivedCount=int(received), totalCount=int(total))
            return
        if line.strip():
            emit("log", message=line)


class SendEventParser:
    def feed_line(self, line):
        m = SEND_DONE_RE.match(line)
        if m:
            sender, count, size_display, duration = m.groups()
            emit("done", sender=sender, fileCount=int(count), sizeDisplay=size_display, duration=duration)
            return True
        m = SEND_ERROR_RE.match(line) or SEND_GENERIC_ERROR_RE.match(line)
        if m:
            emit("error", message=line[2:] if line.startswith("S ") else line)
            return True
        if line.strip():
            emit("log", message=line)
        return False


class NormalModeFeeder:
    def __init__(self, on_line):
        self._on_line = on_line
        self._buf = ""
        self._leftover = b""

    def feed(self, data: bytes) -> bytes:
        chunk = self._leftover + data
        self._leftover = b""
        pos, n = 0, len(chunk)
        while pos < n:
            m = TOKEN_RE.match(chunk, pos)
            if not m:
                break
            tok = m.group(0)
            pos = m.end()
            if tok in (b"\r\n", b"\n"):
                self._on_line(self._buf)
                self._buf = ""
            elif tok == b"\r":
                self._buf = ""
            elif tok.startswith(b"\x1b"):
                if ERASE_LINE_RE.match(tok):
                    self._buf = ""
            else:
                self._buf += tok.decode("utf-8", "replace")
        self._leftover = chunk[pos:]
        return self._leftover


class Bridge:
    def __init__(self, argv, on_line):
        self.child = PtyChild(argv)
        self.mode = "normal"
        self.alt = None
        self._normal = NormalModeFeeder(on_line)
        self._raw_tail = b""

    def pump(self, timeout=0.4):
        r, _, _ = select.select([self.child.master_fd], [], [], timeout)
        if not r:
            return True
        data = self.child.read()
        if not data:
            return False
        self.feed(data)
        return True

    def feed(self, data: bytes):
        buf = self._raw_tail + data
        self._raw_tail = b""
        while buf:
            if self.mode == "normal":
                idx = buf.find(ENTER_ALT)
                if idx == -1:
                    self._raw_tail = self._normal.feed(buf)
                    buf = b""
                else:
                    self._normal.feed(buf[:idx])
                    self.alt = VtScreen()
                    self.mode = "alt"
                    buf = buf[idx + len(ENTER_ALT):]
            else:
                idx = buf.find(LEAVE_ALT)
                if idx == -1:
                    self.alt.feed(buf)
                    buf = b""
                else:
                    self.alt.feed(buf[:idx])
                    self.mode = "normal"
                    buf = buf[idx + len(LEAVE_ALT):]

    def key(self, data: bytes):
        self.child.write(data)


def run_receive(args):
    binary = find_binary()
    if not binary:
        emit("error", message="localsend-cli binary not found")
        return 1

    alias = args.alias or default_alias()
    argv = [binary, "--alias", alias, "--destination", args.output]
    if args.port:
        argv += ["--port", str(args.port)]

    parser = ReceiveEventParser(args.output)
    bridge = Bridge(argv, on_line=parser.feed_line)

    def handle_signal(_sig, _frame):
        bridge.child.terminate()
        parser.flush()
        sys.exit(0)

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    stdin_fd = sys.stdin.fileno()
    os.set_blocking(stdin_fd, False)
    stdin_buf = b""
    alt_close_at = None

    while True:
        exit_code = bridge.child.poll()
        if exit_code is not None:
            while bridge.pump(timeout=0.05):
                pass
            parser.flush()
            if exit_code != 0:
                emit("error", message=f"localsend-cli exited with code {exit_code}")
            return exit_code

        rlist, _, _ = select.select([bridge.child.master_fd, stdin_fd], [], [], 0.10)
        if bridge.child.master_fd in rlist:
            data = bridge.child.read()
            if data:
                bridge.feed(data)
        parser.maybe_flush_message(0.14)
        if alt_close_at is not None and time.monotonic() >= alt_close_at:
            if bridge.mode == "alt" and bridge.alt is not None:
                for row in bridge.alt.device_rows():
                    if row["hosts"]:
                        emit("device", alias=row["alias"], ip=row["hosts"][0], port=53317, slot=row["slot"])
                bridge.key(b"\x1b")
            alt_close_at = None

        if stdin_fd in rlist:
            chunk = os.read(stdin_fd, 4096)
            if chunk:
                stdin_buf += chunk
                while b"\n" in stdin_buf:
                    line, stdin_buf = stdin_buf.split(b"\n", 1)
                    cmd = line.strip().lower()
                    if cmd in (b"y", b"accept"):
                        bridge.key(b"y")
                    elif cmd in (b"n", b"deny"):
                        bridge.key(b"n")
                    elif cmd in (b"p", b"pair"):
                        bridge.key(b"p")
                    elif cmd == b"devices" and bridge.mode == "normal":
                        bridge.key(b"d")
                        alt_close_at = time.monotonic() + 0.55


def run_send(args):
    binary = find_binary()
    if not binary:
        emit("error", message="localsend-cli binary not found")
        return 1
    for f in args.files:
        if not os.path.exists(f):
            emit("error", message=f"Not found: {f}")
            return 1

    emit("preparing", ip=args.target)
    alias = args.alias or default_alias()
    argv = [binary, "--alias", alias]
    for f in args.files:
        argv += ["--file", f]

    send_parser = SendEventParser()
    finished = {"value": False}

    def on_line(line):
        if send_parser.feed_line(line):
            finished["value"] = True

    bridge = Bridge(argv, on_line=on_line)

    def handle_signal(_sig, _frame):
        bridge.child.terminate()
        sys.exit(1)

    signal.signal(signal.SIGTERM, handle_signal)
    signal.signal(signal.SIGINT, handle_signal)

    deadline = time.time() + 18
    navigated = False
    while True:
        exit_code = bridge.child.poll()
        if exit_code is not None:
            while bridge.pump(timeout=0.05):
                pass
            if not finished["value"]:
                emit("error", message=f"localsend-cli exited with code {exit_code} before completing")
            return 0 if finished["value"] else 1

        if not navigated and bridge.mode == "alt" and bridge.alt is not None:
            rows = bridge.alt.device_rows()
            target_index = None
            for i, row in enumerate(rows):
                if args.target in row["hosts"] or args.target == row["alias"]:
                    target_index = i
                    break
            if target_index is not None:
                for _ in range(target_index):
                    bridge.key(b"\x1b[B")
                    time.sleep(0.02)
                time.sleep(0.05)
                bridge.key(b"\r")
                navigated = True
            elif time.time() > deadline:
                emit("error", message=f"Device not found or offline: {args.target}")
                bridge.key(b"\x1b")
                navigated = True
        elif not navigated and bridge.mode == "normal" and time.time() > deadline:
            emit("error", message=f"Device not found or offline: {args.target}")
            bridge.child.terminate()
            return 1

        bridge.pump(timeout=0.15)


def main():
    # Ensure bridge + localsend-cli exit cleanly if parent shell exits unexpectedly
    try:
        libc = ctypes.CDLL("libc.so.6")
        libc.prctl(1, signal.SIGTERM)
    except Exception:
        pass
    parser = argparse.ArgumentParser(description="Zero-dependency bridge for localsend-cli")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_recv = sub.add_parser("receive")
    p_recv.add_argument("--output", required=True)
    p_recv.add_argument("--alias", default=None)
    p_recv.add_argument("--port", type=int, default=None)

    p_send = sub.add_parser("send")
    p_send.add_argument("--target", required=True)
    p_send.add_argument("--alias", default=None)
    p_send.add_argument("files", nargs="+")

    args = parser.parse_args()
    if args.cmd == "receive":
        os.makedirs(os.path.expanduser(args.output), exist_ok=True)
        sys.exit(run_receive(args))
    else:
        sys.exit(run_send(args))


if __name__ == "__main__":
    main()
