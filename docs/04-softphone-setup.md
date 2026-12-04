# 04 — SIP Relay & Softphone Setup

## 1. Install Python & Test `sip_relay_v4.py`

On OpenWrt:
```sh
apk add python3-light        # OpenWrt 25.12+ (use `opkg update && opkg install python3-light` on older releases)
```

Copy [`tools/sip_relay_v4.py`](../tools/sip_relay_v4.py) to `/root/sip_relay_v4.py` and test interactively:

```sh
python3 /root/sip_relay_v4.py \
  --sbc <OUTBOUND_PROXY> \
  --addr <VOIP_WAN_IP> \
  --lan-ip <OPENWRT_LAN_IP>
```

### What `sip_relay_v4.py` does
1. Relays SIP UDP between `<OPENWRT_LAN_IP>:5060` and `<OUTBOUND_PROXY>:5060` bound to `<VOIP_WAN_IP>:5060`.
2. Forces `Expires: 3600` on `REGISTER` (prevents `423 Interval Too Brief` on clients like Zoiper iOS that hardcode `60`).
3. Rewrites `Contact:` and SDP `c=IN IP4` / `o=... IN IP4` to `<VOIP_WAN_IP>` and recomputes `Content-Length`.
4. Maintains an `nftables` (`table ip siprelay`) port-preserving DNAT rule forwarding inbound RTP (`udp 8000-65535`) to the last registered softphone's LAN IP.

---

## 2. Softphone Configuration (Zoiper / Linphone)

Connect your phone/PC to your OpenWrt `lan` Wi-Fi/subnet:

| Field | Value |
| :--- | :--- |
| **Domain / Registrar** | `<IMS_DOMAIN>` *(e.g. `dl.ims.airtel.in`)* |
| **User name** | `+91XXXXXXXXXX` *(number only; if `423 User Unknown`, try full URI)* |
| **Auth Username** | `+91XXXXXXXXXX@<IMS_DOMAIN>` *(full URI)* |
| **Password** | `<AUTH_PASSWORD>` |
| **Outbound Proxy** | **ON** → `<OPENWRT_LAN_IP>:5060` |
| **Transport** | `UDP` *(IPv4 only)* |
| **STUN / ICE** | **OFF** |
| **Use rport** | **ON** |
| **DTMF Mode** | `SIP INFO` *(fallback RFC2833 payload `97`)* |
| **Audio Codecs** | **`G.711 A-law` (PCMA) + `G.711 u-law` (PCMU) ONLY** |

> **Codec Warning:** Disable `G.722`, `G.729`, `Opus`, etc. On Airtel India IMS ↔ PSTN calls, `G.722` and `G.729` often cause severe incoming audio choppiness.

---

## 3. Verification & Troubleshooting

1. **Registration:** Relay console prints `dnat target -> <PHONE_LAN_IP>`, and softphone shows **Registered**.
2. **Outbound Audio Test:** Call a continuous audio source (such as a toll-free `1800` IVR) to rule out mobile-to-mobile silence suppression (VAD/DTX), then test a normal mobile call and an **incoming call** to your landline.
3. **Check active DNAT & logs:**
   ```sh
   nft list table ip siprelay
   logread | grep -E "sip relay|dnat|sbc media"
   ```
4. **If audio is one-way or drops for 1–3 seconds:**
   - Check `sbc media ip:` in logs—make sure that subnet has a static route via `<VOIP_GATEWAY>` and a `mwan3` `default` bypass rule.
   - Verify `br-lan.660` and `wan` have **different MAC addresses** (`ip link show br-lan.660` vs `ip link show wan`).
   - Verify switch Port 1 has **PVID `660`** and is removed from VLAN `1`.
