#!/bin/sh
# Universal OpenWrt UCI configuration template for Airtel Fiber Dual-Bridge.
# Supports:
#   USE_VLANS=0|1   (0 = direct spare port on OpenWrt; 1 = VLAN 660 on br-lan + managed switch)
#   INET_IPV6=0|1   (1 = Dual-Stack Internet with DHCPv6 PD; 0 = IPv4-only Internet)
#   VOIP_MODE=v4|v6 (v4 = IPv4-signaling Airtel region; v6 = IPv6-signaling Airtel region)
#
# Review and fill in every <PLACEHOLDER> before running.

USE_VLANS=1
INET_IPV6=1
VOIP_MODE="v4"

PPPOE_USER="<PPPOE_USERNAME>"
PPPOE_PASS="<PPPOE_PASSWORD>"
VOIP_PORT="lan3"                       # Used when USE_VLANS=0
VOIP_MAC="<VOIP_UNIQUE_MAC>"           # Distinct from wan MAC (or ONT VoIP MAC for v6)

# If VOIP_MODE=v4:
VOIP_V4_IP="<VOIP_WAN_IPv4>"           # e.g. 10.247.x.133
VOIP_V4_MASK="255.255.255.0"
VOIP_V4_GW="<VOIP_GATEWAY_IPv4>"       # e.g. 10.247.x.1
SBC_SUBNET="<OUTBOUND_PROXY_SUBNET>"   # e.g. 10.5.0.0/16
STBY_SUBNET="<STANDBY_PROXY_SUBNET>"   # e.g. 10.232.0.0/16
PROXY_SUBNET="<PROXY_SERVER_SUBNET>"   # e.g. 10.2.19.0/24

# If VOIP_MODE=v6:
VOIP_V6_CIDR="<VOIP_WAN_IPv6_CIDR>"    # e.g. 2401:4900:...::.../117
VOIP_V6_GW="<VOIP_GATEWAY_IPv6>"
SBC_V6_SUBNET="<SBC_IPv6_PREFIX>"      # e.g. 2401:4900:.../48

# 1. Internet PPPoE (IPv4 or Dual-Stack)
uci -q delete network.wan.ipaddr
uci -q delete network.wan.netmask
uci -q delete network.wan.gateway
uci set network.wan.proto='pppoe'
uci set network.wan.username="$PPPOE_USER"
uci set network.wan.password="$PPPOE_PASS"
uci set network.wan.keepalive='5 30'
uci set network.wan.metric='10'

if [ "$INET_IPV6" = "1" ]; then
    uci set network.wan.ipv6='auto'
    uci set network.wan6=interface
    uci set network.wan6.device='@wan'
    uci set network.wan6.proto='dhcpv6'
    uci set network.wan6.reqprefix='auto'
    uci set dhcp.lan.ra='server'
    uci set dhcp.lan.dhcpv6='server'
    uci set dhcp.lan.ra_default='1'
else
    uci -q delete network.wan6
    uci set network.wan.ipv6='0'
    uci set network.lan.ipv6='0'
    uci set dhcp.lan.ra='disabled'
    uci set dhcp.lan.dhcpv6='disabled'
fi

# 2. VoIP physical/VLAN wiring
if [ "$USE_VLANS" = "1" ]; then
    VOIP_DEV="br-lan.660"
    uci set network.vlan660=bridge-vlan
    uci set network.vlan660.device='br-lan'
    uci set network.vlan660.vlan='660'
    uci add_list network.vlan660.ports='lan1:t'
    uci add_list network.vlan660.ports='lan2:t'
    uci add_list network.vlan660.ports='lan3:t'
else
    VOIP_DEV="$VOIP_PORT"
    # Note: remove $VOIP_PORT from br-lan in LuCI or uci del_list network.@device[0].ports="$VOIP_PORT"
fi

uci set network.voip_dev=device
uci set network.voip_dev.name="$VOIP_DEV"
uci set network.voip_dev.macaddr="$VOIP_MAC"

uci set network.voip=interface
uci set network.voip.device="$VOIP_DEV"
uci set network.voip.proto='static'
uci set network.voip.defaultroute='0'

# 3. VoIP L3 addressing & routes
if [ "$VOIP_MODE" = "v6" ]; then
    uci -q delete network.voip.ip6addr
    uci add_list network.voip.ip6addr="$VOIP_V6_CIDR"

    uci set network.voip_r6=route6
    uci set network.voip_r6.interface='voip'
    uci set network.voip_r6.target="$SBC_V6_SUBNET"
    uci set network.voip_r6.gateway="$VOIP_V6_GW"
