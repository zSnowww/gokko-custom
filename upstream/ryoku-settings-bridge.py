#!/usr/bin/env python3
"""Safe JSON bridge between Gokko Settings (MacDock.qml) and Ryoku Hub / ryoku-power."""

import argparse
import json
import os
import subprocess
import sys


def run_cmd(cmd: list[str], timeout: float = 10.0) -> tuple[int, str, str]:
    try:
        res = subprocess.run(cmd, capture_output=True, text=True, timeout=timeout, check=False)
        return res.returncode, res.stdout.strip(), res.stderr.strip()
    except Exception as exc:
        return 1, "", str(exc)


def run_json(cmd: list[str], default=None, timeout: float = 8.0):
    rc, out, _ = run_cmd(cmd, timeout=timeout)
    if rc == 0 and out:
        try:
            return json.loads(out)
        except Exception:
            pass
    return default


def cmd_desktop_read() -> dict:
    cfg = run_json(["ryoku-hub", "desktop", "get"], {}) or {}
    icon_cur = run_json(["ryoku-hub", "desktop", "icon-theme"], {}) or {}
    icons = run_json(["ryoku-hub", "desktop", "icons"], []) or []
    cursors = run_json(["ryoku-hub", "desktop", "cursors"], []) or []
    hypr_plugins = run_json(["ryoku-hub", "desktop", "plugins", "list"], []) or []
    ryoku_plugins = run_json(["ryoku", "plugin", "list", "--json"], []) or []

    desk = cfg.get("desktop") or {}
    return {
        "ok": bool(desk),
        "appearance": desk.get("appearance") or {},
        "input": desk.get("input") or {},
        "cursor": desk.get("cursor") or {},
        "autostart": desk.get("autostart") or [],
        "iconTheme": icon_cur.get("theme", ""),
        "iconThemes": icons,
        "cursors": cursors,
        "hyprPlugins": [
            {
                "id": p.get("id", ""),
                "name": p.get("name", p.get("id", "")),
                "enabled": bool(p.get("enabled", False)),
                "loaded": bool(p.get("loaded", False)),
                "status": p.get("status", ""),
            }
            for p in hypr_plugins
            if isinstance(p, dict)
        ],
        "ryokuPlugins": [
            {
                "id": p.get("id", ""),
                "name": p.get("name", p.get("id", "")),
                "version": p.get("version", ""),
                "enabled": bool(p.get("enabled", False)),
                "host": p.get("host", ""),
            }
            for p in ryoku_plugins
            if isinstance(p, dict)
        ],
    }


def save_desktop_cfg(cfg: dict) -> dict:
    payload = json.dumps(cfg, separators=(",", ":"), ensure_ascii=False)
    rc, out, err = run_cmd(["ryoku-hub", "desktop", "save", payload], timeout=12.0)
    return {"ok": rc == 0, "out": out, "err": err}


def cmd_desktop_set(dotted: str, raw_val: str) -> dict:
    cfg = run_json(["ryoku-hub", "desktop", "get"], None)
    if not isinstance(cfg, dict) or "desktop" not in cfg:
        return {"ok": False, "err": "Failed to read ryoku-hub desktop config"}
    try:
        val = json.loads(raw_val)
    except Exception:
        val = raw_val

    parts = [p for p in dotted.split(".") if p]
    if len(parts) < 2:
        return {"ok": False, "err": f"Invalid key path: {dotted}"}

    target = cfg["desktop"]
    for part in parts[:-1]:
        if part not in target or not isinstance(target[part], dict):
            target[part] = {}
        target = target[part]
    target[parts[-1]] = val
    return save_desktop_cfg(cfg)


def cmd_autostart_add(command: str) -> dict:
    cmd_str = command.strip()
    if not cmd_str:
        return {"ok": False, "err": "Empty command"}
    cfg = run_json(["ryoku-hub", "desktop", "get"], None)
    if not isinstance(cfg, dict) or "desktop" not in cfg:
        return {"ok": False, "err": "Failed to read desktop config"}
    arr = cfg["desktop"].setdefault("autostart", [])
    arr.append({"command": cmd_str})
    res = save_desktop_cfg(cfg)
    res["autostart"] = arr
    return res


