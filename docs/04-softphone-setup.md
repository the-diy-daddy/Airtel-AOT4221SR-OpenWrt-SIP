# 04 — Universal SIP Relay & Softphone Setup

## 1. Install Python & Test `sip_relay.py`

On OpenWrt:
```sh
apk add python3-light        # OpenWrt 25.12+ (use `opkg update && opkg install python3-light` on older releases)
```

Copy [`tools/sip_relay.py`](../tools/sip_relay.py) to `/root/sip_relay.py` and test interactively:

```sh
# IPv4-signaling region:
python3 /root/sip_relay.py --sbc <OUTBOUND_PROXY> --addr <VOIP_WAN_IPv4> --lan-ip <OPENWRT_LAN_IP>

# IPv6-signaling region:
python3 /root/sip_relay.py --sbc <OUTBOUND_PROXY_V6> --addr <VOIP_WAN_IPv6>
```

### What `sip_relay.py` does
1. Auto-detects IPv4 vs IPv6 from `--sbc` and `--addr` and relays SIP UDP between your LAN and Airtel's SBC bound to `<VOIP_WAN_IP>:5060`.
2. Forces `Expires: 3600` on `REGISTER` (prevents `423 Interval Too Brief` on clients like Zoiper iOS that hardcode `60`).
3. Rewrites `Contact:` and SDP `c=`/`o=` (`IN IP4` or `IN IP6`) to `<VOIP_WAN_IP>` and recomputes `Content-Length`.
4. Maintains a port-preserving `nftables` DNAT rule (`table ip siprelay` for IPv4 or `table inet siprelay` for IPv6) forwarding inbound RTP (`udp 8000-65535`) to the last registered softphone's address.

---

## 2. Softphone Configuration (Zoiper / Linphone)

Connect your phone/PC to your OpenWrt `lan` Wi-Fi/subnet:

| Field | IPv4 Region | IPv6 Region |
| :--- | :--- | :--- |
| **Domain / Registrar** | `<IMS_DOMAIN>` *(e.g. `dl.ims.airtel.in`)* | `<IMS_DOMAIN>` *(e.g. `mp.ims.airtel.in`)* |
| **User name** | `+91XXXXXXXXXX` *(number only)* | `+91XXXXXXXXXX` *(number only)* |
| **Auth Username** | `+91XXXXXXXXXX@<IMS_DOMAIN>` *(full URI)* | `+91XXXXXXXXXX@<IMS_DOMAIN>` *(full URI)* |
| **Password** | `<AUTH_PASSWORD>` | `<AUTH_PASSWORD>` |
| **Outbound Proxy** | **ON** → `<OPENWRT_LAN_IP>:5060` | **ON** → `[<OPENWRT_LAN_GUA>]:5060` |
| **Transport** | `UDP` | `UDP` |
| **STUN / ICE** | **OFF** | **OFF** |
| **Use rport** | **ON** | **ON** |
| **DTMF Mode** | `SIP INFO` *(fallback RFC2833 payload `97`)* | `SIP INFO` / RFC2833 |
| **Audio Codecs** | **`G.711 A-law` + `G.711 u-law` ONLY** | **`G.711 A-law` + `G.711 u-law` ONLY** |

> **Codec Warning:** Disable `G.722`, `G.729`, `Opus`, etc. On Airtel India IMS ↔ PSTN calls, `G.722` and `G.729` often cause severe incoming audio choppiness.

---

## 3. Verification & Troubleshooting

1. **Registration:** Relay console prints `dnat target -> <PHONE_IP>`, and softphone shows **Registered**.
2. **Audio Test:** Call a continuous audio source (such as a toll-free `1800` IVR) to rule out mobile-to-mobile silence suppression (VAD/DTX), then test a normal mobile call and an **incoming call** to your landline.
3. **Check active DNAT & logs:**
   ```sh
   nft list table ip siprelay 2>/dev/null || nft list table inet siprelay
   logread | grep -E "sip relay|dnat|sbc media"
   ```
4. **If audio drops 1–3 seconds or is one-way:**
   - Check `sbc media ip:` in logs—make sure that subnet has a static route via `<VOIP_GATEWAY>` and a `mwan3` `default` bypass rule.
   - Verify `voip_dev` and `wan` have **different MAC addresses** (for IPv4) or the **exact provisioned VoIP MAC** (for IPv6).
   - Verify switch Port 1 has **PVID `660`** and is removed from VLAN `1`.
