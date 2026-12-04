#!/usr/bin/env python3
"""IPv4-only Airtel IMS SIP UDP relay + nftables RTP DNAT.

Adapted from tools/sip_relay_generic.py in hiomkarpatel/airtel-sip-guide
for IPv4-signaling Airtel IMS regions (e.g., dl.ims.airtel.in).

Usage:
  python3 sip_relay_v4.py --sbc <OUTBOUND_PROXY> --addr <VOIP_WAN_IP> --lan-ip <OPENWRT_LAN_IP>
"""
import argparse
import re
import socket
import subprocess
import threading

p = argparse.ArgumentParser(description="Airtel IMS SIP relay (IPv4)")
p.add_argument("--sbc", required=True, help="SBC outbound proxy IPv4 (e.g. 10.5.x.x)")
p.add_argument("--sbc-port", type=int, default=5060)
p.add_argument("--addr", required=True, help="VoIP WAN IPv4 (e.g. 10.x.x.133)")
p.add_argument("--lan-ip", default="192.168.0.1", help="OpenWrt LAN IPv4 to listen on")
p.add_argument("--media-src", default="10.0.0.0/8", help="IMS RTP source CIDR")
p.add_argument("--listen-port", type=int, default=5060)
args = p.parse_args()

SBC = (args.sbc, args.sbc_port)
ADDR = args.addr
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
    """Maintain one port-preserving IPv4 DNAT rule aimed at the active softphone."""
    global dnat_addr
    ip = addr[0]
    if ip == dnat_addr:
        return
    nft("add", "table", "ip", "siprelay")
    nft(
        "add",
        "chain",
        "ip",
        "siprelay",
        "prerouting",
        "{ type nat hook prerouting priority dstnat - 5; }",
    )
    out = subprocess.run(
        ["nft", "-a", "list", "chain", "ip", "siprelay", "prerouting"],
        capture_output=True,
        text=True,
    ).stdout
    for line in out.splitlines():
        if "dnat" in line:
            h = line.rstrip().rsplit("handle", 1)[-1].strip()
            if h.isdigit():
                nft("delete", "rule", "ip", "siprelay", "prerouting", "handle", h)
    nft(
        "add",
        "rule",
        "ip",
        "siprelay",
        "prerouting",
        "ip",
        "saddr",
        args.media_src,
        "ip",
        "daddr",
        ADDR,
        "udp",
        "dport",
        "8000-65535",
        "counter",
        "dnat",
        "to",
        ip,
    )
    dnat_addr = ip
    print("dnat target ->", ip, flush=True)


def fix(pkt):
    """Rewrite Contact/SDP to VoIP WAN IPv4, enforce Expires: 3600, fix Content-Length."""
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
    while True:
        try:
            data, _ = wan.recvfrom(65535)
        except OSError:
            return
        cm = re.search(rb"(?im)^c=IN IP4 (\S+)", data)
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

print(
    f"sip relay v4 up: {args.lan_ip}:{args.listen_port} -> {SBC[0]}:{SBC[1]} addr={ADDR}",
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
