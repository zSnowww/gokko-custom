#!/usr/bin/env python3
"""Passive BlueZ BLE monitor for Apple Proximity Pairing (0x07) beacons.

Runs alongside podctld without touching Classic L2CAP (PSM 0x1001). Uses
podctl's saved IRK and payload encryption keys (~/.local/state/podctl/keys-*)
to match rotating BLE RPAs and emits newline-delimited JSON objects with
decrypted 1%-precision (or cleartext 10% fallback) battery, charging, lid, and
in-ear telemetry from Apple Continuity type 0x07 frames.
"""

import ctypes
import glob
import json
import os
import re
import signal
import sys
import time

import dbus
import dbus.mainloop.glib
import dbus.service
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes
from gi.repository import GLib
try:
    from gi.repository import GLibUnix
except ImportError:
    GLibUnix = None


STATE_DIR = os.path.expanduser(
    os.path.join(os.environ.get("XDG_STATE_HOME", "~/.local/state"), "podctl")
)
MON_BASE = "/com/gokko/podble"
MON_PATH = f"{MON_BASE}/mon0"
TARGET_MAC = sys.argv[1].upper() if len(sys.argv) > 1 else ""


def load_keys():
    """Load (mac_upper, irk_bytes, enc_bytes_or_none) entries from podctl state files."""
    entries = []
    for path in sorted(glob.glob(os.path.join(STATE_DIR, "keys-*"))):
        name = os.path.basename(path)
        hex_mac = name[5:].upper()
        mac = ":".join(hex_mac[i : i + 2] for i in range(0, 12, 2)) if len(hex_mac) == 12 else ""
        if TARGET_MAC and mac and mac != TARGET_MAC:
            continue
        try:
            with open(path, "r", encoding="utf-8") as f:
                txt = f.read()
        except OSError:
            continue
        m_irk = re.search(r"irk\s+([0-9a-fA-F]{32})", txt)
        if not m_irk:
            continue
        m_enc = re.search(r"enc\s+([0-9a-fA-F]{32})", txt)
        enc_bytes = bytes.fromhex(m_enc.group(1)) if m_enc else None
        entries.append((mac, bytes.fromhex(m_irk.group(1)), enc_bytes))
    return entries


def rpa_matches(addr, irk):
    """Return True if BLE Resolvable Private Address matches IRK via BT Core ah()."""
    parts_s = addr.split(":")
    if len(parts_s) != 6:
        return False
    try:
        parts = [int(x, 16) for x in parts_s]
    except ValueError:
        return False
    if (parts[0] & 0xC0) != 0x40:
        return False
    prand = bytes(parts[0:3])
    ahash = bytes(parts[3:6])
    r_pad = b"\x00" * 13 + prand
    for key in (irk, irk[::-1]):
        enc = Cipher(algorithms.AES(key), modes.ECB()).encryptor()
        out = enc.update(r_pad) + enc.finalize()
        if out[-3:] == ahash:
            return True
    return False


def _decrypt_charge(byte_val):
    """Decode one decrypted battery byte (bit 7 = charging, bits 0..6 = 0..100 or 0x7F unknown)."""
    level = byte_val & 0x7F
    if level > 100:
        return -1, False
    return level, bool(byte_val & 0x80)


def decode_sealed_payload(raw, enc_key, utp, this_pod_in_case):
    """Decrypt bytes 11..27 of Continuity 0x07 for 1%-precision battery & charging."""
    if not enc_key or len(raw) < 27:
        return None
    sealed = bytes(raw[11:27])
    dec = Cipher(algorithms.AES(enc_key), modes.ECB()).decryptor()
    plain = dec.update(sealed) + dec.finalize()
    first, second, case_b = plain[1], plain[2], plain[3]
    # Validate all three slots carry either 0..100 or unknown sentinel (>= 101, typically 0x7F)
    # Wait: a garbage key almost never produces all three bytes <= 100 or == 0x7F, and we also
    # cross-check against any known cleartext case nibble if present.
    for b in (first, second, case_b):
        lvl = b & 0x7F
        if lvl > 100 and lvl != 0x7F:
            return None
    primary_left = bool(utp & 0x20)
    left_b, right_b = (first, second) if primary_left else (second, first)
    left_pct, left_chg = _decrypt_charge(left_b)
    right_pct, right_chg = _decrypt_charge(right_b)
    case_pct, case_chg = _decrypt_charge(case_b)
    # Only a docked bud reads the case; 0% with neither bud in case means unknown.
    if case_pct == 0 and not this_pod_in_case:
        case_pct, case_chg = -1, False
    return left_pct, right_pct, case_pct, left_chg, right_chg, case_chg


