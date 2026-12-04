# Credits & Acknowledgements

This repository builds on the research, wire-level reverse engineering, and open documentation of the Airtel Fiber community:

## Upstream Inspiration & Core Architecture
- **[hiomkarpatel/airtel-sip-guide](https://github.com/hiomkarpatel/airtel-sip-guide)** — The primary reference for Airtel IMS SIP relay design (`tools/sip_relay_generic.py`) and dual-bridge OpenWrt architecture. `tools/sip_relay_v4.py` in this repo is an IPv4-only adaptation of `sip_relay_generic.py` for IPv4-signaling Airtel IMS circles (such as Delhi NCR `dl.ims.airtel.in`), rewritten to use `AF_INET` sockets, IPv4 `Contact`/SDP `c=`/`o=` rewriting, and `ip` (IPv4) `nftables` RTP DNAT.
- **[David Ningthoujam — Zyxel-Router-Configuration-Backup-Restore-Tool-AOT-5221ZY](https://github.com/DavidNingthou/Zyxel-Router-Configuration-Backup-Restore-Tool-AOT-5221ZY)** — Documented the IPv4-region Airtel IMS behavior, VoIP WAN NAT + static route requirements, codec guidance (`G.711 A-law` / `u-law`), and `STUN/ICE OFF` + `rport` softphone settings.
- **[ankurpandeyvns](https://gist.github.com/ankurpandeyvns/0f72eb73f5724f83b9ceebe079162505)** & **[sanidhyy/unlock-airtel-router](https://github.com/sanidhyy/unlock-airtel-router)** — Upstream Zyxel config/unlock tooling documented in `hiomkarpatel/airtel-sip-guide`.

## Hardware & Field Verification Notes
This IPv4 dual-bridge + managed-switch VLAN variant was verified end-to-end on:
- **ISP ONT:** Sercomm **AOT-4221SR** (dual-bridge mode: VLAN 100 PPPoE bridged on `LAN4`, VLAN 660 IP bridged on `LAN3`, untagged on wire)
- **Managed Switch:** TP-Link **TL-SG108E** (802.1Q VLAN `660` untagged on ONT port with PVID `660`, tagged on trunk to OpenWrt)
- **Main Router:** **JIDU6101** running **OpenWrt** (`mediatek/filogic`, `fw4`/nftables, `mwan3` dual-WAN, `pbr`, AdGuard Home DNS)
- **Softphone:** Zoiper (iOS) over IPv4-only LAN

## Key Gotchas Discovered During Verification
1. **Shared MAC-table flapping across dual-bridged ONT ports:** When OpenWrt uses the same MAC on `wan` (ONT `LAN4`) and `br-lan.660` (ONT `LAN3`), the ONT switch/OLT flaps the MAC between ports, causing 1–3 second incoming RTP audio dropouts while outgoing audio remains clear. Giving `br-lan.660` a distinct MAC address resolves this completely.
2. **Switch PVID requirement:** On a managed switch bridging an untagged ONT VoIP port into an OpenWrt VLAN trunk, setting the switch port **PVID = 660** (and removing it from VLAN 1) is mandatory or VoIP ARP fails silently.
3. **Dual-WAN (`mwan3`) & `lan` input firewall rules:** `mwan3` rules matching port `5060` / `10000:20000` or `0.0.0.0/0` will hijack VoIP traffic out the Internet WAN unless `use_policy 'default'` bypass rules for Airtel IMS subnets are placed at the top of `mwan3`. Similarly, OpenWrt `lan` zones with `input 'REJECT'` require an explicit UDP `5060` input rule.
4. **Internal DNS (`dl.ims.airtel.in`):** Softphones such as Zoiper throw `DNS timeout (503)` even with Outbound Proxy enabled unless the IMS domain resolves locally (e.g., via AdGuard Home DNS rewrite or `/etc/hosts` pointing to the OpenWrt LAN IP).
