# Airtel Xstream Fiber — IPv4 SIP & Bridge Mode on OpenWrt (Sercomm AOT-4221SR)

[![Platform](https://img.shields.io/badge/ONT-Sercomm%20AOT--4221SR-red)](#)
[![Router](https://img.shields.io/badge/Router-OpenWrt%20(fw4%20%2F%20nftables)-00B5E2)](#)
[![Protocol](https://img.shields.io/badge/Stack-IPv4%20Only-success)](#)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)

Complete guide and IPv4 SIP relay to run your **Airtel Fiber Internet (VLAN 100)** and **Airtel Landline SIP account (VLAN 660)** through your own **OpenWrt** router (Zoiper, Linphone, Asterisk/FreePBX, Grandstream ATA, or AI voice agents).

> [!NOTE]
> **How this differs from [`hiomkarpatel/airtel-sip-guide`](https://github.com/hiomkarpatel/airtel-sip-guide):**
> * The upstream repo targets **Zyxel ONTs** (which require SSH/romfile decryption & shadow-tree patching) and **IPv6-signaling** Airtel IMS circles (`2401:4900::/32`).
> * On a **Sercomm AOT-4221SR** with an unlocked/editable UI in an **IPv4-signaling** Airtel circle (e.g., Delhi NCR `dl.ims.airtel.in`), you **skip all Zyxel unlock/romfile scripts** and use [`tools/sip_relay_v4.py`](tools/sip_relay_v4.py) instead of the IPv6-only `sip_relay_generic.py`.

---

## Table of Contents

1. [Is Bridge Mode Really Necessary?](#1-is-bridge-mode-really-necessary)
2. [Harvest Your Values First](#2-harvest-your-values-first)
3. [Path 1 — Without Bridge Mode (ONT Stays in Route Mode)](#3-path-1--without-bridge-mode-ont-stays-in-route-mode)
4. [Path 2 — Full Dual-Bridge Mode + OpenWrt (Recommended)](#4-path-2--full-dual-bridge-mode--openwrt-recommended)
   * [Step A: Configure the AOT-4221SR](#step-a-configure-the-aot-4221sr)
   * [Step B: Choose Your OpenWrt Wiring (No-VLAN vs VLAN-Filtered)](#step-b-choose-your-openwrt-wiring-no-vlan-vs-vlan-filtered)
   * [Step C: OpenWrt Commands (PPPoE, VoIP, Routes, mwan3, Firewall)](#step-c-openwrt-commands-pppoe-voip-routes-mwan3-firewall)
   * [Step D: Local DNS for Internal IMS Domain](#step-d-local-dns-for-internal-ims-domain)
5. [SIP Relay Setup & Persistence (`procd` + `sysupgrade`)](#5-sip-relay-setup--persistence-procd--sysupgrade)
6. [Softphone Configuration (Zoiper / Linphone)](#6-softphone-configuration-zoiper--linphone)
7. [Verification & Troubleshooting](#7-verification--troubleshooting)
8. [Credits & License](#8-credits--license)

---

## 1. Is Bridge Mode Really Necessary?

**Short answer: No — not strictly on IPv4-signaling Airtel lines, *if* your ONT firmware lets you edit NAT and static routes on the Voice WAN.** However, **Dual-Bridge Mode is still strongly recommended** if you use OpenWrt as your primary router.

| Approach | RJ11 Desk Phone on ONT | OpenWrt Does PPPoE / SQM / WireGuard? | NAT Layers | Complexity & Caveats |
| :--- | :--- | :--- | :--- | :--- |
| **No Bridge (OpenWrt = Dumb AP)** | ✅ Works | ❌ No (ONT routes everything) | Single NAT | Easiest **only if** ONT lets you enable NAT + static routes on `2_VOICE_R`. |
| **No Bridge (OpenWrt = Router)** | ✅ Works | ⚠️ Partial (Double NAT) | **Double NAT** | Breaks inbound ports/IPv6 PD unless DMZ is set; VoIP behind Double NAT often causes one-way audio. |
| **Bridge Internet Only (`1_TR069`), Keep `2_VOICE_R` Routed** | ✅ Works | ✅ Yes (Internet) | Single (Net) / Double (VoIP) | Needs 2nd cable + OpenWrt↔ONT VoIP routing; softphone must use port `5062` to avoid ONT SIP ALG clash. |
| **Full Dual Bridge (Internet + VoIP on OpenWrt)** *(Recommended)* | ❌ Stops working | ✅ **Full Control** | **Single NAT** | Cleanest architecture; zero ONT routing/SIP-ALG quirks; requires an IPv4 relay (`sip_relay_v4.py`). |

---

## 2. Harvest Your Values First

Before changing **any** WAN mode on your AOT-4221SR, export a full backup (**Maintenance → Backup**) and write down these exact values from **Network → WAN** and **Application → Voice**:

| Placeholder | Where to find on AOT-4221SR | Example |
| :--- | :--- | :--- |
| `<PPPOE_USERNAME>` | `1_TR069_INTERNET_R` → `Username` | `01XXXXXXXXX_wifi@airtelbroadband.in` |
| `<PPPOE_PASSWORD>` | `1_TR069_INTERNET_R` → `Password` | `••••••••••••` |
| `<INTERNET_VLAN>` | `1_TR069_INTERNET_R` → `VLAN ID` | `100` (`PRI: 0`) |
| `<VOIP_WAN_IP>` | `2_VOICE_R` → `WAN IP Address` | `10.247.x.133` |
| `<VOIP_NETMASK>` | `2_VOICE_R` → `WAN IP Netmask` | `255.255.255.0` |
| `<VOIP_GATEWAY>` | `2_VOICE_R` → `WAN Gateway` | `10.247.x.1` |
| `<VOIP_VLAN>` | `2_VOICE_R` → `VLAN ID` | `660` (`PRI: 7`) |
| `<OUTBOUND_PROXY>` | Voice Setting → `Outbound Proxy` | `10.5.x.x` (port `5060`) |
| `<PROXY_SERVER>` | Voice Setting → `Proxy Server` | `10.2.x.x` (port `5060`) |
| `<STANDBY_PROXY>` | Voice Setting → `Secondary Outbound Proxy` | `10.232.x.x` (port `5060`) |
| `<IMS_DOMAIN>` | Voice Setting → `Register Server` / `UserAgent Domain` | `dl.ims.airtel.in` |
| `<SIP_NUMBER>` | Line Setting → number portion of `URI` | `+91XXXXXXXXXX` |
| `<SIP_AUTH_URI>` | Line Setting → `AuthUserName` | `+91XXXXXXXXXX@dl.ims.airtel.in` |
| `<SIP_PASSWORD>` | Line Setting → `AuthPassword` | `•••••••••••` |

---

## 3. Path 1 — Without Bridge Mode (ONT Stays in Route Mode)

Use this path **only** if you want to keep the AOT-4221SR's built-in RJ11 desk phone working and your ONT UI allows toggling **NAT** and adding **Static Routes** for `2_VOICE_R`. *(Note: some carrier firmware builds grey out NAT or static routes for `VOICE`-service WANs—if yours blocks this, use [Path 2](#4-path-2--full-dual-bridge-mode--openwrt-recommended).)*

### 3.1 Configure the AOT-4221SR (Route Mode)
1. **Enable NAT on `2_VOICE_R`:** Go to **Network → WAN → `2_VOICE_R`**, check **NAT**, and click **SAVE**.
2. **Add Static Routes on the AOT-4221SR:** Go to **Network → IP Routing / Routing** and add routes pointing Airtel's IMS/RTP subnets out of **`2_VOICE_R`** via **`<VOIP_GATEWAY>`**:
   * Destination `10.5.0.0` / Mask `255.255.0.0` → Gateway `<VOIP_GATEWAY>` (`<OUTBOUND_PROXY>` + RTP)
   * Destination `10.2.0.0` / Mask `255.255.0.0` → Gateway `<VOIP_GATEWAY>` (`<PROXY_SERVER>`)
   * Destination `10.232.0.0` / Mask `255.255.0.0` → Gateway `<VOIP_GATEWAY>` (`<STANDBY_PROXY>`)
   *(Or a single `10.0.0.0 / 255.0.0.0` route if your LAN does not use `10.x.x.x`.)*
3. **Keep SIP ALG enabled** on the AOT-4221SR and do **not** add port-forwarding rules for `5060`/RTP on `2_VOICE_R` (that breaks the ONT's own RJ11 client).
4. **Verify directly on the AOT-4221SR:** Connect a PC/phone directly to the AOT-4221SR and run:
   ```sh
   ping <OUTBOUND_PROXY>
   ping <PROXY_SERVER>
   ```

### 3.2 Connecting Your OpenWrt Router Without Bridge Mode
* **Option 1A — OpenWrt as a Dumb AP (No Double NAT):**
  1. Disable DHCP on OpenWrt's `lan` (`uci set dhcp.lan.ignore='1' && uci commit dhcp && service dnsmasq restart`).
  2. Set OpenWrt's `lan` IP inside the AOT-4221SR subnet (e.g. `192.168.1.2` if ONT is `192.168.1.1`) and plug AOT-4221SR LAN into an OpenWrt **LAN** port.
  3. Point your softphone directly to **Outbound Proxy = `<OUTBOUND_PROXY>:5060`**, **Local SIP Port = `5062`** (bypasses ONT SIP ALG clash on `5060`), **STUN/ICE = OFF**, **rport = ON**.
* **Option 1B — OpenWrt as a Router (Double NAT):**
  1. On the AOT-4221SR, assign OpenWrt's WAN IP a static lease (e.g. `192.168.225.2`) and place it in **DMZ** (helps Internet, not VoIP).
  2. On OpenWrt, run [`tools/sip_relay_v4.py`](tools/sip_relay_v4.py) pointing `--addr` to OpenWrt's WAN IP (`192.168.225.2`) and `--sbc` to `<OUTBOUND_PROXY>`, or add a static route on the AOT-4221SR back to OpenWrt's LAN subnet and disable OpenWrt NAT for `10.0.0.0/8`.
  3. Point your softphone to `<OPENWRT_LAN_IP>:5060`.

---

## 4. Path 2 — Full Dual-Bridge Mode + OpenWrt (Recommended)

```text
Airtel Fiber ─► AOT-4221SR (Bridge Mode)
                  ├─ LAN4 (VLAN 100 untagged) ──► OpenWrt WAN (pppoe-wan, IPv4)
                  └─ LAN3 (VLAN 660 untagged) ──► OpenWrt voip (Direct port OR Switch VLAN 660)
```

### Step A: Configure the AOT-4221SR

1. Connect a PC to `LAN1` or `LAN2` of the AOT-4221SR (not `LAN3`/`LAN4`).
2. **De-conflict & lock down:**
   * Set the AOT-4221SR LAN IP away from OpenWrt's LAN (e.g. `192.168.225.1`).
   * Disable Wi-Fi (`SSID1` and `SSIDAC1`).
   * Disable **TR-069** (or clear the ACS URL) under **Network → TR-069** so Airtel ACS does not overwrite your bridge settings.
3. **Bridge Internet (`1_TR069_INTERNET_R`):**
   * If you get `"LAN 4 has bind to other WAN interface"`, check every other entry in `WAN Connection List`, uncheck `LAN4` there, and **SAVE** first.
   * `Operation Mode`: **Bridge** | `Bind Ports`: **Only `LAN4`**
   * `Connection Type`: **PPP** | `IP Mode`: **IPv4** | `Enable/Disable`: **Checked**
   * `Service`: **INTERNET** | `Bridge Mode`: **PPPoE_Bridged**
   * `Enable VLAN`: **Checked** | `VLAN ID`: **`100`** | `VLAN PRI`: **`0`** → **SAVE**
4. **Bridge VoIP (`2_VOICE_R` → saves as `2_OTHER_B`):**
   * `Operation Mode`: **Bridge** | `Bind Ports`: **Only `LAN3`**
   * `Connection Type`: **IP** | `IP Mode`: **IPv4** | `Enable/Disable`: **Checked**
   * `Service`: **OTHER** | `Bridge Mode`: **IP_Bridged**
   * `Enable VLAN`: **Checked** | `VLAN ID`: **`660`** | `VLAN PRI`: **`7`** → **SAVE**

---

### Step B: Choose Your OpenWrt Wiring (No-VLAN vs VLAN-Filtered)

Pick **whichever** matches your existing `/etc/config/network`:

#### Case 1: Your OpenWrt setup does **NOT** use VLANs (default `br-lan` bridge)
* **Physical cabling:**
  * AOT-4221SR **`LAN4`** → OpenWrt **`WAN`**
  * AOT-4221SR **`LAN3`** → a free OpenWrt LAN port (e.g. **`lan3`**)
* **Remove `lan3` from `br-lan`:**
  In LuCI (**Network → Interfaces → Devices → `br-lan` → Configure → Bridge ports**), uncheck **`lan3`** and save (or via CLI after checking `uci show network`):
  ```sh
  # Check which @device[...] index is br-lan first:
  uci show network | grep -E "device|br-lan|ports"
  # Remove lan3 from that device (example if index 0 is br-lan):
  uci del_list network.@device[0].ports='lan3'
  ```
* In Step C below, set `VOIP_DEV='lan3'` and **skip** the `bridge-vlan` `vlan660` block.

#### Case 2: Your OpenWrt setup **DOES** use VLANs (`option vlan_filtering '1'` on `br-lan`) + Managed Switch
* **Physical cabling:**
  * AOT-4221SR **`LAN4`** → OpenWrt **`WAN`**
  * AOT-4221SR **`LAN3`** → Managed Switch **Port 1**
  * Managed Switch **Port 8** (existing trunk) → OpenWrt **`br-lan`** (`lan1`/`lan2`/`lan3`)
* **Managed Switch (`TP-Link TL-SG108E` example):**
  1. **VLAN → 802.1Q VLAN:** Create VLAN **`660`** (`voice`): **`Port 1` = Untagged**, **`Port 8` = Tagged**, all others = **Not Member**.
  2. Remove **`Port 1`** from VLAN **`1`** (and all other VLANs).
  3. **VLAN → 802.1Q PVID Setting:** Set **`Port 1` PVID = `660`**. *(Without this, VoIP ARP packets enter VLAN 1 and fail!)*
* In Step C below, include the `bridge-vlan` `vlan660` block and set `VOIP_DEV='br-lan.660'`.

> [!NOTE]
> **What if your OpenWrt router uses `eth0`/`swconfig` (older OpenWrt 19.07/21.02) instead of DSA?**
> Create a switch VLAN `660` in **Network → Switch** with the CPU port **tagged** and your VoIP LAN port **untagged** (PVID `660`), and use `eth0.660` as `VOIP_DEV`.

---

### Step C: OpenWrt Commands (PPPoE, VoIP, Routes, `mwan3`, Firewall)

> [!IMPORTANT]
> **Two critical gotchas already baked into these commands:**
> 1. **Separate MAC address (`<VOIP_UNIQUE_MAC>`):** Many OpenWrt boards assign the exact same MAC to `wan` and `br-lan`. Seeing the same MAC on both bridged ONT ports (`LAN4` and `LAN3`) causes **MAC-table flapping**—making incoming RTP audio drop out for 1–3 seconds at a time while outgoing audio stays clear. Always give `<VOIP_DEV>` its own MAC (e.g., flip the last hex digit of your `wan` MAC from `:94` to `:95`).
> 2. **Narrow static routes + `mwan3` bypass:** If you run WireGuard in `10.x.x.x` (e.g., `10.2.0.0/24`), do **not** route `10.0.0.0/8` to `voip`. Route only your Airtel IMS `/16` or `/24` blocks, and put matching `use_policy 'default'` rules at **index 1** of `mwan3` so `mwan3` doesn't send SIP/RTP out `pppoe-wan`.

Run on OpenWrt SSH (replace `<...>` placeholders, or use [`openwrt/openwrt-uci-example.sh`](openwrt/openwrt-uci-example.sh)):

```sh
# === VARIABLES TO FILL IN ===
PPPOE_USER="<PPPOE_USERNAME>"
PPPOE_PASS="<PPPOE_PASSWORD>"
VOIP_DEV="br-lan.660"                  # Use 'lan3' if Case 1 (no VLANs)
VOIP_MAC="<VOIP_UNIQUE_MAC>"           # Distinct from `ip link show wan` MAC (e.g. increment last byte)
VOIP_IP="<VOIP_WAN_IP>"                # e.g. 10.247.x.133
VOIP_GW="<VOIP_GATEWAY>"               # e.g. 10.247.x.1
SBC_SUBNET="<OUTBOUND_PROXY_SUBNET>"   # e.g. 10.5.0.0/16
STBY_SUBNET="<STANDBY_PROXY_SUBNET>"   # e.g. 10.232.0.0/16
PROXY_SUBNET="<PROXY_SERVER_SUBNET>"   # e.g. 10.2.19.0/24

# 1. Disable IPv6 on WAN & LAN
uci -q delete network.wan6
uci set network.wan.ipv6='0'
uci set network.lan.ipv6='0'
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'

# 2. Internet PPPoE (IPv4 only; metric 10 preserves mwan3 compatibility)
uci -q delete network.wan.ipaddr
uci -q delete network.wan.netmask
uci -q delete network.wan.gateway
uci set network.wan.proto='pppoe'
uci set network.wan.username="$PPPOE_USER"
uci set network.wan.password="$PPPOE_PASS"
uci set network.wan.peerdns='0'
uci set network.wan.keepalive='5 30'
uci set network.wan.metric='10'

# 3. ONLY IF USING CASE 2 (VLAN-filtered br-lan): add VLAN 660
uci set network.vlan660=bridge-vlan
uci set network.vlan660.device='br-lan'
uci set network.vlan660.vlan='660'
uci add_list network.vlan660.ports='lan1:t'
uci add_list network.vlan660.ports='lan2:t'
uci add_list network.vlan660.ports='lan3:t'

# 4. VoIP device MAC + static IPv4 + narrow IMS routes (no default route)
uci set network.voip_dev=device
uci set network.voip_dev.name="$VOIP_DEV"
uci set network.voip_dev.macaddr="$VOIP_MAC"

uci set network.voip=interface
uci set network.voip.device="$VOIP_DEV"
uci set network.voip.proto='static'
uci set network.voip.ipaddr="$VOIP_IP"
uci set network.voip.netmask='255.255.255.0'
uci set network.voip.defaultroute='0'
uci set network.voip.ipv6='0'

uci set network.voip_r1=route
uci set network.voip_r1.interface='voip'
uci set network.voip_r1.target="$SBC_SUBNET"
uci set network.voip_r1.gateway="$VOIP_GW"

uci set network.voip_r2=route
uci set network.voip_r2.interface='voip'
uci set network.voip_r2.target="$STBY_SUBNET"
uci set network.voip_r2.gateway="$VOIP_GW"

uci set network.voip_r3=route
uci set network.voip_r3.interface='voip'
uci set network.voip_r3.target="$PROXY_SUBNET"
uci set network.voip_r3.gateway="$VOIP_GW"

uci commit network
uci commit dhcp

# 5. Bypass mwan3 (only if mwan3 is installed)
if uci -q get mwan3.globals >/dev/null 2>&1; then
  for i in 1 2 3; do uci -q delete mwan3.airtel_ims_$i; done
  uci set mwan3.airtel_ims_1=rule
  uci set mwan3.airtel_ims_1.dest_ip="$SBC_SUBNET"
  uci set mwan3.airtel_ims_1.family='ipv4'
  uci set mwan3.airtel_ims_1.use_policy='default'
  uci reorder mwan3.airtel_ims_1=1

  uci set mwan3.airtel_ims_2=rule
  uci set mwan3.airtel_ims_2.dest_ip="$STBY_SUBNET"
  uci set mwan3.airtel_ims_2.family='ipv4'
  uci set mwan3.airtel_ims_2.use_policy='default'
  uci reorder mwan3.airtel_ims_2=1

  uci set mwan3.airtel_ims_3=rule
  uci set mwan3.airtel_ims_3.dest_ip="$PROXY_SUBNET"
  uci set mwan3.airtel_ims_3.family='ipv4'
  uci set mwan3.airtel_ims_3.use_policy='default'
  uci reorder mwan3.airtel_ims_3=1
  uci commit mwan3
fi

# 6. Ignore voip in pbr (only if pbr is installed)
if uci -q get pbr.config >/dev/null 2>&1; then
  uci add_list pbr.config.ignored_interface='voip'
  uci commit pbr
fi

# 7. Firewall: voip zone (masq=1) + lan->voip + inbound RTP + LAN->router UDP 5060
uci set firewall.voip_zone=zone
uci set firewall.voip_zone.name='voip'
uci -q delete firewall.voip_zone.network
uci add_list firewall.voip_zone.network='voip'
uci set firewall.voip_zone.input='REJECT'
uci set firewall.voip_zone.output='ACCEPT'
uci set firewall.voip_zone.forward='REJECT'
uci set firewall.voip_zone.masq='1'

uci set firewall.lan_voip=forwarding
uci set firewall.lan_voip.src='lan'
uci set firewall.lan_voip.dest='voip'

uci set firewall.voip_media=rule
uci set firewall.voip_media.name='Airtel-v4-media-voip2lan'
uci set firewall.voip_media.src='voip'
uci set firewall.voip_media.dest='lan'
uci set firewall.voip_media.proto='udp'
uci set firewall.voip_media.src_ip='10.0.0.0/8'
uci set firewall.voip_media.dest_port='8000-65535'
uci set firewall.voip_media.target='ACCEPT'

uci set firewall.allow_sip_lan=rule
uci set firewall.allow_sip_lan.name='SIP-Relay-LAN'
uci set firewall.allow_sip_lan.src='lan'
uci set firewall.allow_sip_lan.proto='udp'
uci set firewall.allow_sip_lan.dest_port='5060'
uci set firewall.allow_sip_lan.target='ACCEPT'

uci commit firewall

service network restart && sleep 3
service odhcpd restart
[ -x /etc/init.d/mwan3 ] && service mwan3 restart
[ -x /etc/init.d/pbr ] && service pbr restart
service firewall restart
```

**Verify Layer 2 & Layer 3 connectivity before touching the relay:**
```sh
ping -4 -I pppoe-wan -c 2 1.1.1.1
ping -4 -c 2 <VOIP_GATEWAY>
ping -4 -c 2 <OUTBOUND_PROXY>
ping -4 -c 2 <PROXY_SERVER>
```

> [!TIP]
> **If PPPoE or VoIP ping fails:** Check whether the AOT-4221SR left 802.1Q VLAN tags on the wire:
> ```sh
> tcpdump -e -n -i wan -c 10
> tcpdump -e -n -i "$VOIP_DEV" -c 10
> ```
> If you see `vlan 100` or `vlan 660` tags, wrap the physical device in an `8021q` VLAN interface (`wan.100` / `lan3.660`). If `10.x.x.1` stays `FAILED` in `ip -4 neigh` even with untagged traffic, try cloning the ONT's printed base/VoIP MAC from its sticker/Device Info page onto `voip_dev.macaddr`.

---

### Step D: Local DNS for Internal IMS Domain

Softphones (especially Zoiper) attempt DNS lookups for `<IMS_DOMAIN>` (e.g. `dl.ims.airtel.in`) even when Outbound Proxy is enabled, causing **`DNS timeout (503)`** on public DNS.

* **If using AdGuard Home:** Open **Filters → DNS rewrites → Add DNS rewrite**:
  * **Domain:** `<IMS_DOMAIN>` (e.g. `dl.ims.airtel.in`)
  * **Answer:** `<OPENWRT_LAN_IP>` (e.g. `192.168.0.1`)
* **If using OpenWrt `dnsmasq`:**
  ```sh
  uci add_list dhcp.@dnsmasq[0].address='/<IMS_DOMAIN>/<OPENWRT_LAN_IP>'
  uci commit dhcp
  service dnsmasq restart
  ```

Verify:
```sh
nslookup <IMS_DOMAIN> <OPENWRT_LAN_IP>
```

---

## 5. SIP Relay Setup & Persistence (`procd` + `sysupgrade`)

### 5.1 Install Python & Deploy `sip_relay_v4.py`
```sh
# OpenWrt 25.12+ (apk):
apk add python3-light
# OpenWrt 24.10 and earlier (opkg):
# opkg update && opkg install python3-light
```

Copy [`tools/sip_relay_v4.py`](tools/sip_relay_v4.py) to `/root/sip_relay_v4.py` on the router, then test interactively first:
```sh
python3 /root/sip_relay_v4.py \
  --sbc <OUTBOUND_PROXY> \
  --addr <VOIP_WAN_IP> \
  --lan-ip <OPENWRT_LAN_IP>
```

### 5.2 Convert into an OpenWrt `procd` Service
Once registration and calls work, press `Ctrl+C`, install `/etc/init.d/sip_relay` (from [`openwrt/sip_relay.init`](openwrt/sip_relay.init)), and enable it:

```sh
cat << 'EOF' > /etc/init.d/sip_relay
#!/bin/sh /etc/rc.common
START=99
USE_PROCD=1

VOIP_DEV="br-lan.660"
LAN_DEV="br-lan.1"
VOIP_IP="<VOIP_WAN_IP>"
LAN_IP="<OPENWRT_LAN_IP>"
SBC_IP="<OUTBOUND_PROXY>"

start_service() {
    procd_open_instance
    procd_set_param command /bin/sh -c "until ip -4 addr show dev $VOIP_DEV | grep -q $VOIP_IP && ip -4 addr show dev $LAN_DEV | grep -q $LAN_IP; do sleep 1; done; exec python3 /root/sip_relay_v4.py --sbc $SBC_IP --addr $VOIP_IP --lan-ip $LAN_IP"
    procd_set_param respawn
    procd_set_param stdout 1
    procd_set_param stderr 1
    procd_close_instance
}
EOF

chmod +x /etc/init.d/sip_relay
/etc/init.d/sip_relay enable
/etc/init.d/sip_relay start
```

Verify only **one** `procd`-managed instance is running:
```sh
ps w | grep sip_relay
ubus call service list '{"name":"sip_relay"}'
```

### 5.3 Preserve Across Firmware Upgrades (`sysupgrade`)
```sh
grep -qxF '/root/sip_relay_v4.py' /etc/sysupgrade.conf || echo '/root/sip_relay_v4.py' >> /etc/sysupgrade.conf
grep -qxF '/etc/init.d/sip_relay' /etc/sysupgrade.conf || echo '/etc/init.d/sip_relay' >> /etc/sysupgrade.conf
grep -qxF '/etc/rc.d/S99sip_relay' /etc/sysupgrade.conf || echo '/etc/rc.d/S99sip_relay' >> /etc/sysupgrade.conf

sysupgrade -l | grep sip_relay
```

> [!WARNING]
> Standard `sysupgrade` keeps `/etc/config/*` and the three `sip_relay` files above, but **not** installed packages like `python3-light`. After flashing a firmware upgrade, reinstall `python3-light` (or include it in Attended Sysupgrade) and run `/etc/init.d/sip_relay start`.

---

## 6. Softphone Configuration (Zoiper / Linphone)

Connect your phone/PC to your OpenWrt `lan` Wi-Fi/subnet:

| Setting | Value |
| :--- | :--- |
| **Domain / Registrar** | `<IMS_DOMAIN>` *(e.g. `dl.ims.airtel.in`)* |
| **User name** | `<SIP_NUMBER>` *(e.g. `+91XXXXXXXXXX`; if `423 User Unknown`, try full URI)* |
| **Auth Username** | `<SIP_AUTH_URI>` *(full URI, e.g. `+91XXXXXXXXXX@dl.ims.airtel.in`)* |
| **Password** | `<SIP_PASSWORD>` |
| **Use Outbound Proxy** | **ON** → `<OPENWRT_LAN_IP>:5060` |
| **Transport** | `UDP` *(IPv4 only)* |
| **STUN / ICE** | **OFF** |
| **Use rport** | **ON** |
| **DTMF Mode** | `SIP INFO` *(fallback RFC2833 payload `97`)* |
| **Audio Codecs** | **`G.711 A-law` (PCMA) + `G.711 u-law` (PCMU) ONLY** *(disable `G.722`, `G.729`, `Opus`)* |
| **Registration Expiry** | `3600` *(if configurable)* |

---

## 7. Verification & Troubleshooting

### Health-Check Commands
```sh
ifstatus wan                                      # PPPoE IP up
ping -4 -I pppoe-wan -c 2 1.1.1.1                 # Internet over Airtel
ping -4 -c 2 <OUTBOUND_PROXY>                     # VoIP SBC reachable
ps w | grep sip_relay                             # Single procd-managed process
nft list table ip siprelay                        # Active RTP DNAT target
logread | grep -E "sip relay|dnat|sbc media"      # Relay & SBC media IP logs
```

### Troubleshooting Cheat Sheet

| Symptom | Likely Cause | Fix |
| :--- | :--- | :--- |
| `LAN X has bind to other WAN interface` on ONT | Port already bound in another WAN profile | Uncheck that LAN port in all other `WAN Connection List` entries and save first |
| `10.x.x.1 FAILED` in `ip -4 neigh` | Switch port PVID missing, wrong port, or ONT MAC lock | Set switch **Port 1 PVID = `660`** and remove from VLAN 1; check `tcpdump -e`; if still silent, clone ONT VoIP MAC |
| `DNS timeout (503)` in Zoiper | `<IMS_DOMAIN>` fails public DNS lookup | Add `<IMS_DOMAIN> → <OPENWRT_LAN_IP>` rewrite in AdGuard Home / `dnsmasq` |
| `423 Interval Too Brief` | Softphone sends `Expires: 60` | Ensure traffic passes through `sip_relay_v4.py` (rewrites `Expires: 3600`) |
| `423 User Unknown` | Auth Username / User name split mismatch | Put number-only in **User name** and full URI in **Auth Username** (or vice versa) |
| Outgoing audio OK, incoming audio drops 1–3 s | Shared MAC between `wan` and `voip` causing ONT MAC flapping; or `G.722`/`G.729` codec | Give `br-lan.660` a distinct MAC (`voip_dev.macaddr`); enable **only `G.711 A-law` & `u-law`**; test against a continuous `1800` IVR |
| Zero audio or one-way audio | `sbc media ip` in unrouted `10.x` subnet, `mwan3` hijack, or missing `Airtel-v4-media-voip2lan` | Check `sbc media ip:` in `logread`; add route + `mwan3` `default` bypass at index 1; verify `nft list table ip siprelay` |
| Two `sip_relay_v4.py` processes running | Old manual process still alive alongside `procd` | `/etc/init.d/sip_relay stop && kill -9 <PIDs> && /etc/init.d/sip_relay start` |

---

## 8. Credits & License

* Built upon [`hiomkarpatel/airtel-sip-guide`](https://github.com/hiomkarpatel/airtel-sip-guide) and community Airtel Fiber research — see [CREDITS.md](CREDITS.md) for full acknowledgements.
* Licensed under the [MIT License](LICENSE).

> [!CAUTION]
> Personal use on your own equipment and line only. Never share your SIP/PPPoE credentials, and never rely on a softphone for emergency (`112`) calls.
