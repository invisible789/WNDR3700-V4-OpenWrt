#!/bin/sh
# Restore the WNDR3700 v4 dumb-AP setup as it ran on 2026-12-11 (rebuilt from the bridge log).
# Run on the router over the direct cable, with the Wi-Fi key in $KEY:
#   ssh root@192.168.1.1 "KEY='...' sh -s" < restore-ap.sh
# Ends with a reboot; afterwards the router is a DHCP client of the Z240 (192.168.1.200).
set -e
[ -n "$KEY" ] || { echo "KEY (Wi-Fi password) not set"; exit 1; }
B=/root/backup-$(date +%Y%m%d); mkdir -p "$B"; cp -a /etc/config "$B/"; echo "backup: $B/config"

# --- network: LAN as DHCP client, WAN port joined to the LAN VLAN, no wan/wan6
uci set network.lan.proto='dhcp'
uci -q delete network.lan.ipaddr || true; uci -q delete network.lan.netmask || true
uci -q delete network.lan.ip6assign || true
uci -q delete network.wan || true; uci -q delete network.wan6 || true
uci -q delete network.globals.packet_steering || true; uci -q delete network.globals.ula_prefix || true
i=0; while d=$(uci -q get network.@device[$i].name); do
  [ "$d" = "eth0.2" ] && { uci delete network.@device[$i]; continue; }; i=$((i+1)); done
i=0; while v=$(uci -q get network.@switch_vlan[$i].vlan); do
  if [ "$v" = "1" ]; then uci set network.@switch_vlan[$i].ports='1 2 3 4 5 0t'; i=$((i+1))
  elif [ "$v" = "2" ]; then uci delete network.@switch_vlan[$i]
  else i=$((i+1)); fi; done

# --- no DHCP/RA server, no firewall on an AP
uci set dhcp.lan.ignore='1'
for s in dnsmasq odhcpd firewall sysntpd; do [ -x /etc/init.d/$s ] && /etc/init.d/$s disable; done

# --- Wi-Fi: 2.4 GHz "Inverter" only, 5 GHz off
uci set wireless.radio0.disabled='0'
uci set wireless.radio0.channel='6'
uci set wireless.radio0.htmode='HT20'
uci set wireless.radio0.country='PK'
uci set wireless.radio0.cell_density='0'
uci set wireless.default_radio0.device='radio0'
uci set wireless.default_radio0.network='lan'
uci set wireless.default_radio0.mode='ap'
uci set wireless.default_radio0.ssid='Inverter'
uci set wireless.default_radio0.encryption='psk2+ccmp'
uci set wireless.default_radio0.key="$KEY"
uci set wireless.default_radio0.max_inactivity='3600'
uci set wireless.default_radio0.disassoc_low_ack='0'
uci -q delete wireless.default_radio0.disabled || true
uci -q delete wireless.default_radio1 || true
uci set wireless.radio1.disabled='1'

# --- system
uci set system.@system[0].hostname='OpenWrt_WNDR3700v4'
uci set system.@system[0].timezone='PKT-5'
uci set system.@system[0].zonename='Asia/Karachi'
uci set system.@system[0].log_size='512'
uci set system.ntp.enabled='0'

# --- chrony: time from the Z240 (only if chrony is installed)
if [ -f /etc/config/chrony ]; then
  while uci -q delete chrony.@pool[0]; do :; done
  while uci -q delete chrony.@server[0]; do :; done
  s=$(uci add chrony server); uci set chrony.$s.hostname='192.168.1.1'; uci set chrony.$s.iburst='1'; uci set chrony.$s.prefer='1'
fi

uci commit
echo "== result (key masked)"
uci show network | grep -E "lan\.proto|switch_vlan.*ports|=interface"
uci show wireless | sed -E "s/(\.key)='[^']*'/\1='***'/" | grep -E "radio0\.|default_radio0\.|radio1\.disabled"
uci show dhcp.lan.ignore; uci -q show chrony | grep -E "server|hostname" || true
for s in dnsmasq odhcpd firewall sysntpd; do printf "%s=%s " $s "$( /etc/init.d/$s enabled 2>/dev/null && echo on || echo off)"; done; echo
echo "== rebooting in 3 s; then move it to the home LAN"
(sleep 3; reboot) >/dev/null 2>&1 &
