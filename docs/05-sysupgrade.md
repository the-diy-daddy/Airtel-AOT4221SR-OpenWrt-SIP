# 05 — `procd` Service & Firmware Upgrade (`sysupgrade`) Persistence

## 1. Install the `procd` Service

Copy [`openwrt/sip_relay.init`](../openwrt/sip_relay.init) to `/etc/init.d/sip_relay`, set `MODE="v4"` or `MODE="v6"` and your addresses, then enable it:

```sh
chmod +x /etc/init.d/sip_relay
/etc/init.d/sip_relay enable
/etc/init.d/sip_relay start
```

Verify only **one** `python3 /root/sip_relay.py` process is running and managed by `procd`:
```sh
ps w | grep sip_relay
ubus call service list '{"name":"sip_relay"}'
```

---

## 2. Preserve Across Firmware Upgrades (`/etc/sysupgrade.conf`)

OpenWrt preserves `/etc/config/*` automatically during `sysupgrade`, but custom scripts in `/root` and `/etc/init.d` must be registered in `/etc/sysupgrade.conf`:

```sh
grep -qxF '/root/sip_relay.py' /etc/sysupgrade.conf || echo '/root/sip_relay.py' >> /etc/sysupgrade.conf
grep -qxF '/etc/init.d/sip_relay' /etc/sysupgrade.conf || echo '/etc/init.d/sip_relay' >> /etc/sysupgrade.conf
grep -qxF '/etc/rc.d/S99sip_relay' /etc/sysupgrade.conf || echo '/etc/rc.d/S99sip_relay' >> /etc/sysupgrade.conf

sysupgrade -l | grep sip_relay
```

> **Post-Upgrade Reminder:** Standard `sysupgrade` does **not** preserve installed packages like `python3-light`. Either include `python3-light` in your custom image (Attended Sysupgrade / Firmware Selector), or run `apk add python3-light` (or `opkg install python3-light`) immediately after upgrading, then run `/etc/init.d/sip_relay start`.
