#!/usr/bin/env python3
"""Fast LocalSend v2 nearby-device scanner for Gokko Control Center (AirDrop)."""
import hashlib
import json
import socket
import ssl
import subprocess
import threading
import time
import urllib.request
from pathlib import Path

PORT = 53317
MULTICAST_GROUP = "224.0.0.167"
PREFS_PATH = Path.home() / ".local" / "share" / "org.localsend.localsend_app" / "shared_preferences.json"
IDENTITY_PATH = Path.home() / ".config" / "localsend-cli" / "identity.pem"


def interface_ipv4s():
    """Return non-loopback/non-docker LAN IPv4s so multicast joins the real Wi-Fi/Ethernet NIC."""
    lans, all_local = [], {"127.0.0.1"}
    try:
        out = subprocess.check_output(["ip", "-4", "-j", "addr", "show"], text=True, timeout=1.5)
        for iface in json.loads(out):
            name = iface.get("ifname", "")
            if name == "lo" or name.startswith(("docker", "br-", "veth", "virbr")):
                for addr in iface.get("addr_info", []):
                    if addr.get("local"):
                        all_local.add(addr["local"])
                continue
            for addr in iface.get("addr_info", []):
                ip = addr.get("local")
                prefix = addr.get("prefixlen", 24)
                if not ip:
                    continue
                all_local.add(ip)
                if not name.startswith("tailscale") and "." in ip:
                    lans.append((ip, prefix))
    except Exception:
        pass
    if not lans:
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
                s.connect(("8.8.8.8", 80))
                ip = s.getsockname()[0]
                all_local.add(ip)
                lans.append((ip, 24))
        except Exception:
            pass
    return lans, all_local


def read_alias():
    try:
        if PREFS_PATH.exists():
            data = json.loads(PREFS_PATH.read_text(encoding="utf-8"))
            alias = data.get("flutter.ls_alias")
            if isinstance(alias, str) and alias.strip():
                return alias.strip()
    except Exception:
        pass
    return socket.gethostname()


def make_ssl_context():
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    if IDENTITY_PATH.exists():
        try:
            ctx.load_cert_chain(IDENTITY_PATH)
        except Exception:
            pass
    return ctx


def build_announce_payload(alias):
    fingerprint = hashlib.sha256(f"gokko-airdrop-{socket.gethostname()}".encode()).hexdigest()
    return {
        "alias": alias,
        "version": "2.0",
        "deviceModel": "Arch Linux",
        "deviceType": "desktop",
        "fingerprint": fingerprint,
        "port": PORT,
        "protocol": "https",
        "download": False,
    }


def main():
    ctx = make_ssl_context()
    lan_ifaces, own_ips = interface_ipv4s()
    alias = read_alias()
    payload = build_announce_payload(alias)
    payload_bytes = json.dumps(payload).encode("utf-8")

    found_lock = threading.Lock()
    seen_ips = set()

    def report(dev):
        ip = dev.get("ip", "")
        if not ip or ip in own_ips:
            return
        with found_lock:
            if ip not in seen_ips:
                seen_ips.add(ip)
                print(json.dumps(dev), flush=True)

    def probe_ip(ip):
        if ip in own_ips:
            return
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
                s.settimeout(0.45)
                if s.connect_ex((ip, PORT)) != 0:
                    return
        except Exception:
            return

        for scheme in ("https", "http"):
            try:
                url = f"{scheme}://{ip}:{PORT}/api/localsend/v2/register"
                req = urllib.request.Request(
                    url,
                    data=payload_bytes,
                    headers={"Content-Type": "application/json"},
                )
                kwargs = {"timeout": 1.1}
                if scheme == "https":
                    kwargs["context"] = ctx
                with urllib.request.urlopen(req, **kwargs) as resp:
                    res = json.loads(resp.read().decode("utf-8"))
                    if isinstance(res, dict):
                        report({
                            "alias": res.get("alias") or ip,
                            "ip": ip,
                            "type": res.get("deviceType") or "desktop",
                            "model": res.get("deviceModel") or "",
                            "download": bool(res.get("download", False)),
                            "port": PORT,
                        })
                        return
            except Exception:
                continue

    def multicast_listen():
        try:
            with socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_UDP) as sock:
                sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
                if hasattr(socket, "SO_REUSEPORT"):
                    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
                sock.bind(("0.0.0.0", PORT))
                joined = False
                for if_ip, _ in lan_ifaces:
                    try:
                        mreq = socket.inet_aton(MULTICAST_GROUP) + socket.inet_aton(if_ip)
                        sock.setsockopt(socket.IPPROTO_IP, socket.IP_ADD_MEMBERSHIP, mreq)
                        sock.setsockopt(socket.IPPROTO_IP, socket.IP_MULTICAST_IF, socket.inet_aton(if_ip))
                        ann = json.dumps({**payload, "announce": True}).encode("utf-8")
                        sock.sendto(ann, (MULTICAST_GROUP, PORT))
                        joined = True
                    except Exception:
                        continue
                if not joined:
                    return
                sock.settimeout(2.2)
                deadline = time.monotonic() + 2.2
                while time.monotonic() < deadline:
                    try:
                        data, addr = sock.recvfrom(4096)
                        ip = addr[0]
                        if ip in own_ips:
                            continue
                        msg = json.loads(data.decode("utf-8"))
                        if isinstance(msg, dict) and msg.get("alias"):
                            report({
                                "alias": msg.get("alias", ip),
                                "ip": ip,
                                "type": msg.get("deviceType") or "desktop",
                                "model": msg.get("deviceModel") or "",
                                "download": bool(msg.get("download", False)),
                                "port": int(msg.get("port") or PORT),
                            })
                    except socket.timeout:
                        break
                    except Exception:
                        continue
        except Exception:
            pass

    threads = []
    t_mc = threading.Thread(target=multicast_listen, daemon=True)
    t_mc.start()
    threads.append(t_mc)

    for ip, _ in lan_ifaces:
        if "." not in ip:
            continue
        base = ".".join(ip.split(".")[:3])
        own_last = int(ip.split(".")[3])
        sem = threading.Semaphore(64)

        def worker(target_ip):
            with sem:
                probe_ip(target_ip)

        for i in range(1, 255):
            if i == own_last:
                continue
            t = threading.Thread(target=worker, args=(f"{base}.{i}",), daemon=True)
            t.start()
            threads.append(t)

    for t in threads:
        t.join(timeout=2.4)


if __name__ == "__main__":
    main()
