# 03 — Universal OpenWrt Configuration (IPv4, IPv6, & Dual-Stack)

Adjust interface names (`wan`, `br-lan`, `lan1`–`lan3`), subnets, and placeholder values to match your router. See [`openwrt/openwrt-uci-example.sh`](../openwrt/openwrt-uci-example.sh) for a parameterized script covering both IPv4 and IPv6 modes.

---

## 1. Internet WAN (`pppoe-wan` + optional `wan6`)

* **Dual-Stack (`IPv4 + IPv6` Internet — required if your VoIP region uses IPv6):**
  Configure `wan` as `pppoe` with `ipv6='auto'`, add `wan6` (`proto='dhcpv6'`, `reqprefix='auto'`), and enable `ra='server'`, `dhcpv6='server'`, `ra_default='1'` on `dhcp.lan` so LAN phones receive a global IPv6 address (GUA).
* **IPv4-only Internet:**
  Set `wan.ipv6='0'`, `lan.ipv6='0'`, remove `wan6`, and set `dhcp.lan.ra='disabled'` / `dhcp.lan.dhcpv6='disabled'`.

Verify:
```sh
ifstatus wan
ping -4 -I pppoe-wan -c 3 1.1.1.1
```
*(If PPPoE times out waiting for PADO, run `tcpdump -e -i wan -c 10`; if `vlan 100` tags appear on the wire, change `wan` device to `wan.100`.)*

---

## 2. VoIP Device (`br-lan.660` or Direct Port) & MAC Address

### Why MAC configuration matters
* **IPv6-signaling regions:** Airtel's BNG binds the VoIP IPv6 address to your ONT's provisioned **VoIP WAN MAC**—set `voip_dev.macaddr` to that exact MAC.
* **IPv4-signaling regions:** On many OpenWrt routers, `wan` and `br-lan` share the same base MAC by default. Seeing the **same MAC on both bridged ONT ports (`LAN4` and `LAN3`)** causes switch/OLT MAC-table flapping—dropping incoming RTP for 1–3 seconds at a time. Always give `voip_dev` a distinct MAC (e.g., flip the last hex digit of `wan`'s MAC).

```sh
# Include ONLY if using a VLAN-filtered br-lan + managed switch:
uci set network.vlan660=bridge-vlan
uci set network.vlan660.device='br-lan'
uci set network.vlan660.vlan='660'
uci add_list network.vlan660.ports='lan1:t'
uci add_list network.vlan660.ports='lan2:t'
uci add_list network.vlan660.ports='lan3:t'

uci set network.voip_dev=device
uci set network.voip_dev.name='br-lan.660'   # or 'lan3' if using a dedicated physical port
uci set network.voip_dev.macaddr='<VOIP_MAC>'

uci set network.voip=interface
uci set network.voip.device='br-lan.660'
uci set network.voip.proto='static'
uci set network.voip.defaultroute='0'
```

---

## 3. VoIP Layer-3 Addressing & Routes

* **IPv4-signaling region (`<OUTBOUND_PROXY>` in `10.x.x.x`):**
  Set `ipaddr='<VOIP_WAN_IPv4>'`, `netmask='255.255.255.0'`, `ipv6='0'`, and add narrow static routes via `<VOIP_GATEWAY>` for `<OUTBOUND_PROXY_SUBNET>`, `<STANDBY_PROXY_SUBNET>`, and `<PROXY_SERVER_SUBNET>` (avoids colliding with any `10.x` WireGuard tunnel).
* **IPv6-signaling region (`<OUTBOUND_PROXY>` in `2401:4900::/32`):**
  Add `<VOIP_WAN_IPv6>/<PREFIX_LEN>` to `voip.ip6addr` and add a `route6` covering `<SBC_IPv6_PREFIX>` (start with `/48`) via `<VOIP_GATEWAY_IPv6>`.

Verify reachability from OpenWrt:
```sh
ping -c 3 <VOIP_GATEWAY>
ping -c 3 <OUTBOUND_PROXY>
```

---

## 4. `mwan3`, `pbr`, Firewall (`fw4`), & Local DNS

- **`mwan3` (IPv4 multi-WAN):** Add `use_policy 'default'` rules for your Airtel IMS subnets **at index 1** of `/etc/config/mwan3` (above `voip_wan` / `0.0.0.0/0` rules).
- **`pbr`:** Add `voip` to `pbr.config.ignored_interface`.
- **Firewall:**
  - Zone `voip`: `masq='1'` (plus `masq6='1'` for IPv6 VoIP), `input='REJECT'`, `output='ACCEPT'`, `forward='REJECT'`.
  - Forwarding: `lan → voip`.
  - Input rule `SIP-Relay-LAN`: `lan`, UDP `5060`, `ACCEPT` (required if `lan` zone `input='REJECT'`).
  - Media forward rule: `voip → lan`, UDP `8000-65535`, `ACCEPT` (scoped to `10.0.0.0/8` for IPv4 or `2401:4900::/32` for IPv6).
  - **IPv6 VoIP only:** Add `Allow-ICMPv6-voip` (`voip` input, essential ICMPv6 types including ND) so the Airtel BNG replies to Neighbor Discovery.
- **Local DNS (`DNS timeout 503` fix):** Rewrite `<IMS_DOMAIN>` (e.g. `dl.ims.airtel.in` / `mp.ims.airtel.in`) to `<OPENWRT_LAN_IP>` (or LAN GUA for IPv6) in AdGuard Home or `dnsmasq`.
