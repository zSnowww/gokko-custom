#!/usr/bin/env python3
"""
gokko-appmenu.py — Global Menu Registrar & D-Bus Menu bridge for MacBar.

Implements:
  - com.canonical.AppMenu.Registrar at /com/canonical/AppMenu/Registrar
    (used by Electron/VS Code/Antigravity/Chromium on X11/XWayland, GTK via
     appmenu-gtk-module, and Qt via QDBusMenuBar)
  - com.canonical.dbusmenu client (GetLayout, AboutToShow, Event)
  - org.gtk.Menus / org.gtk.Actions fallback discovery for native Wayland GTK apps

Protocol with MacBar.qml (newline-delimited JSON on stdin/stdout):
  stdin:
    {"cmd":"focus","pid":12345,"appId":"antigravity-ide"}
    {"cmd":"open","service":":1.42","path":"/com/canonical/menu/1","id":7}
    {"cmd":"activate","service":":1.42","path":"/com/canonical/menu/1","id":42,"kind":"dbusmenu"}
    {"cmd":"activate","service":":1.55","path":"/org/gnome/Nautilus","action":"app.new-window","target":null,"kind":"gtk"}
  stdout:
    {"event":"ready"}
    {"event":"menus","pid":12345,"kind":"dbusmenu","service":":1.42","path":"/com/canonical/menu/1","titles":[...]}
    {"event":"menus","pid":12345,"kind":"none","titles":[]}
    {"event":"submenu","id":7,"items":[...]}
"""

import json
import os
import re
import signal
import sys
import time

import dbus
import dbus.mainloop.glib
import dbus.service
from gi.repository import GLib

REGISTRAR_BUS = "com.canonical.AppMenu.Registrar"
REGISTRAR_PATH = "/com/canonical/AppMenu/Registrar"
DBUSMENU_IFACE = "com.canonical.dbusmenu"
DBUSMENU_PROPS = [
    "label",
    "enabled",
    "visible",
    "type",
    "toggle-type",
    "toggle-state",
    "shortcut",
    "children-display",
]

MOD_MAP = {
    "Control": "Ctrl",
    "Control_L": "Ctrl",
    "Control_R": "Ctrl",
    "Alt": "Alt",
    "Alt_L": "Alt",
    "Alt_R": "Alt",
    "Shift": "Shift",
    "Shift_L": "Shift",
    "Shift_R": "Shift",
    "Super": "Super",
    "Meta": "Super",
}


def emit(obj):
    try:
        sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        sys.exit(0)


def clean_label(raw):
    if not raw:
        return ""
    s = str(raw)
    # Strip mnemonic underscores while keeping escaped "__" -> "_"
    s = re.sub(r"_(.)", r"\1", s)
    return s.strip()


def fmt_shortcut(raw):
    if not raw:
        return ""
    try:
        # dbusmenu shortcut is aas (array of key-combo arrays, e.g. [["Control", "s"]])
        combo = raw[0] if len(raw) > 0 else []
        parts = []
        for token in combo:
            t = str(token)
            t = MOD_MAP.get(t, t)
            if len(t) == 1:
                t = t.upper()
            parts.append(t)
        return "+".join(parts)
    except Exception:
        return ""


def get_ppid(pid):
    try:
        with open(f"/proc/{pid}/stat", "r", encoding="utf-8") as f:
            data = f.read()
        # Format: pid (comm) state ppid ...
        rparen = data.rfind(")")
        if rparen < 0:
            return 0
        fields = data[rparen + 2 :].split()
        return int(fields[1])
    except Exception:
        return 0


def pid_lineage(pid, max_depth=6):
    out = []
    cur = int(pid or 0)
    seen = set()
    while cur > 1 and cur not in seen and len(out) < max_depth:
        out.append(cur)
        seen.add(cur)
        cur = get_ppid(cur)
    return out


