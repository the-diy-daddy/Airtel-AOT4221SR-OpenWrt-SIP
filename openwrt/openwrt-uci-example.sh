#!/bin/sh
# Parameterized OpenWrt UCI configuration template (IPv4-only Airtel dual-bridge).
# Review and fill in every <PLACEHOLDER> before running on your router.

PPPOE_USER="<PPPOE_USERNAME>"
PPPOE_PASS="<PPPOE_PASSWORD>"
VOIP_MAC="<VOIP_UNIQUE_MAC>"       # Must differ from wan MAC (e.g. 02:00:00:00:06:60)
VOIP_IP="<VOIP_WAN_IP>"            # e.g. 10.247.x.x
VOIP_MASK="255.255.255.0"
VOIP_GW="<VOIP_GATEWAY>"           # e.g. 10.247.x.1
SBC_SUBNET="<OUTBOUND_PROXY_SUBNET>"   # e.g. 10.5.0.0/16
STBY_SUBNET="<STANDBY_PROXY_SUBNET>"   # e.g. 10.232.0.0/16
PROXY_SUBNET="<PROXY_SERVER_SUBNET>"   # e.g. 10.2.19.0/24

# 1. Disable IPv6 on WAN & LAN
uci -q delete network.wan6
uci set network.wan.ipv6='0'
uci set network.lan.ipv6='0'
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'

# 2. Internet PPPoE (IPv4 only, keeps metric 10 for mwan3)
uci -q delete network.wan.ipaddr
uci -q delete network.wan.netmask
uci -q delete network.wan.gateway
uci set network.wan.proto='pppoe'
uci set network.wan.username="$PPPOE_USER"
uci set network.wan.password="$PPPOE_PASS"
uci set network.wan.peerdns='0'
uci set network.wan.keepalive='5 30'
uci set network.wan.metric='10'

# 3. VoIP VLAN 660 on br-lan + separate MAC + static IPv4
uci set network.vlan660=bridge-vlan
uci set network.vlan660.device='br-lan'
uci set network.vlan660.vlan='660'
uci add_list network.vlan660.ports='lan1:t'
uci add_list network.vlan660.ports='lan2:t'
uci add_list network.vlan660.ports='lan3:t'

uci set network.voip_dev=device
uci set network.voip_dev.name='br-lan.660'
uci set network.voip_dev.macaddr="$VOIP_MAC"

uci set network.voip=interface
uci set network.voip.device='br-lan.660'
uci set network.voip.proto='static'
uci set network.voip.ipaddr="$VOIP_IP"
uci set network.voip.netmask="$VOIP_MASK"
uci set network.voip.defaultroute='0'
uci set network.voip.ipv6='0'

# 4. Narrow Airtel IMS routes (safe alongside 10.x WireGuard tunnels)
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

# 5. mwan3 bypass (only if mwan3 is installed)
if uci -q get mwan3.globals >/dev/null 2>&1; then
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

# 6. pbr ignore (only if pbr is installed)
if uci -q get pbr.config >/dev/null 2>&1; then
    uci add_list pbr.config.ignored_interface='voip'
    uci commit pbr
fi

# 7. Firewall: voip zone (masq=1) + inbound RTP + LAN->router UDP 5060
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

service network restart
sleep 3
service odhcpd restart
[ -x /etc/init.d/mwan3 ] && service mwan3 restart
[ -x /etc/init.d/pbr ] && service pbr restart
service firewall restart
