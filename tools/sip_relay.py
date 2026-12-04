#!/usr/bin/env python3
"""Universal IPv4 + IPv6 Airtel IMS SIP UDP relay + nftables RTP DNAT.

Supports both IPv4-signaling Airtel IMS regions (e.g. dl.ims.airtel.in, 10.x.x.x)
and IPv6-signaling regions (e.g. mp.ims.airtel.in, 2401:4900::/32).
Adapted from tools/sip_relay_generic.py in hiomkarpatel/airtel-sip-guide.

Examples:
  # IPv4-signaling region:
  python3 sip_relay.py --sbc 10.5.x.x --addr 10.247.x.133 --lan-ip 192.168.0.1

  # IPv6-signaling region:
  python3 sip_relay.py --sbc 2401:4900::xxxx --addr 2401:4900::yyyy
"""
import argparse
import re
import socket
import subprocess
import sys
import threading


def is_ipv6(addr: str) -> bool:
    try:
        socket.inet_pton(socket.AF_INET6, addr)
        return True
    except OSError:
        return False


p = argparse.ArgumentParser(description="Universal Airtel IMS SIP relay (IPv4 & IPv6)")
p.add_argument("--sbc", required=True, help="SBC outbound proxy IP (IPv4 or IPv6)")
p.add_argument("--sbc-port", type=int, default=5060)
p.add_argument("--addr", required=True, help="VoIP WAN IP (IPv4 or IPv6)")
p.add_argument(
    "--lan-ip",
    default=None,
    help="LAN listen IP (IPv4: required e.g. 192.168.1.1; IPv6: default '::')",
)
p.add_argument(
    "--media-src",
    default=None,
    help="IMS RTP source CIDR (default: 10.0.0.0/8 for IPv4, 2401:4900::/32 for IPv6)",
)
p.add_argument("--rtp-ports", default="8000-65535", help="UDP RTP port range for DNAT")
p.add_argument("--listen-port", type=int, default=5060)
args = p.parse_args()

V6 = is_ipv6(args.addr)
if V6 != is_ipv6(args.sbc):
    sys.exit("error: --sbc and --addr must both be IPv4 or both be IPv6")

if not V6 and not args.lan_ip:
    sys.exit("error: --lan-ip (e.g. 192.168.1.1) is required in IPv4 mode")

SBC = (args.sbc, args.sbc_port)
ADDR = args.addr
MEDIA_SRC = args.media_src or ("2401:4900::/32" if V6 else "10.0.0.0/8")

if V6:
    ADDR_B = f"[{ADDR}]:{args.listen_port}".encode()
    lan = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    lan.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    lan.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
    lan.bind((args.lan_ip or "::", args.listen_port))

    wan = socket.socket(socket.AF_INET6, socket.SOCK_DGRAM)
    wan.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    wan.bind((ADDR, args.listen_port))
else:
    ADDR_B = f"{ADDR}:{args.listen_port}".encode()
    lan = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    lan.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    lan.bind((args.lan_ip, args.listen_port))

    wan = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    wan.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    wan.bind((ADDR, args.listen_port))

callid_client = {}
last_client = None
dnat_addr = None
lock = threading.Lock()

CALLID = re.compile(rb"(?im)^Call-ID:\s*([^\r\n]+?)\s*$")


def nft(*cmd):
    subprocess.run(["nft"] + list(cmd), capture_output=True)


def update_dnat(addr):
    """Maintain one port-preserving DNAT rule aimed at the active softphone."""
    global dnat_addr
    ip = addr[0]
    if ip == dnat_addr or (V6 and ip.startswith("::ffff:")):
        return

    family = "inet" if V6 else "ip"
    nft("add", "table", family, "siprelay")
    nft(
        "add",
        "chain",
        family,
        "siprelay",
        "prerouting",
        "{ type nat hook prerouting priority dstnat - 5; }",
    )
    out = subprocess.run(
        ["nft", "-a", "list", "chain", family, "siprelay", "prerouting"],
        capture_output=True,
        text=True,
    ).stdout
    for line in out.splitlines():
        if "dnat" in line:
            h = line.rstrip().rsplit("handle", 1)[-1].strip()
            if h.isdigit():
                nft("delete", "rule", family, "siprelay", "prerouting", "handle", h)

    if V6:
        nft(
            "add",
            "rule",
            "inet",
            "siprelay",
            "prerouting",
            "ip6",
            "saddr",
            MEDIA_SRC,
            "ip6",
            "daddr",
            ADDR,
            "udp",
            "dport",
            args.rtp_ports,
            "counter",
            "dnat",
            "ip6",
            "to",
            ip,
        )
    else:
        nft(
            "add",
            "rule",
            "ip",
            "siprelay",
            "prerouting",
            "ip",
            "saddr",
            MEDIA_SRC,
            "ip",
            "daddr",
            ADDR,
            "udp",
            "dport",
            args.rtp_ports,
            "counter",
            "dnat",
            "to",
            ip,
        )
    dnat_addr = ip
    print("dnat target ->", ip, flush=True)