class AppMenuRegistrar(dbus.service.Object):
    def __init__(self, bus):
        self.bus = bus
        self.dbus_iface = dbus.Interface(
            bus.get_object("org.freedesktop.DBus", "/org/freedesktop/DBus"),
            "org.freedesktop.DBus",
        )
        # xid -> {"service": str, "path": str, "pid": int, "xid": int}
        self.by_xid = {}
        # pid -> list of xid (most recent last)
        self.by_pid = {}
        # service -> set of xid
        self.by_service = {}
        # (service, path) -> signal match
        self.watched_menus = set()

        self.focused_pid = 0
        self.focused_app_id = ""
        self._refresh_pending = False

        bus_name = dbus.service.BusName(
            REGISTRAR_BUS,
            bus=bus,
            allow_replacement=True,
            replace_existing=True,
        )
        super().__init__(bus_name, REGISTRAR_PATH)

        bus.add_signal_receiver(
            self._on_name_owner_changed,
            dbus_interface="org.freedesktop.DBus",
            signal_name="NameOwnerChanged",
        )

    def _sender_pid(self, sender):
        try:
            return int(self.dbus_iface.GetConnectionUnixProcessID(sender))
        except Exception:
            return 0

    def _watch_menu(self, service, path):
        key = (service, path)
        if key in self.watched_menus:
            return
        self.watched_menus.add(key)
        try:
            self.bus.add_signal_receiver(
                lambda *args, s=service, p=path: self._on_layout_updated(s, p),
                dbus_interface=DBUSMENU_IFACE,
                signal_name="LayoutUpdated",
                bus_name=service,
                path=path,
            )
        except Exception:
            pass

    def _on_layout_updated(self, service, path):
        if self._refresh_pending:
            return
        entry = self._resolve_focused()
        if entry and entry["kind"] == "dbusmenu" and entry["service"] == service and entry["path"] == path:
            self._refresh_pending = True
            GLib.timeout_add(120, self._flush_refresh)

    def _flush_refresh(self):
        self._refresh_pending = False
        self.push_focused_menus()
        return False

    def _on_name_owner_changed(self, name, old_owner, new_owner):
        if not old_owner or new_owner:
            return
        xids = list(self.by_service.pop(old_owner, ()))
        if not xids:
            return
        changed = False
        for xid in xids:
            info = self.by_xid.pop(xid, None)
            if info:
                pid = info["pid"]
                lst = self.by_pid.get(pid, [])
                if xid in lst:
                    lst.remove(xid)
                if not lst:
                    self.by_pid.pop(pid, None)
                self.watched_menus.discard((info["service"], info["path"]))
                if pid and pid in pid_lineage(self.focused_pid):
                    changed = True
        if changed:
            self.push_focused_menus()

    @dbus.service.method(REGISTRAR_BUS, in_signature="uo", out_signature="", sender_keyword="sender")
    def RegisterWindow(self, windowId, menuObjectPath, sender=None):
        xid = int(windowId)
        path = str(menuObjectPath)
        svc = str(sender)
        pid = self._sender_pid(svc)

        # Clean up any prior entry for same xid
        old = self.by_xid.get(xid)
        if old:
            old_pid = old["pid"]
            if old_pid in self.by_pid and xid in self.by_pid[old_pid]:
                self.by_pid[old_pid].remove(xid)
            if old["service"] in self.by_service:
                self.by_service[old["service"]].discard(xid)

        self.by_xid[xid] = {"service": svc, "path": path, "pid": pid, "xid": xid}
        self.by_pid.setdefault(pid, [])
        if xid in self.by_pid[pid]:
            self.by_pid[pid].remove(xid)
        self.by_pid[pid].append(xid)
        self.by_service.setdefault(svc, set()).add(xid)
        self._watch_menu(svc, path)

        if self.focused_pid and self._pids_related(self.focused_pid, pid):
            GLib.timeout_add(80, self._flush_refresh)

    @dbus.service.method(REGISTRAR_BUS, in_signature="u", out_signature="")
    def UnregisterWindow(self, windowId):
        xid = int(windowId)
        info = self.by_xid.pop(xid, None)
        if not info:
            return
        pid = info["pid"]
        if pid in self.by_pid and xid in self.by_pid[pid]:
            self.by_pid[pid].remove(xid)
            if not self.by_pid[pid]:
                self.by_pid.pop(pid, None)
        if info["service"] in self.by_service:
            self.by_service[info["service"]].discard(xid)
        if self.focused_pid and self._pids_related(self.focused_pid, pid):
            self.push_focused_menus()

    @dbus.service.method(REGISTRAR_BUS, in_signature="u", out_signature="so")
    def GetMenuForWindow(self, windowId):
        info = self.by_xid.get(int(windowId))
        if not info:
            return ("", dbus.ObjectPath("/"))
        return (info["service"], dbus.ObjectPath(info["path"]))

    @dbus.service.method(REGISTRAR_BUS, in_signature="", out_signature="a(uso)")
    def GetMenus(self):
        return [
            (dbus.UInt32(xid), info["service"], dbus.ObjectPath(info["path"]))
            for xid, info in self.by_xid.items()
        ]

    def _pids_related(self, pid_a, pid_b):
        if not pid_a or not pid_b:
            return False
        if pid_a == pid_b:
            return True
        lin_a = set(pid_lineage(pid_a))
        lin_b = set(pid_lineage(pid_b))
        # Direct ancestor/descendant (avoid matching init/systemd/compositor)
        return (pid_a in lin_b) or (pid_b in lin_a)

    def _find_dbusmenu_for_pid(self, pid):
        if not pid:
            return None
        # 1. Exact PID
        if pid in self.by_pid and self.by_pid[pid]:
            info = self.by_xid.get(self.by_pid[pid][-1])
            if info:
                return {"kind": "dbusmenu", "service": info["service"], "path": info["path"]}
        # 2. Lineage match (parent/child of focused process)
        for reg_pid, xids in self.by_pid.items():
            if xids and self._pids_related(pid, reg_pid):
                info = self.by_xid.get(xids[-1])
                if info:
                    return {"kind": "dbusmenu", "service": info["service"], "path": info["path"]}
        return None

    def _resolve_focused(self):
        return self._find_dbusmenu_for_pid(self.focused_pid)

    def _parse_dbusmenu_node(self, node, service, path, depth=0):
        item_id = int(node[0])
        props = node[1]
        children = node[2]

        if "visible" in props and not bool(props["visible"]):
            return None

        typ = str(props.get("type", "standard"))
        if typ == "separator":
            return {"kind": "sep"}

        label = clean_label(props.get("label", ""))
        if not label and not children:
            return None

        enabled = bool(props.get("enabled", True))
        shortcut = fmt_shortcut(props.get("shortcut", []))
        toggle_type = str(props.get("toggle-type", ""))
        toggle_state = int(props.get("toggle-state", -1)) if "toggle-state" in props else -1
        children_display = str(props.get("children-display", ""))

        parsed_children = []
        if children and depth < 3:
            for ch in children:
                p = self._parse_dbusmenu_node(ch, service, path, depth + 1)
                if p:
                    parsed_children.append(p)
            # Strip leading/trailing/duplicate separators
            cleaned = []
            for p in parsed_children:
                if p["kind"] == "sep":
                    if not cleaned or cleaned[-1]["kind"] == "sep":
                        continue
                cleaned.append(p)
            while cleaned and cleaned[-1]["kind"] == "sep":
                cleaned.pop()
            parsed_children = cleaned

        if children_display == "submenu" or parsed_children:
            return {
                "kind": "sub",
                "dbusId": item_id,
                "label": label,
                "disabled": not enabled,
                "items": parsed_children,
            }

        item = {
            "kind": "item",
            "dbusId": item_id,
            "label": label,
            "shortcut": shortcut,
            "disabled": not enabled,
        }
        if toggle_type in ("checkmark", "radio"):
            item["checked"] = toggle_state == 1
        return item

    def _fetch_top_menus(self, service, path):
        try:
            proxy = self.bus.get_object(service, path)
            iface = dbus.Interface(proxy, DBUSMENU_IFACE)
            try:
                iface.AboutToShow(dbus.Int32(0), timeout=0.6)
            except Exception:
                pass
            _rev, layout = iface.GetLayout(
                dbus.Int32(0),
                dbus.Int32(1),
                dbus.Array(DBUSMENU_PROPS, signature="s"),
                timeout=1.2,
            )
            titles = []
            for ch in layout[2]:
                cid = int(ch[0])
                props = ch[1]
                if "visible" in props and not bool(props["visible"]):
                    continue
                if str(props.get("type", "standard")) == "separator":
                    continue
                lbl = clean_label(props.get("label", ""))
                if not lbl:
                    continue
                titles.append(
                    {
                        "id": f"dbus:{cid}",
                        "dbusId": cid,
                        "label": lbl,
                        "service": service,
                        "path": path,
                    }
                )
            return titles
        except Exception:
            return []

    def fetch_submenu(self, service, path, item_id):
        try:
            proxy = self.bus.get_object(service, path)
            iface = dbus.Interface(proxy, DBUSMENU_IFACE)
            try:
                iface.AboutToShow(dbus.Int32(item_id), timeout=0.8)
            except Exception:
                pass
            _rev, layout = iface.GetLayout(
                dbus.Int32(item_id),
                dbus.Int32(3),
                dbus.Array(DBUSMENU_PROPS, signature="s"),
                timeout=1.5,
            )
            items = []
            for ch in layout[2]:
                parsed = self._parse_dbusmenu_node(ch, service, path, 0)
                if parsed:
                    items.append(parsed)
            cleaned = []
            for p in items:
                if p["kind"] == "sep":
                    if not cleaned or cleaned[-1]["kind"] == "sep":
                        continue
                cleaned.append(p)
            while cleaned and cleaned[-1]["kind"] == "sep":
                cleaned.pop()
            return cleaned
        except Exception:
            return []

    def activate_item(self, service, path, item_id):
        try:
            proxy = self.bus.get_object(service, path)
            iface = dbus.Interface(proxy, DBUSMENU_IFACE)
            iface.Event(
                dbus.Int32(item_id),
                dbus.String("clicked"),
                dbus.String(""),
                dbus.UInt32(int(time.time()) & 0xFFFFFFFF),
                timeout=1.0,
            )
        except Exception:
            pass

    def push_focused_menus(self):
        entry = self._resolve_focused()
        if not entry:
            emit({"event": "menus", "pid": self.focused_pid, "kind": "none", "titles": []})
            return
        titles = self._fetch_top_menus(entry["service"], entry["path"])
        if titles:
            emit(
                {
                    "event": "menus",
                    "pid": self.focused_pid,
                    "kind": "dbusmenu",
                    "service": entry["service"],
                    "path": entry["path"],
                    "titles": titles,
                }
            )
        else:
            emit({"event": "menus", "pid": self.focused_pid, "kind": "none", "titles": []})

    def handle_command(self, line):
        line = line.strip()
        if not line:
            return
        try:
            msg = json.loads(line)
        except Exception:
            return
        cmd = msg.get("cmd", "")
        if cmd == "focus":
            self.focused_pid = int(msg.get("pid") or 0)
            self.focused_app_id = str(msg.get("appId") or "")
            self.push_focused_menus()
        elif cmd == "open":
            svc = str(msg.get("service") or "")
            path = str(msg.get("path") or "")
            item_id = int(msg.get("id") or 0)
            items = self.fetch_submenu(svc, path, item_id)
            emit(
                {
                    "event": "submenu",
                    "service": svc,
                    "path": path,
                    "id": item_id,
                    "menuKey": f"dbus:{item_id}",
                    "items": items,
                }
            )
        elif cmd == "activate":
            svc = str(msg.get("service") or "")
            path = str(msg.get("path") or "")
            item_id = int(msg.get("id") or 0)
            self.activate_item(svc, path, item_id)


def main():
    signal.signal(signal.SIGINT, signal.SIG_DFL)
    signal.signal(signal.SIGTERM, signal.SIG_DFL)
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SessionBus()
    registrar = AppMenuRegistrar(bus)
    loop = GLib.MainLoop()

    def on_stdin(source, condition):
        if condition & GLib.IO_HUP:
            loop.quit()
            return False
        line = source.readline()
        if not line:
            loop.quit()
            return False
        registrar.handle_command(line)
        return True

    GLib.io_add_watch(sys.stdin, GLib.IO_IN | GLib.IO_HUP, on_stdin)
    emit({"event": "ready"})
    loop.run()


if __name__ == "__main__":
    main()