else
    uci set network.voip.ipaddr="$VOIP_V4_IP"
    uci set network.voip.netmask="$VOIP_V4_MASK"
    uci set network.voip.ipv6='0'

    uci set network.voip_r1=route
    uci set network.voip_r1.interface='voip'
    uci set network.voip_r1.target="$SBC_SUBNET"
    uci set network.voip_r1.gateway="$VOIP_V4_GW"

    uci set network.voip_r2=route
    uci set network.voip_r2.interface='voip'
    uci set network.voip_r2.target="$STBY_SUBNET"
    uci set network.voip_r2.gateway="$VOIP_V4_GW"

    uci set network.voip_r3=route
    uci set network.voip_r3.interface='voip'
    uci set network.voip_r3.target="$PROXY_SUBNET"
    uci set network.voip_r3.gateway="$VOIP_V4_GW"
fi

uci commit network
uci commit dhcp

# 4. mwan3 bypass (if mwan3 is installed & VOIP_MODE=v4)
if [ "$VOIP_MODE" = "v4" ] && uci -q get mwan3.globals >/dev/null 2>&1; then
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

# 5. pbr ignore (if pbr is installed)
if uci -q get pbr.config >/dev/null 2>&1; then
    uci add_list pbr.config.ignored_interface='voip'
    uci commit pbr
fi

# 6. Firewall
uci set firewall.voip_zone=zone
uci set firewall.voip_zone.name='voip'
uci -q delete firewall.voip_zone.network
uci add_list firewall.voip_zone.network='voip'
uci set firewall.voip_zone.input='REJECT'
uci set firewall.voip_zone.output='ACCEPT'
uci set firewall.voip_zone.forward='REJECT'
uci set firewall.voip_zone.masq='1'
[ "$VOIP_MODE" = "v6" ] && uci set firewall.voip_zone.masq6='1'

uci set firewall.lan_voip=forwarding
uci set firewall.lan_voip.src='lan'
uci set firewall.lan_voip.dest='voip'

uci set firewall.allow_sip_lan=rule
uci set firewall.allow_sip_lan.name='SIP-Relay-LAN'
uci set firewall.allow_sip_lan.src='lan'
uci set firewall.allow_sip_lan.proto='udp'
uci set firewall.allow_sip_lan.dest_port='5060'
uci set firewall.allow_sip_lan.target='ACCEPT'

if [ "$VOIP_MODE" = "v6" ]; then
    uci set firewall.voip_icmp6=rule
    uci set firewall.voip_icmp6.name='Allow-ICMPv6-voip'
    uci set firewall.voip_icmp6.src='voip'
    uci set firewall.voip_icmp6.proto='icmp'
    uci set firewall.voip_icmp6.family='ipv6'
    for t in destination-unreachable packet-too-big time-exceeded parameter-problem echo-request echo-reply router-solicitation router-advertisement neighbour-solicitation neighbour-advertisement; do
        uci add_list firewall.voip_icmp6.icmp_type="$t"
    done
    uci set firewall.voip_icmp6.target='ACCEPT'

    uci set firewall.voip_media6=rule
    uci set firewall.voip_media6.name='Airtel-v6-media-voip2lan'
    uci set firewall.voip_media6.src='voip'
    uci set firewall.voip_media6.dest='lan'
    uci set firewall.voip_media6.proto='udp'
    uci set firewall.voip_media6.family='ipv6'
    uci set firewall.voip_media6.src_ip='2401:4900::/32'
    uci set firewall.voip_media6.dest_port='8000-65535'
    uci set firewall.voip_media6.target='ACCEPT'
else
    uci set firewall.voip_media4=rule
    uci set firewall.voip_media4.name='Airtel-v4-media-voip2lan'
    uci set firewall.voip_media4.src='voip'
    uci set firewall.voip_media4.dest='lan'
    uci set firewall.voip_media4.proto='udp'
    uci set firewall.voip_media4.family='ipv4'
    uci set firewall.voip_media4.src_ip='10.0.0.0/8'
    uci set firewall.voip_media4.dest_port='8000-65535'
    uci set firewall.voip_media4.target='ACCEPT'
fi

uci commit firewall

service network restart && sleep 3
service odhcpd restart
[ -x /etc/init.d/mwan3 ] && service mwan3 restart
[ -x /etc/init.d/pbr ] && service pbr restart
service firewall restart
