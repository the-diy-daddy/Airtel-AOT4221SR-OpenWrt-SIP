# 01 — AOT-4221SR Dual-Bridge Setup

> **Before making changes:** Connect a PC to an unused LAN port (`LAN1` or `LAN2`) on the AOT-4221SR, export a full backup from **Maintenance**, and record all PPPoE + Voice settings listed in the [README](../README.md).

---

## 1. De-conflict LAN, Disable Wi-Fi & TR-069

1. **LAN IP:** Ensure the AOT-4221SR LAN IP (e.g. `192.168.225.1`) does not collide with your OpenWrt LAN subnet (e.g. `192.168.0.1` or `192.168.1.1`).
2. **Wi-Fi:** Disable both 2.4 GHz (`SSID1`) and 5 GHz (`SSIDAC1`).
3. **TR-069:** Disable TR-069 (or clear the ACS URL) under **Network → TR-069** so Airtel’s ACS does not overwrite your bridged WAN profiles later.

---

## 2. Bridge Internet (`1_TR069_INTERNET_R`)

1. Open **Network → WAN** and select `1_TR069_INTERNET_R`.
2. If saving gives **`"LAN X has bind to other WAN interface"`**, inspect all other entries in `WAN Connection List`, uncheck that LAN port on the other entry, and click **SAVE** first.
3. Configure:
   - `Operation Mode`: **Bridge**
   - `Bind Ports`: Check **only `LAN4`** *(or your chosen Internet port)*
   - `Connection Type`: **PPP**
   - `IP Mode`: **`IPv4/IPv6`** *(for Dual-Stack)* or **`IPv4`** *(for IPv4-only)*
   - `Enable/Disable`: **Checked**
   - `Service`: **INTERNET** *(only `INTERNET` and `OTHER` are selectable in Bridge mode)*
   - `Bridge Mode`: **PPPoE_Bridged**
   - `Enable VLAN`: **Checked**
   - `VLAN ID`: **`100`** | `VLAN PRI`: **`0`**
4. Click **SAVE**.

---

## 3. Bridge VoIP (`2_VOICE_R` → `2_OTHER_B`)

1. Open **Network → WAN** and select `2_VOICE_R`.
2. Configure:
   - `Operation Mode`: **Bridge**
   - `Bind Ports`: Check **only `LAN3`** *(must be a different port from Internet—the ONT enforces exclusive 1-to-1 port binding)*
   - `Connection Type`: **IP**
   - `IP Mode`: **`IPv4`** *(IPv4-signaling region)* or **`IPv6`** / **`IPv4/IPv6`** *(IPv6-signaling region)*
   - `Enable/Disable`: **Checked**
   - `Service`: **OTHER**
   - `Bridge Mode`: **IP_Bridged**
   - `Enable VLAN`: **Checked**
   - `VLAN ID`: **`660`** | `VLAN PRI`: **`7`**
3. Click **SAVE** (the firmware typically renames `2_VOICE_R` to `2_OTHER_B`).

---

## 4. Physical Cabling

- **AOT-4221SR `LAN4`** → **OpenWrt `WAN`** port (Internet, untagged on the wire)
- **AOT-4221SR `LAN3`** → **Managed Switch VoIP port** (see [02-switch-vlan.md](02-switch-vlan.md)) — or directly into a dedicated non-bridged port on OpenWrt.