def cmd_autostart_remove(index: int) -> dict:
    cfg = run_json(["ryoku-hub", "desktop", "get"], None)
    if not isinstance(cfg, dict) or "desktop" not in cfg:
        return {"ok": False, "err": "Failed to read desktop config"}
    arr = cfg["desktop"].get("autostart") or []
    if 0 <= index < len(arr):
        arr.pop(index)
    cfg["desktop"]["autostart"] = arr
    res = save_desktop_cfg(cfg)
    res["autostart"] = arr
    return res


def cmd_power_read() -> dict:
    caps = run_json(["ryoku-power", "capabilities", "--json"], {}) or {}
    st = run_json(["ryoku-power", "status", "--json"], {}) or {}
    ideapad = False
    try:
        base = "/sys/bus/platform/drivers/ideapad_acpi"
        if os.path.isdir(base):
            for entry in os.listdir(base):
                if os.path.exists(os.path.join(base, entry, "conservation_mode")):
                    ideapad = True
                    break
    except Exception:
        pass
    return {"ok": bool(caps or st), "caps": caps, "status": st, "ideapadConservation": ideapad}


def cmd_power_set(kind: str, key: str, value: str) -> dict:
    if kind == "charge-limit":
        rc, out, err = run_cmd(["ryoku-power", "charge-limit", "set", str(value)])
        return {"ok": rc == 0, "out": out, "err": err}
    if kind == "aspm":
        rc, out, err = run_cmd(["ryoku-power", "aspm", "set", str(value)])
        return {"ok": rc == 0, "out": out, "err": err}
    if kind == "idle":
        rc, out, err = run_cmd(["ryoku-power", "idle", "set", str(key), str(value)], timeout=10.0)
        return {"ok": rc == 0, "out": out, "err": err}
    if kind == "cpu":
        # key format: "<profile>:<field>" e.g. "power-saver:maxFreqPct"
        if ":" in key:
            prof, field = key.split(":", 1)
        else:
            prof, field = "power-saver", key
        rc, out, err = run_cmd(["ryoku-hub", "cpu", "set", prof, field, str(value)])
        return {"ok": rc == 0, "out": out, "err": err}
    return {"ok": False, "err": f"Unknown power kind: {kind}"}


def cmd_keybinds_read() -> dict:
    data = run_json(["ryoku-hub", "keybinds"], {}) or {}
    rows = []
    for cat in data.get("categories") or []:
        cname = cat.get("name", "General")
        for b in cat.get("binds") or []:
            rows.append({
                "id": b.get("id", ""),
                "category": cname,
                "label": b.get("label", ""),
                "hint": b.get("hint", b.get("desc", "")),
                "chord": b.get("chord", ""),
                "default": b.get("default", ""),
                "rebindable": bool(b.get("rebindable", False)),
            })
    return {"ok": len(rows) > 0, "binds": rows}


def cmd_system_read() -> dict:
    lock = run_json(["ryoku-hub", "lock", "list"], {}) or {}
    profiles = run_json(["ryoku-hub", "outputs", "profiles"], []) or []
    gpu = run_json(["ryoku-hub", "gpu", "caps"], {}) or {}
    return {
        "ok": True,
        "lockActive": lock.get("active", ""),
        "lockSkins": [
            {
                "slug": s.get("slug", ""),
                "name": s.get("name", s.get("slug", "")),
                "summary": s.get("summary", ""),
                "active": bool(s.get("active", False)),
            }
            for s in (lock.get("skins") or [])
            if isinstance(s, dict)
        ],
        "outputProfiles": profiles,
        "gpuModel": ((gpu.get("host") or {}).get("model", "")),
        "gpuDriver": ((gpu.get("host") or {}).get("driver", "")),
        "gpuVramMb": ((gpu.get("host") or {}).get("vramMb", 0)),
    }


def cmd_updates_read() -> dict:
    rc, out, err = run_cmd(["ryoku", "status"], timeout=15.0)
    info = {}
    for line in out.splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            info[k.strip()] = v.strip()
    return {"ok": rc == 0, "raw": out, "info": info, "err": err}


def cmd_doctor_check() -> dict:
    rc, out, err = run_cmd(["ryoku", "doctor", "--check"], timeout=15.0)
    lines = [l.rstrip() for l in out.splitlines() if l.strip()]
    issues = [l.strip() for l in lines if "✗" in l or "!" in l or "warn" in l.lower()]
    return {"ok": rc == 0, "summary": f"{len(lines)} checks", "issues": issues[:8], "raw": out, "err": err}