def fix(pkt):
    """Rewrite Contact/SDP to VoIP WAN address, force Expires: 3600, fix Content-Length."""
    if V6:
        pkt = re.sub(
            rb"(?im)^(Contact:[^\r\n]*?)\[[0-9a-fA-F:]+\]:\d+",
            rb"\g<1>" + ADDR_B,
            pkt,
        )
        pkt = re.sub(rb"(?im)^(c=IN IP6 )\S+", rb"\g<1>" + ADDR.encode(), pkt)
        pkt = re.sub(
            rb"(?im)^(o=\S+ \S+ \S+ IN IP6 )\S+", rb"\g<1>" + ADDR.encode(), pkt
        )
    else:
        pkt = re.sub(
            rb"(?im)^(Contact:[^\r\n]*?(?:@|sips?:))(?:\d{1,3}\.){3}\d{1,3}(?::\d+)?",
            rb"\g<1>" + ADDR_B,
            pkt,
        )
        pkt = re.sub(rb"(?im)^(c=IN IP4 )\S+", rb"\g<1>" + ADDR.encode(), pkt)
        pkt = re.sub(
            rb"(?im)^(o=\S+ \S+ \S+ IN IP4 )\S+", rb"\g<1>" + ADDR.encode(), pkt
        )

    if pkt.startswith(b"REGISTER"):
        pkt = re.sub(rb"(?im)^Expires:\s*\d+", b"Expires: 3600", pkt)
        if not re.search(rb"(?im)^Expires:", pkt):
            pkt = pkt.replace(b"\r\n\r\n", b"\r\nExpires: 3600\r\n\r\n", 1)

    head, sep, body = pkt.partition(b"\r\n\r\n")
    if sep:
        pkt = (
            re.sub(
                rb"(?im)^Content-Length:\s*\d+",
                b"Content-Length: %d" % len(body),
                head,
            )
            + sep
            + body
        )
    return pkt


def wan_loop():
    """Forward SIP replies and inbound INVITEs from Airtel SBC to the LAN softphone."""
    media_re = rb"(?im)^c=IN IP[46] (\S+)"
    while True:
        try:
            data, _ = wan.recvfrom(65535)
        except OSError:
            return
        cm = re.search(media_re, data)
        if cm:
            print("sbc media ip:", cm.group(1).decode(errors="ignore"), flush=True)
        tgt = None
        m = CALLID.search(data)
        if m:
            with lock:
                tgt = callid_client.get(m.group(1).strip())
        if tgt is None and last_client:
            tgt = last_client
        if tgt:
            try:
                lan.sendto(data, tgt)
            except OSError:
                pass


threading.Thread(target=wan_loop, daemon=True).start()

mode_label = "IPv6" if V6 else "IPv4"
listen_label = f"[{args.lan_ip or '::'}]:{args.listen_port}" if V6 else f"{args.lan_ip}:{args.listen_port}"
sbc_label = f"[{SBC[0]}]:{SBC[1]}" if V6 else f"{SBC[0]}:{SBC[1]}"
print(
    f"sip relay ({mode_label}) up: {listen_label} -> {sbc_label} addr={ADDR} media_src={MEDIA_SRC}",
    flush=True,
)

while True:
    data, addr = lan.recvfrom(65535)
    m = CALLID.search(data)
    with lock:
        if m:
            callid_client[m.group(1).strip()] = addr
            if len(callid_client) > 2048:
                callid_client.clear()
        if data.startswith(b"REGISTER"):
            last_client = addr
    try:
        update_dnat(addr)
    except Exception as e:
        print("dnat update error:", e, flush=True)
    try:
        wan.sendto(fix(data), SBC)
    except OSError as e:
        print("wan send error:", e, flush=True)