def decode_continuity_07(raw, enc_key=None):
    """Parse Apple Continuity 0x07 Proximity Pairing frame (decrypted 1% + cleartext 10% fallback)."""
    if len(raw) < 9 or raw[0] != 0x07 or raw[1] < 0x13:
        return None
    # Paired (0x01) or pairing (0x00) proximity pairing message
    if raw[2] not in (0x00, 0x01):
        return None
    utp = raw[5]
    batt = raw[6]
    flags_case = raw[7]
    status = raw[8]

    hi_bat = (batt >> 4) & 0x0F
    lo_bat = batt & 0x0F
    case_nib = flags_case & 0x0F
    chg_nib = (flags_case >> 4) & 0x0F

    def pct(n):
        return (n * 10) if 0 <= n <= 10 else -1

    # Verified empirically on AirPods Pro 3 (0x2027) captures:
    # hi nibble is Left, lo nibble is Right regardless of utp 0x20 bit;
    # status_byte bit 3 (0x08) is 0 when lid is open (0x33) and 1 when closed (0x3b).
    left_pct, right_pct = pct(hi_bat), pct(lo_bat)
    left_chg = bool(chg_nib & 0x01)
    right_chg = bool(chg_nib & 0x02)
    case_pct = pct(case_nib)
    case_chg = bool(chg_nib & 0x04)

    this_pod_in_case = bool(utp & 0x40)
    primary_left = bool(utp & 0x20)
    if this_pod_in_case:
        pri_ear = bool(utp & 0x08)
        sec_ear = bool(utp & 0x02)
    else:
        pri_ear = bool(utp & 0x02)
        sec_ear = bool(utp & 0x08)
    left_in_ear, right_in_ear = (pri_ear, sec_ear) if primary_left else (sec_ear, pri_ear)

    precision = "coarse"
    if raw[2] == 0x01 and enc_key:
        exact = decode_sealed_payload(raw, enc_key, utp, this_pod_in_case)
        if exact is not None:
            ex_l, ex_r, ex_c, ex_lc, ex_rc, ex_cc = exact
            # Cross-check cleartext case nibble if present (allows floor or rounded tens)
            case_ok = (ex_c < 0 or case_pct < 0 or abs(ex_c - case_pct) <= 10)
            if case_ok:
                if ex_l >= 0:
                    left_pct, left_chg = ex_l, ex_lc
                if ex_r >= 0:
                    right_pct, right_chg = ex_r, ex_rc
                if ex_c >= 0:
                    case_pct, case_chg = ex_c, ex_cc
                precision = "exact"

    out = {
        "kind": "ble",
        "precision": precision,
        "left": left_pct,
        "right": right_pct,
        "case": case_pct,
        "left_charging": left_chg,
        "right_charging": right_chg,
        "case_charging": case_chg,
        "left_in_ear": left_in_ear,
        "right_in_ear": right_in_ear,
        "in_case": this_pod_in_case,
        "utp": utp,
        "status_byte": status,
        "ts": int(time.time()),
    }
    if this_pod_in_case:
        out["lid_open"] = (status & 0x08) == 0
    return out


def replace_previous_instance():
    """Terminate any lingering podble.py from a prior shell reload."""
    pid_path = os.path.expanduser("~/.cache/macshell/podble.pid")
    os.makedirs(os.path.dirname(pid_path), exist_ok=True)
    me = os.getpid()
    try:
        with open(pid_path, "r", encoding="utf-8") as f:
            old_pid = int(f.read().strip() or "0")
        if old_pid > 1 and old_pid != me:
            with open(f"/proc/{old_pid}/cmdline", "rb") as cf:
                if b"podble.py" in cf.read():
                    os.kill(old_pid, signal.SIGTERM)
    except Exception:
        pass
    try:
        with open(pid_path, "w", encoding="utf-8") as f:
            f.write(f"{me}\n")
    except Exception:
        pass