def cmd_monitors_apply(raw_json: str) -> dict:
    try:
        items = json.loads(raw_json)
        if not isinstance(items, list) or not items:
            return {"ok": False, "err": "Invalid monitors payload"}
    except Exception as exc:
        return {"ok": False, "err": str(exc)}

    live = run_json(["ryoku-monitor", "list"], []) or []
    live_map = {m.get("name"): m for m in live if isinstance(m, dict) and m.get("name")}

    enabled_items = [it for it in items if not it.get("disabled")]
    if enabled_items:
        min_x = min(int(round(float(it.get("x", 0)))) for it in enabled_items)
        min_y = min(int(round(float(it.get("y", 0)))) for it in enabled_items)
    else:
        min_x, min_y = 0, 0

    specs = []
    for it in items:
        name = str(it.get("name") or it.get("output") or "")
        if not name:
            continue
        cur = live_map.get(name, {})
        disabled = bool(it.get("disabled", cur.get("disabled", False)))
        w = int(cur.get("width", it.get("width", 1920)))
        h = int(cur.get("height", it.get("height", 1080)))
        hz = float(cur.get("refresh", it.get("refresh", 60)))
        sc = float(it.get("scale", cur.get("scale", 1.0)))
        x = int(round(float(it.get("x", cur.get("x", 0))))) - min_x
        y = int(round(float(it.get("y", cur.get("y", 0))))) - min_y
        specs.append({
            "output": name,
            "disabled": disabled,
            "mode": f"{w}x{h}@{hz:.2f}",
            "position": f"{x}x{y}",
            "scale": sc,
            "transform": int(cur.get("transform", 0)),
            "vrr": int(cur.get("vrr", 0)),
            "mirror": str(cur.get("mirror", "none") or "none"),
            "cm": str(cur.get("cm", "srgb") or "srgb"),
            "sdrbrightness": float(cur.get("sdrbrightness", 1)),
        })

    payload = json.dumps(specs, separators=(",", ":"))
    rc, out, err = run_cmd(["ryoku-monitor", "apply", payload], timeout=12.0)
    return {"ok": rc == 0, "out": out, "err": err}


def main() -> int:
    parser = argparse.ArgumentParser(description="Ryoku Hub Settings Bridge")
    sub = parser.add_subparsers(dest="cmd", required=True)

    sub.add_parser("desktop-read")
    p_set = sub.add_parser("desktop-set")
    p_set.add_argument("path")
    p_set.add_argument("value")

    p_as_add = sub.add_parser("autostart-add")
    p_as_add.add_argument("command")
    p_as_rm = sub.add_parser("autostart-remove")
    p_as_rm.add_argument("index", type=int)

    sub.add_parser("power-read")
    p_pw = sub.add_parser("power-set")
    p_pw.add_argument("kind")
    p_pw.add_argument("key")
    p_pw.add_argument("value")

    sub.add_parser("keybinds-read")
    sub.add_parser("system-read")
    sub.add_parser("updates-read")
    sub.add_parser("doctor-check")
    p_mon = sub.add_parser("monitors-apply")
    p_mon.add_argument("layout_json")

    args = parser.parse_args()
    if args.cmd == "desktop-read":
        res = cmd_desktop_read()
    elif args.cmd == "desktop-set":
        res = cmd_desktop_set(args.path, args.value)
    elif args.cmd == "autostart-add":
        res = cmd_autostart_add(args.command)
    elif args.cmd == "autostart-remove":
        res = cmd_autostart_remove(args.index)
    elif args.cmd == "power-read":
        res = cmd_power_read()
    elif args.cmd == "power-set":
        res = cmd_power_set(args.kind, args.key, args.value)
    elif args.cmd == "keybinds-read":
        res = cmd_keybinds_read()
    elif args.cmd == "system-read":
        res = cmd_system_read()
    elif args.cmd == "updates-read":
        res = cmd_updates_read()
    elif args.cmd == "doctor-check":
        res = cmd_doctor_check()
    elif args.cmd == "monitors-apply":
        res = cmd_monitors_apply(args.layout_json)
    else:
        res = {"ok": False, "err": "unknown command"}

    print(json.dumps(res, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
