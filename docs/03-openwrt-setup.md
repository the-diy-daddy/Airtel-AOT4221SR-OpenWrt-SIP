# 03 — OpenWrt IPv4-Only Configuration

Adjust interface names (`wan`, `br-lan`, `lan1`–`lan3`), subnets, and placeholder values to match your router. See [`openwrt/openwrt-uci-example.sh`](../openwrt/openwrt-uci-example.sh) for a single script template.

---

## 1. Internet WAN (`pppoe-wan`, IPv4-only)

1. Disable IPv6 on `wan` and `lan` (`wan6` removed, `ra`/`dhcpv6` disabled).
2. Set `wan` to `pppoe` with your Airtel credentials, `peerdns='0'` (if using local DNS/AdGuard), `keepalive='5 30'`, and keep your `metric` (e.g. `10`) if using `mwan3`.
3. Verify:
   ```sh
   ifstatus wan
   ping -4 -I pppoe-wan -c 3 1.1.1.1
   ```
   *(If PPPoE times out waiting for PADO, run `tcpdump -e -i wan -c 10`; if `vlan 100` tags appear on the wire, change `wan` device to `wan.100`.)*

---

## 2. VoIP VLAN (`br-lan.660`) & Separate MAC Address

### Why a separate MAC is required
On many OpenWrt routers (such as `mediatek/filogic`), `wan` and `br-lan` share the same base MAC address by default. Because AOT-4221SR `LAN4` (`wan`) and `LAN3` (`br-lan.660`) are both bridged, seeing the **same MAC on two ports** causes switch/OLT MAC-table flapping—resulting in 1–3 second incoming audio dropouts while outgoing audio works fine.

Give `br-lan.660` a distinct locally administered MAC (e.g. increment the last byte of your `wan` MAC by 1):

```sh
uci set network.vlan660=bridge-vlan
uci set network.vlan660.device='br-lan'
uci set network.vlan660.vlan='660'
uci add_list network.vlan660.ports='lan1:t'
uci add_list network.vlan660.ports='lan2:t'
uci add_list network.vlan660.ports='lan3:t'

uci set network.voip_dev=device
uci set network.voip_dev.name='br-lan.660'
uci set network.voip_dev.macaddr='<VOIP_UNIQUE_MAC>'   # distinct from wan MAC!
```

Configure `voip` with static IPv4 and **no default gateway** (`defaultroute='0'`):

```sh
uci set network.voip=interface
uci set network.voip.device='br-lan.660'
uci set network.voip.proto='static'
uci set network.voip.ipaddr='<VOIP_WAN_IP>'            # e.g. 10.247.x.x
uci set network.voip.netmask='255.255.255.0'
uci set network.voip.defaultroute='0'
uci set network.voip.ipv6='0'
```

*(Note: Some Airtel regions may also bind ARP to the ONT's original `2_VOICE_R` MAC. If `10.x.x.1` fails ARP even with PVID 660 set, clone the ONT's VoIP WAN MAC from its sticker/Device Info page onto `voip_dev.macaddr`.)*

---

## 3. Static Routes for Airtel IMS (Safe with WireGuard `10.x`)

If you also run WireGuard tunnels in `10.x.x.x` (e.g. `10.2.0.0/24`), **do not** route all of `10.0.0.0/8` to `voip`. Route only the specific Airtel IMS subnets shown in your ONT Voice config + RTP media range via `<VOIP_GATEWAY>`:

- `<OUTBOUND_PROXY_SUBNET>` (e.g. `10.5.0.0/16` for `10.5.x.x` signaling + media)
- `<STANDBY_PROXY_SUBNET>` (e.g. `10.232.0.0/16`)
- `<PROXY_SERVER_SUBNET>` (e.g. `10.2.19.0/24` — avoids `10.2.0.0/24`)

Verify reachability from OpenWrt:
```sh
ping -4 -c 3 <VOIP_GATEWAY>
ping -4 -c 3 <OUTBOUND_PROXY>
ping -4 -c 3 <PROXY_SERVER>
```

---

## 4. `mwan3` & `pbr` Compatibility (If Installed)

- **`mwan3`:** Add `use_policy 'default'` rules for your Airtel IMS subnets **at the top of `/etc/config/mwan3`** (index `1`, above any `voip_wan` or `0.0.0.0/0` rules). Otherwise `mwan3` hijacks UDP `5060` and RTP out `pppoe-wan`.
- **`pbr`:** Append `voip` to `pbr.config.ignored_interface`.

---

## 5. Firewall (`fw4`)

1. Create zone `voip` (`masq='1'`, `input='REJECT'`, `output='ACCEPT'`, `forward='REJECT'`).
2. Allow forwarding `lan → voip`.
3. Add forward rule `Airtel-v4-media-voip2lan`: `voip → lan`, UDP `8000-65535`, `src_ip 10.0.0.0/8`, `ACCEPT` (for DNAT'd inbound RTP).
4. **If your `lan` zone has `input='REJECT'`**, add input rule `SIP-Relay-LAN`: `lan`, UDP `5060`, `ACCEPT` so softphones can reach the relay on `<OPENWRT_LAN_IP>:5060`.

---

## 6. Local DNS for `<IMS_DOMAIN>` (Fixes `DNS timeout 503`)

Softphones like Zoiper often query DNS for `<IMS_DOMAIN>` (e.g. `dl.ims.airtel.in`) even when Outbound Proxy is enabled. Internal `.ims.airtel.in` names do not exist on public DNS (`1.1.1.1`/`8.8.8.8`).

- **AdGuard Home:** **Filters → DNS rewrites** → `<IMS_DOMAIN>` → `<OPENWRT_LAN_IP>`
- **Or dnsmasq:**
  ```sh
  uci add_list dhcp.@dnsmasq[0].address='/<IMS_DOMAIN>/<OPENWRT_LAN_IP>'
  uci commit dhcp && service dnsmasq restart
  ```