def main():
    # Exit cleanly when parent shell (Quickshell) reloads or exits
    try:
        libc = ctypes.CDLL("libc.so.6")
        libc.prctl(1, signal.SIGTERM)
    except Exception:
        pass
    replace_previous_instance()
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    bus = dbus.SystemBus()
    loop = GLib.MainLoop()

    state = {
        "keys": load_keys(),
        "keys_ts": time.monotonic(),
        "matched_paths": {},  # object_path -> (known_mac, enc_bytes_or_none)
        "last_emit": None,
        "monitors": {},  # adapter_path -> dbus.Interface(AdvertisementMonitorManager1)
    }

    def emit(payload, dev_mac):
        payload["address"] = dev_mac
        sig = (
            payload["address"],
            payload["precision"],
            payload["left"],
            payload["right"],
            payload["case"],
            payload["left_charging"],
            payload["right_charging"],
            payload["case_charging"],
            payload["left_in_ear"],
            payload["right_in_ear"],
            payload.get("lid_open"),
            payload["status_byte"],
        )
        now = time.monotonic()
        if state["last_emit"] and state["last_emit"][0] == sig and (now - state["last_emit"][1]) < 3.0:
            return
        state["last_emit"] = (sig, now)
        sys.stdout.write(json.dumps(payload, separators=(",", ":")) + "\n")
        sys.stdout.flush()

    def refresh_keys_if_stale():
        now = time.monotonic()
        if now - state["keys_ts"] >= 20.0:
            state["keys"] = load_keys()
            state["keys_ts"] = now

    def resolve_identity(path, addr_hint=""):
        refresh_keys_if_stale()
        if path in state["matched_paths"]:
            known_mac, cached_enc = state["matched_paths"][path]
            if cached_enc is None:
                for km, _irk, enc in state["keys"]:
                    if km == known_mac and enc is not None:
                        state["matched_paths"][path] = (known_mac, enc)
                        return known_mac, enc
            return known_mac, cached_enc
        addr = addr_hint.upper()
        if not addr:
            try:
                props = dbus.Interface(bus.get_object("org.bluez", path), "org.freedesktop.DBus.Properties")
                addr = str(props.Get("org.bluez.Device1", "Address")).upper()
            except Exception:
                return "", None
        for known_mac, irk, enc in state["keys"]:
            if known_mac and addr == known_mac:
                state["matched_paths"][path] = (known_mac, enc)
                return known_mac, enc
            if rpa_matches(addr, irk):
                matched_mac = known_mac or addr
                state["matched_paths"][path] = (matched_mac, enc)
                return matched_mac, enc
        return "", None

    def handle_mfg_data(path, mfg_dict, addr_hint=""):
        if not mfg_dict or 76 not in mfg_dict:
            return
        raw = bytes(mfg_dict[76])
        if len(raw) < 9 or raw[0] != 0x07 or raw[1] < 0x13:
            return
        dev_mac, enc_key = resolve_identity(path, addr_hint)
        if not dev_mac:
            return
        decoded = decode_continuity_07(raw, enc_key)
        if not decoded:
            return
        emit(decoded, dev_mac)

    class Monitor(dbus.service.Object):
        @dbus.service.method("org.freedesktop.DBus.Properties", in_signature="s", out_signature="a{sv}")
        def GetAll(self, _iface):
            return {
                "Type": "or_patterns",
                "Patterns": dbus.Array(
                    [
                        dbus.Struct(
                            (dbus.Byte(0), dbus.Byte(0xFF), dbus.Array([dbus.Byte(0x4C), dbus.Byte(0x00), dbus.Byte(0x07)], signature="y")),
                            signature="yyay",
                        )
                    ],
                    signature="(yyay)",
                ),
            }

        @dbus.service.method("org.bluez.AdvertisementMonitor1", in_signature="", out_signature="")
        def Release(self):
            pass

        @dbus.service.method("org.bluez.AdvertisementMonitor1", in_signature="o", out_signature="")
        def DeviceFound(self, device):
            try:
                props = dbus.Interface(bus.get_object("org.bluez", device), "org.freedesktop.DBus.Properties")
                all_p = props.GetAll("org.bluez.Device1")
                handle_mfg_data(str(device), all_p.get("ManufacturerData"), str(all_p.get("Address", "")))
            except Exception:
                pass

        @dbus.service.method("org.bluez.AdvertisementMonitor1", in_signature="o", out_signature="")
        def DeviceLost(self, _device):
            pass

    class ObjectMgr(dbus.service.Object):
        @dbus.service.method("org.freedesktop.DBus.ObjectManager", in_signature="", out_signature="a{oa{sa{sv}}}")
        def GetManagedObjects(self):
            return {
                dbus.ObjectPath(MON_PATH): {
                    "org.bluez.AdvertisementMonitor1": {
                        "Type": "or_patterns",
                        "Patterns": dbus.Array(
                            [
                                dbus.Struct(
                                    (dbus.Byte(0), dbus.Byte(0xFF), dbus.Array([dbus.Byte(0x4C), dbus.Byte(0x00), dbus.Byte(0x07)], signature="y")),
                                    signature="yyay",
                                )
                            ],
                            signature="(yyay)",
                        ),
                    }
                }
            }

    def on_props_changed(iface, changed, _invalidated, path=None):
        if iface == "org.bluez.Device1" and path and "ManufacturerData" in changed:
            handle_mfg_data(str(path), changed["ManufacturerData"])

    def register_adapter(adapter_path):
        ap = str(adapter_path)
        if ap in state["monitors"]:
            return
        try:
            m = dbus.Interface(bus.get_object("org.bluez", ap), "org.bluez.AdvertisementMonitorManager1")
            state["monitors"][ap] = m
            m.RegisterMonitor(
                dbus.ObjectPath(MON_BASE),
                reply_handler=lambda: None,
                error_handler=lambda e, p=ap: sys.stderr.write(f"[podble] RegisterMonitor {p}: {e}\n"),
            )
        except Exception as e:
            state["monitors"].pop(ap, None)
            sys.stderr.write(f"[podble] RegisterMonitor init {ap}: {e}\n")

    def on_ifaces_added(path, ifaces):
        if "org.bluez.AdvertisementMonitorManager1" in ifaces:
            register_adapter(path)
        dev = ifaces.get("org.bluez.Device1")
        if dev and "ManufacturerData" in dev:
            handle_mfg_data(str(path), dev["ManufacturerData"], str(dev.get("Address", "")))

    def on_ifaces_removed(path, ifaces):
        ap = str(path)
        if "org.bluez.AdvertisementMonitorManager1" in ifaces:
            state["monitors"].pop(ap, None)
        state["matched_paths"].pop(ap, None)

    bus.add_signal_receiver(
        on_props_changed,
        dbus_interface="org.freedesktop.DBus.Properties",
        signal_name="PropertiesChanged",
        arg0="org.bluez.Device1",
        path_keyword="path",
    )
    bus.add_signal_receiver(
        on_ifaces_added,
        dbus_interface="org.freedesktop.DBus.ObjectManager",
        signal_name="InterfacesAdded",
    )
    bus.add_signal_receiver(
        on_ifaces_removed,
        dbus_interface="org.freedesktop.DBus.ObjectManager",
        signal_name="InterfacesRemoved",
    )

    _om = ObjectMgr(bus, MON_BASE)
    _mon = Monitor(bus, MON_PATH)

    def start_monitor():
        adapters = []
        try:
            om_bluez = dbus.Interface(bus.get_object("org.bluez", "/"), "org.freedesktop.DBus.ObjectManager")
            for obj_path, ifaces in om_bluez.GetManagedObjects().items():
                if "org.bluez.AdvertisementMonitorManager1" in ifaces:
                    adapters.append(str(obj_path))
                dev = ifaces.get("org.bluez.Device1")
                if dev and "ManufacturerData" in dev:
                    handle_mfg_data(str(obj_path), dev["ManufacturerData"], str(dev.get("Address", "")))
        except Exception as e:
            sys.stderr.write(f"[podble] scan init: {e}\n")
        if not adapters:
            adapters = ["/org/bluez/hci0"]
        for ap in adapters:
            register_adapter(ap)
        return False

    GLib.idle_add(start_monitor)

    def shutdown(*_args):
        monitors = list(state["monitors"].values())
        state["monitors"].clear()
        if monitors:
            pending = [len(monitors)]

            def done(*_reply):
                pending[0] -= 1
                if pending[0] <= 0:
                    loop.quit()

            for m in monitors:
                try:
                    m.UnregisterMonitor(
                        dbus.ObjectPath(MON_BASE),
                        reply_handler=done,
                        error_handler=done,
                    )
                except Exception:
                    done()
            GLib.timeout_add(300, loop.quit)
            return True
        loop.quit()
        return False

    sig_add = GLibUnix.signal_add if GLibUnix is not None else GLib.unix_signal_add
    sig_add(GLib.PRIORITY_DEFAULT, signal.SIGTERM, shutdown)
    sig_add(GLib.PRIORITY_DEFAULT, signal.SIGINT, shutdown)
    loop.run()


if __name__ == "__main__":
    main()
