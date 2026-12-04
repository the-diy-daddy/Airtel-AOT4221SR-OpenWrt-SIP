# 02 — Managed Switch VLAN Setup (TP-Link TL-SG108E Example)

On the AOT-4221SR, `2_OTHER_B` strips the VLAN 660 tag on `LAN3` and emits **untagged** Ethernet frames. You have two ways to deliver that leg into OpenWrt:

---

## Option A: Via a Managed Switch (Zero Extra Router Ports Used)

If your OpenWrt router’s LAN ports are already trunked to a managed switch (such as a **TP-Link TL-SG108E**):

1. Plug **AOT-4221SR `LAN3`** into a spare switch port (e.g. **Port 1**).
2. In the switch UI (**VLAN → 802.1Q VLAN**):
   - **Create VLAN `660`** (`voice`):
     - **Port 1** (from AOT-4221SR `LAN3`): **Untagged**
     - **Port 8** (trunk to OpenWrt): **Tagged**
     - All other ports: **Not Member**
   - **Remove Port 1 from VLAN `1`** (and any other VLANs) so VoIP frames never leak into your home LAN.
3. In **VLAN → 802.1Q PVID Setting**:
   - Set **Port 1 PVID = `660`**.

> **Warning:** Skipping the PVID step causes all untagged VoIP ARP packets arriving at Port 1 to be tagged with VLAN `1` instead of `660`, leaving `10.x.x.1` unreachable (`FAILED` in `ip neigh`).

---

## Option B: Direct Port on OpenWrt (No Switch Needed)

If your OpenWrt router has a spare port (for example `lan3`) not needed on `br-lan`:
1. Remove that port from `br-lan` (LuCI → Network → Interfaces → Devices → `br-lan`).
2. Plug **AOT-4221SR `LAN3`** directly into that router port.
3. In [03-openwrt-setup.md](03-openwrt-setup.md), use that physical port name (e.g. `lan3`) instead of `br-lan.660`.
