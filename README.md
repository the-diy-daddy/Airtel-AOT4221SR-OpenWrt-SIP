# Airtel Xstream Fiber — Universal SIP & Bridge Mode Guide on OpenWrt (Sercomm AOT-4221SR)

[![Platform](https://img.shields.io/badge/ONT-Sercomm%20AOT--4221SR-red)](#)
[![Router](https://img.shields.io/badge/Router-OpenWrt%20(fw4%20%2F%20nftables)-00B5E2)](#)
[![Stack](https://img.shields.io/badge/Stack-IPv4%20%26%20IPv6%20%2F%20Dual--Stack-success)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Universal guide and SIP relay to run your **Airtel Fiber Internet (VLAN 100)** and **Airtel Landline SIP account (VLAN 660)** through your own **OpenWrt** router (Zoiper, Linphone, Asterisk/FreePBX, Grandstream ATA, or AI voice agents).

Works across:
* **Both Airtel IMS regions:** IPv4-signaling (`10.x.x.x`, e.g., `dl.ims.airtel.in`) **and** IPv6-signaling (`2401:4900::/32`, e.g., `mp.ims.airtel.in`).
* **Any IP preference:** Dual-Stack (`IPv4/IPv6`) **or** IPv4-only Internet.
* **Any OpenWrt LAN topology:** Default non-VLAN `br-lan` (direct spare port) **or** VLAN-filtered `br-lan` + managed switch (`TL-SG108E`, etc.).
* **With or without Bridge Mode:** Covers both Full Dual-Bridge (recommended) and No-Bridge (Route Mode).

> [!NOTE]
> **How this relates to [`hiomkarpatel/airtel-sip-guide`](https://github.com/hiomkarpatel/airtel-sip-guide):**
> The upstream repo documents unlocking Zyxel ONTs and running an IPv6-only SIP relay. On a **Sercomm AOT-4221SR** with an editable UI, you skip Zyxel romfile decryption/patching, and [`tools/sip_relay.py`](tools/sip_relay.py) generalizes the upstream relay to auto-detect and handle **both IPv4 and IPv6** Airtel IMS lines.

---

## Table of Contents

1. [Is Bridge Mode Really Necessary?](#1-is-bridge-mode-really-necessary)
2. [Harvest Your Values & Check Your Region (IPv4 vs IPv6)](#2-harvest-your-values--check-your-region-ipv4-vs-ipv6)
3. [Path 1 — Without Bridge Mode (ONT Stays in Route Mode)](#3-path-1--without-bridge-mode-ont-stays-in-route-mode)
4. [Path 2 — Full Dual-Bridge Mode + OpenWrt (Recommended)](#4-path-2--full-dual-bridge-mode--openwrt-recommended)
   * [Step A: Configure the AOT-4221SR](#step-a-configure-the-aot-4221sr)
   * [Step B: Choose Your OpenWrt Wiring (No-VLAN vs VLAN-Filtered)](#step-b-choose-your-openwrt-wiring-no-vlan-vs-vlan-filtered)
   * [Step C: OpenWrt Configuration (Internet, VoIP, Routes, mwan3, Firewall)](#step-c-openwrt-configuration-internet-voip-routes-mwan3-firewall)
   * [Step D: Local DNS for Internal IMS Domain](#step-d-local-dns-for-internal-ims-domain)
5. [Universal SIP Relay & Persistence (`procd` + `sysupgrade`)](#5-universal-sip-relay--persistence-procd--sysupgrade)
6. [Softphone Configuration (Zoiper / Linphone)](#6-softphone-configuration-zoiper--linphone)
7. [Verification & Troubleshooting](#7-verification--troubleshooting)
8. [Credits & License](#8-credits--license)

---

## 1. Is Bridge Mode Really Necessary?

**Short answer: On IPv4-signaling lines, Bridge Mode is not strictly required *if* your ONT firmware lets you enable NAT and static routes on the Voice WAN. On IPv6-signaling lines (`2401:4900::/32`), Dual-Bridge + OpenWrt is required** (stock ONT firmware has no IPv6 masquerade/NPTv6 or Contact/SDP/Expires rewriting).

Even on IPv4 lines, **Full Dual-Bridge Mode is strongly recommended** whenever you use OpenWrt as your main router:

| Approach | RJ11 Desk Phone on ONT | OpenWrt Does PPPoE / SQM / WireGuard? | Region Support | Complexity & Caveats |
| :--- | :--- | :--- | :--- | :--- |
| **No Bridge (OpenWrt = Dumb AP)** | ✅ Works | ❌ No (ONT routes) | IPv4 IMS only | Simplest **only if** ONT lets you enable NAT + static routes on `2_VOICE_R`. |
| **No Bridge (OpenWrt = Router)** | ✅ Works | ⚠️ Double NAT | IPv4 IMS only | Double NAT breaks inbound ports/IPv6 PD unless DMZ is set; SIP behind Double NAT often causes one-way audio. |
| **Bridge Internet Only, Keep `2_VOICE_R` Routed** | ✅ Works | ✅ Yes (Internet) | IPv4 IMS only | Needs 2nd cable + OpenWrt↔ONT VoIP routing; softphone must use local port `5062` to avoid ONT SIP ALG clash. |
| **Full Dual Bridge (Internet + VoIP on OpenWrt)** *(Recommended)* | ❌ Stops working | ✅ **Full Control** | **IPv4 & IPv6 IMS** | Cleanest single-NAT/native-IPv6 architecture; zero ONT routing/SIP-ALG quirks; uses `sip_relay.py`. |

---

## 2. Harvest Your Values & Check Your Region (IPv4 vs IPv6)

Before changing **any** WAN mode on your AOT-4221SR, save a full backup (**Maintenance → Backup**) and record these values from **Network → WAN** and **Application → Voice**:

| Placeholder | Where to find on AOT-4221SR | Example (IPv4 Region) | Example (IPv6 Region) |
| :--- | :--- | :--- | :--- |
| `<PPPOE_USERNAME>` | `1_TR069_INTERNET_R` → `Username` | `01XXX_wifi@airtelbroadband.in` | same |
| `<PPPOE_PASSWORD>` | `1_TR069_INTERNET_R` → `Password` | `••••••••` | same |
| `<INTERNET_VLAN>` | `1_TR069_INTERNET_R` → `VLAN ID` | `100` (`PRI: 0`) | `100` (`PRI: 0`) |
| `<VOIP_WAN_IP>` | `2_VOICE_R` → WAN IP / IPv6 address | `10.247.x.133` / `255.255.255.0` | `2401:4900:...::.../117` |
| `<VOIP_GATEWAY>` | `2_VOICE_R` → WAN Gateway | `10.247.x.1` | `2401:4900:...::1` |
| `<VOIP_WAN_MAC>` | Status → WAN / Device Info / ONT sticker | *(optional on IPv4)* | **Required** (BNG binds v6 to MAC) |
| `<VOIP_VLAN>` | `2_VOICE_R` → `VLAN ID` | `660` (`PRI: 7`) | `660` (`PRI: 7`) |
| `<OUTBOUND_PROXY>` | Voice → `Outbound Proxy` | `10.5.x.x` (`:5060`) | `2401:4900:...` (`:5060`) |
| `<PROXY_SERVER>` | Voice → `Proxy Server` | `10.2.x.x` (`:5060`) | `2401:4900:...` |
| `<STANDBY_PROXY>` | Voice → `Secondary Outbound Proxy` | `10.232.x.x` (`:5060`) | `2401:4900:...` |
| `<IMS_DOMAIN>` | Voice → `Register Server` / `UserAgent Domain` | `dl.ims.airtel.in` | `mp.ims.airtel.in` |
| `<SIP_NUMBER>` | Line Setting → number part of `URI` | `+91XXXXXXXXXX` | `+91XXXXXXXXXX` |
| `<SIP_AUTH_URI>` | Line Setting → `AuthUserName` | `+91XXXXXXXXXX@dl.ims.airtel.in` | `+91XXXXXXXXXX@mp.ims.airtel.in` |
| `<SIP_PASSWORD>` | Line Setting → `AuthPassword` | `••••••••` | `••••••••` |

### How to tell which VoIP mode is yours
Look at **`<OUTBOUND_PROXY>`**:
* **`10.x.x.x`** → You are in an **IPv4-signaling region** (follow the **IPv4 VoIP** blocks below).
* **`2401:4900::/32`** → You are in an **IPv6-signaling region** (follow the **IPv6 VoIP** blocks below, and enable IPv6 Prefix Delegation on your LAN).

---

## 3. Path 1 — Without Bridge Mode (ONT Stays in Route Mode)

*(Applies to **IPv4-signaling regions only**.)* Use this if you want to keep the AOT-4221SR's RJ11 desk phone working and your ONT UI lets you enable **NAT** and add **Static Routes** on `2_VOICE_R`. *(If your ONT greys out NAT/routes for `VOICE`, use [Path 2](#4-path-2--full-dual-bridge-mode--openwrt-recommended).)*

### 3.1 Configure the AOT-4221SR (Route Mode)
1. **Enable NAT on `2_VOICE_R`:** Go to **Network → WAN → `2_VOICE_R`**, check **NAT**, and click **SAVE**.
2. **Add Static Routes on the AOT-4221SR:** Go to **Network → IP Routing / Routing** and add routes out of **`2_VOICE_R`** via **`<VOIP_GATEWAY>`**:
   * `10.5.0.0` / `255.255.0.0` → `<VOIP_GATEWAY>`
   * `10.2.0.0` / `255.255.0.0` → `<VOIP_GATEWAY>`
   * `10.232.0.0` / `255.255.0.0` → `<VOIP_GATEWAY>`
   *(Or a single `10.0.0.0 / 255.0.0.0` route if your LAN does not use `10.x.x.x`.)*
3. **Keep SIP ALG enabled** on the AOT-4221SR and do **not** add `5060`/RTP port-forwarding rules on `2_VOICE_R` (that breaks the ONT's RJ11 client).
4. **Verify directly on the AOT-4221SR:** Connect a PC/phone to the AOT-4221SR and run `ping <OUTBOUND_PROXY>`.

### 3.2 Connecting Your OpenWrt Router Without Bridge Mode
* **Option 1A — OpenWrt as a Dumb AP (Single NAT):**
  1. Disable DHCP on OpenWrt (`uci set dhcp.lan.ignore='1' && uci commit dhcp && service dnsmasq restart`), set OpenWrt's LAN IP inside the ONT subnet (e.g. `192.168.1.2`), and cable ONT LAN → OpenWrt **LAN**.
  2. Point your softphone to **Outbound Proxy = `<OUTBOUND_PROXY>:5060`**, **Local SIP Port = `5062`** (avoids ONT SIP ALG clash on `5060`), **STUN/ICE = OFF**, **rport = ON**.
* **Option 1B — OpenWrt as a Router (Double NAT):**
  1. Assign OpenWrt's WAN IP a static lease on the ONT (e.g. `192.168.225.2`) and place it in **DMZ** (helps Internet, not VoIP).
  2. Run `tools/sip_relay.py` on OpenWrt with `--addr <OPENWRT_WAN_IP>` and `--sbc <OUTBOUND_PROXY>` (or add a static route on the ONT back to OpenWrt's LAN and disable OpenWrt NAT for `10.0.0.0/8`), and point your softphone to `<OPENWRT_LAN_IP>:5060`.

---

## 4. Path 2 — Full Dual-Bridge Mode + OpenWrt (Recommended)

```text
Airtel Fiber ─► AOT-4221SR (Bridge Mode)
                  ├─ LAN4 (VLAN 100 untagged) ──► OpenWrt WAN (pppoe-wan, IPv4 / Dual-Stack)
                  └─ LAN3 (VLAN 660 untagged) ──► OpenWrt voip (Direct port OR Switch VLAN 660)
```

### Step A: Configure the AOT-4221SR

1. Connect a PC to `LAN1` or `LAN2` of the AOT-4221SR (not `LAN3`/`LAN4`).
2. **De-conflict & lock down:**
   * Set the AOT-4221SR LAN IP away from OpenWrt's LAN (e.g. `192.168.225.1`).
   * Disable Wi-Fi (`SSID1` and `SSIDAC1`).
   * Disable **TR-069** (or clear the ACS URL) under **Network → TR-069** so Airtel ACS cannot revert your bridge profiles.
3. **Bridge Internet (`1_TR069_INTERNET_R`):**
   * If you see `"LAN 4 has bind to other WAN interface"`, uncheck `LAN4` in all other `WAN Connection List` entries and **SAVE** first.
   * `Operation Mode`: **Bridge** | `Bind Ports`: **Only `LAN4`**
   * `Connection Type`: **PPP** | `IP Mode`: **`IPv4/IPv6`** *(or **`IPv4`** if you don't use IPv6)* | `Enable/Disable`: **Checked**
   * `Service`: **INTERNET** | `Bridge Mode`: **PPPoE_Bridged**
   * `Enable VLAN`: **Checked** | `VLAN ID`: **`100`** | `VLAN PRI`: **`0`** → **SAVE**
4. **Bridge VoIP (`2_VOICE_R` → saves as `2_OTHER_B`):**
   * `Operation Mode`: **Bridge** | `Bind Ports`: **Only `LAN3`**
   * `Connection Type`: **IP** | `IP Mode`: **`IPv4`** *(for v4 IMS)* or **`IPv6`** / **`IPv4/IPv6`** *(for v6 IMS)* | `Enable/Disable`: **Checked**
   * `Service`: **OTHER** | `Bridge Mode`: **IP_Bridged**
   * `Enable VLAN`: **Checked** | `VLAN ID`: **`660`** | `VLAN PRI`: **`7`** → **SAVE**

---

### Step B: Choose Your OpenWrt Wiring (No-VLAN vs VLAN-Filtered)

#### Case 1: Your OpenWrt setup does **NOT** use VLANs (default `br-lan` bridge)
* **Physical cabling:** AOT-4221SR `LAN4` → OpenWrt `WAN` | AOT-4221SR `LAN3` → a spare OpenWrt LAN port (e.g. `lan3`).
* **Remove `lan3` from `br-lan`:**  
  In LuCI (**Network → Interfaces → Devices → `br-lan` → Configure → Bridge ports**), uncheck **`lan3`** and save (or check `uci show network | grep -E "device|br-lan|ports"` and run `uci del_list network.@device[0].ports='lan3'`).
* Set `VOIP_DEV='lan3'` in Step C and skip the `bridge-vlan` `vlan660` block.

#### Case 2: Your OpenWrt setup **DOES** use VLANs (`option vlan_filtering '1'` on `br-lan`) + Managed Switch
* **Physical cabling:** AOT-4221SR `LAN4` → OpenWrt `WAN` | AOT-4221SR `LAN3` → Switch **Port 1** | Switch **Port 8** (trunk) → OpenWrt `br-lan`.
* **Managed Switch (`TP-Link TL-SG108E` example):**
  1. **VLAN → 802.1Q VLAN:** Create VLAN **`660`** (`voice`): **`Port 1` = Untagged**, **`Port 8` = Tagged**, all others = **Not Member**.
  2. Remove **`Port 1`** from VLAN **`1`** (and all other VLANs).
  3. **VLAN → 802.1Q PVID Setting:** Set **`Port 1` PVID = `660`**. *(Mandatory—otherwise VoIP ARP frames land in VLAN 1 and fail!)*
* Include the `bridge-vlan` `vlan660` block in Step C and set `VOIP_DEV='br-lan.660'`.

> [!NOTE]
> **Older OpenWrt (`swconfig` / `eth0`):** In **Network → Switch**, create VLAN `660` with CPU port **tagged** and your VoIP LAN port **untagged** (PVID `660`), and use `VOIP_DEV='eth0.660'`.

---

### Step C: OpenWrt Configuration (Internet, VoIP, Routes, `mwan3`, Firewall)

A parameterized template covering all modes lives in [`openwrt/openwrt-uci-example.sh`](openwrt/openwrt-uci-example.sh). Below are the exact pieces:

#### C1. Internet (`wan` + optional `wan6`)
```sh
uci -q delete network.wan.ipaddr
uci -q delete network.wan.netmask
uci -q delete network.wan.gateway
uci set network.wan.proto='pppoe'
uci set network.wan.username='<PPPOE_USERNAME>'
uci set network.wan.password='<PPPOE_PASSWORD>'
uci set network.wan.keepalive='5 30'
uci set network.wan.metric='10'
```
* **For Dual-Stack (`IPv4 + IPv6` Internet — required if your VoIP region is IPv6!):**
  ```sh
  uci set network.wan.ipv6='auto'
  uci set network.wan6=interface
  uci set network.wan6.device='@wan'
  uci set network.wan6.proto='dhcpv6'
  uci set network.wan6.reqprefix='auto'
  uci set dhcp.lan.ra='server'
  uci set dhcp.lan.dhcpv6='server'
  uci set dhcp.lan.ra_default='1'
  ```
* **Or for IPv4-only Internet:**
  ```sh
  uci -q delete network.wan6
  uci set network.wan.ipv6='0'
  uci set network.lan.ipv6='0'
  uci set dhcp.lan.ra='disabled'
  uci set dhcp.lan.dhcpv6='disabled'
  ```

#### C2. VoIP Device (`br-lan.660` or `lan3`) + Distinct MAC Address
> [!IMPORTANT]
> **MAC Rule:**
> * **IPv6-signaling regions:** Set `macaddr` to the exact **VoIP WAN MAC (`<VOIP_WAN_MAC>`)** Airtel provisioned for your line (BNG binds IPv6 to it).
> * **IPv4-signaling regions:** Even if Airtel doesn't enforce MAC binding, **always give `voip_dev` a different MAC from `wan`** (e.g. increment the last byte of `ip link show wan` by 1) so the AOT-4221SR does not flap MAC tables between `LAN4` and `LAN3`!

```sh
# ONLY if using Case 2 (VLAN-filtered br-lan):
uci set network.vlan660=bridge-vlan
uci set network.vlan660.device='br-lan'
uci set network.vlan660.vlan='660'
uci add_list network.vlan660.ports='lan1:t'
uci add_list network.vlan660.ports='lan2:t'
uci add_list network.vlan660.ports='lan3:t'

uci set network.voip_dev=device
uci set network.voip_dev.name='br-lan.660'    # or 'lan3' if Case 1 (no VLANs)
uci set network.voip_dev.macaddr='<VOIP_MAC>'

uci set network.voip=interface
uci set network.voip.device='br-lan.660'      # match voip_dev.name
uci set network.voip.proto='static'
uci set network.voip.defaultroute='0'
```

Now apply **either** the **IPv4 VoIP** or **IPv6 VoIP** L3 block:

* **Option 1 — IPv4-Signaling Region (`<OUTBOUND_PROXY>` is `10.x.x.x`):**
  *(Uses narrow routes to avoid colliding with `10.x` WireGuard tunnels.)*
  ```sh
  uci set network.voip.ipaddr='<VOIP_WAN_IP>'
  uci set network.voip.netmask='255.255.255.0'
  uci set network.voip.ipv6='0'

  uci set network.voip_r1=route
  uci set network.voip_r1.interface='voip'
  uci set network.voip_r1.target='<OUTBOUND_PROXY_SUBNET>'   # e.g. 10.5.0.0/16
  uci set network.voip_r1.gateway='<VOIP_GATEWAY>'

  uci set network.voip_r2=route
  uci set network.voip_r2.interface='voip'
  uci set network.voip_r2.target='<STANDBY_PROXY_SUBNET>'    # e.g. 10.232.0.0/16
  uci set network.voip_r2.gateway='<VOIP_GATEWAY>'

  uci set network.voip_r3=route
  uci set network.voip_r3.interface='voip'
  uci set network.voip_r3.target='<PROXY_SERVER_SUBNET>'     # e.g. 10.2.19.0/24
  uci set network.voip_r3.gateway='<VOIP_GATEWAY>'
  ```
* **Option 2 — IPv6-Signaling Region (`<OUTBOUND_PROXY>` is `2401:4900::/32`):**
  ```sh
  uci add_list network.voip.ip6addr='<VOIP_WAN_IPv6>/<PREFIX_LEN>'

  uci set network.voip_r6=route6
  uci set network.voip_r6.interface='voip'
  uci set network.voip_r6.target='<SBC_IPv6_PREFIX>'         # e.g. 2401:4900:.../48
  uci set network.voip_r6.gateway='<VOIP_GATEWAY_IPv6>'
  ```

Commit network & DHCP: `uci commit network && uci commit dhcp`.

#### C3. `mwan3` & `pbr` Compatibility (If Installed)
If you use **`mwan3`** (multi-WAN) on an IPv4 VoIP line, insert `default` bypass rules **at index 1** of `/etc/config/mwan3` (above `voip_wan` / `0.0.0.0/0` rules) so `mwan3` does not send VoIP out `pppoe-wan`:
```sh
uci set mwan3.airtel_ims_1=rule
uci set mwan3.airtel_ims_1.dest_ip='<OUTBOUND_PROXY_SUBNET>'
uci set mwan3.airtel_ims_1.family='ipv4'
uci set mwan3.airtel_ims_1.use_policy='default'
uci reorder mwan3.airtel_ims_1=1
# Repeat for <STANDBY_PROXY_SUBNET> and <PROXY_SERVER_SUBNET>, then:
uci commit mwan3
```
If using **`pbr`**: `uci add_list pbr.config.ignored_interface='voip' && uci commit pbr`.

#### C4. Firewall (`fw4`)
```sh
uci set firewall.voip_zone=zone
uci set firewall.voip_zone.name='voip'
uci -q delete firewall.voip_zone.network
uci add_list firewall.voip_zone.network='voip'
uci set firewall.voip_zone.input='REJECT'
uci set firewall.voip_zone.output='ACCEPT'
uci set firewall.voip_zone.forward='REJECT'
uci set firewall.voip_zone.masq='1'
# For IPv6-signaling VoIP, ALSO enable masq6:
# uci set firewall.voip_zone.masq6='1'

uci set firewall.lan_voip=forwarding
uci set firewall.lan_voip.src='lan'
uci set firewall.lan_voip.dest='voip'

# Required if your lan zone has input='REJECT'
uci set firewall.allow_sip_lan=rule
uci set firewall.allow_sip_lan.name='SIP-Relay-LAN'
uci set firewall.allow_sip_lan.src='lan'
uci set firewall.allow_sip_lan.proto='udp'
uci set firewall.allow_sip_lan.dest_port='5060'
uci set firewall.allow_sip_lan.target='ACCEPT'
```
* **If IPv4 VoIP:** add inbound RTP forward rule:
  ```sh
  uci set firewall.voip_media4=rule
  uci set firewall.voip_media4.name='Airtel-v4-media-voip2lan'
  uci set firewall.voip_media4.src='voip'
  uci set firewall.voip_media4.dest='lan'
  uci set firewall.voip_media4.proto='udp'
  uci set firewall.voip_media4.src_ip='10.0.0.0/8'
  uci set firewall.voip_media4.dest_port='8000-65535'
  uci set firewall.voip_media4.target='ACCEPT'
  ```
* **If IPv6 VoIP:** add `Allow-ICMPv6-voip` (required for Neighbor Discovery with Airtel BNG) + `Airtel-v6-media-voip2lan` (see [`openwrt/openwrt-uci-example.sh`](openwrt/openwrt-uci-example.sh)).

Commit & restart services:
```sh
uci commit firewall
service network restart && sleep 3 && service odhcpd restart
[ -x /etc/init.d/mwan3 ] && service mwan3 restart
[ -x /etc/init.d/pbr ] && service pbr restart
service firewall restart
```

---

### Step D: Local DNS for Internal IMS Domain

Softphones like Zoiper query DNS for `<IMS_DOMAIN>` (e.g. `dl.ims.airtel.in` or `mp.ims.airtel.in`) even when Outbound Proxy is enabled, causing **`DNS timeout (503)`** on public DNS.

* **AdGuard Home:** **Filters → DNS rewrites** → `<IMS_DOMAIN>` → `<OPENWRT_LAN_IP>` *(or LAN GUA for IPv6)*.
* **dnsmasq:**
  ```sh
  uci add_list dhcp.@dnsmasq[0].address='/<IMS_DOMAIN>/<OPENWRT_LAN_IP>'
  uci commit dhcp && service dnsmasq restart
  ```

---

## 5. Universal SIP Relay & Persistence (`procd` + `sysupgrade`)

Install Python on OpenWrt (`apk add python3-light` on 25.12+, or `opkg update && opkg install python3-light` on older releases) and copy [`tools/sip_relay.py`](tools/sip_relay.py) to `/root/sip_relay.py`.

### Test interactively
```sh
# IPv4-signaling region:
python3 /root/sip_relay.py --sbc <OUTBOUND_PROXY> --addr <VOIP_WAN_IP> --lan-ip <OPENWRT_LAN_IP>

# IPv6-signaling region:
python3 /root/sip_relay.py --sbc <OUTBOUND_PROXY_V6> --addr <VOIP_WAN_IPv6>
```

### Persist as a `procd` Service (`/etc/init.d/sip_relay`)
Use [`openwrt/sip_relay.init`](openwrt/sip_relay.init), set `MODE="v4"` or `MODE="v6"` + your values, then run:
```sh
chmod +x /etc/init.d/sip_relay
/etc/init.d/sip_relay enable
/etc/init.d/sip_relay start
```

### Preserve Across Firmware Upgrades (`/etc/sysupgrade.conf`)
```sh
grep -qxF '/root/sip_relay.py' /etc/sysupgrade.conf || echo '/root/sip_relay.py' >> /etc/sysupgrade.conf
grep -qxF '/etc/init.d/sip_relay' /etc/sysupgrade.conf || echo '/etc/init.d/sip_relay' >> /etc/sysupgrade.conf
grep -qxF '/etc/rc.d/S99sip_relay' /etc/sysupgrade.conf || echo '/etc/rc.d/S99sip_relay' >> /etc/sysupgrade.conf

sysupgrade -l | grep sip_relay
```
*(Remember to reinstall `python3-light` or include it in Attended Sysupgrade after flashing a firmware upgrade.)*

---

## 6. Softphone Configuration (Zoiper / Linphone)

| Setting | IPv4-Signaling Region | IPv6-Signaling Region |
| :--- | :--- | :--- |
| **Domain / Registrar** | `<IMS_DOMAIN>` *(e.g. `dl.ims.airtel.in`)* | `<IMS_DOMAIN>` *(e.g. `mp.ims.airtel.in`)* |
| **User name** | `<SIP_NUMBER>` *(number only)* | `<SIP_NUMBER>` *(number only)* |
| **Auth Username** | `<SIP_AUTH_URI>` *(full URI)* | `<SIP_AUTH_URI>` *(full URI)* |
| **Password** | `<SIP_PASSWORD>` | `<SIP_PASSWORD>` |
| **Outbound Proxy** | **ON** → `<OPENWRT_LAN_IP>:5060` | **ON** → `[<OPENWRT_LAN_GUA>]:5060` |
| **Transport** | `UDP` | `UDP` |
| **STUN / ICE** | **OFF** | **OFF** |
| **Use rport** | **ON** | **ON** |
| **DTMF Mode** | `SIP INFO` *(fallback RFC2833 payload `97`)* | `SIP INFO` / RFC2833 |
| **Audio Codecs** | **`G.711 A-law` + `G.711 u-law` ONLY** | **`G.711 A-law` + `G.711 u-law` ONLY** |
| **Registration Expiry** | `3600` | `3600` |

---

## 7. Verification & Troubleshooting

### Quick Health Checks
```sh
ifstatus wan && ping -4 -I pppoe-wan -c 2 1.1.1.1   # Internet up
ping -c 2 <OUTBOUND_PROXY>                         # SBC reachable (use ping -6 for v6)
ps w | grep sip_relay                              # Single procd-managed process
nft list table ip siprelay 2>/dev/null || nft list table inet siprelay
logread | grep -E "sip relay|dnat|sbc media"
```

### Troubleshooting Cheat Sheet

| Symptom | Likely Cause | Fix |
| :--- | :--- | :--- |
| `LAN X has bind to other WAN interface` | Port bound in another WAN profile | Uncheck that LAN port on all other `WAN Connection List` entries and save first |
| Gateway unreachable (`FAILED` in `ip neigh`) | Missing switch PVID `660`, tagged frames on wire, or MAC lock | Set switch Port 1 PVID=`660` & remove from VLAN 1; check `tcpdump -e`; clone ONT VoIP MAC onto `voip_dev` |
| `DNS timeout (503)` in Zoiper | `<IMS_DOMAIN>` fails public DNS lookup | Add `<IMS_DOMAIN> → <OPENWRT_LAN_IP>` rewrite in AdGuard Home / `dnsmasq` |
| `423 Interval Too Brief` | Client sends `Expires: 60` | Route SIP through `sip_relay.py` (forces `Expires: 3600`) |
| `423 User Unknown` | Auth Username / User name split mismatch | Number-only in **User name**, full URI in **Auth Username** (or vice versa) |
| Outgoing audio OK, incoming drops 1–3 s | Shared MAC on `wan` & `voip` causing ONT MAC flap; or `G.722`/`G.729` | Give `voip_dev` a distinct MAC; use **only `G.711 A/u-law`**; verify against a continuous `1800` IVR |
| Zero / one-way audio | Missing `sbc media ip` route, `mwan3` hijack, missing `masq`/`masq6` or `Allow-ICMPv6-voip` | Check `sbc media ip:` in `logread`; add route + `mwan3` `default` bypass at index 1; verify `nft` DNAT rule |

---

## 8. Credits & License

* Built upon [`hiomkarpatel/airtel-sip-guide`](https://github.com/hiomkarpatel/airtel-sip-guide) and community Airtel Fiber research — see [CREDITS.md](CREDITS.md).
* Licensed under the [MIT License](LICENSE).

> [!CAUTION]
> Personal use on your own equipment and line only. Never share your SIP/PPPoE credentials, and never rely on a softphone for emergency (`112`) calls.
