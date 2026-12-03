#!/bin/zsh
# One reading of the network this Mac uses to reach the internet:
#   <interface> <local IPv4> <bytes received> <bytes sent> <port name>
# Byte counters are cumulative since boot; the page turns two readings into a rate.
iface=$(route -n get default 2>/dev/null | awk '/interface:/{print $2; exit}')
if [[ -z $iface ]]; then echo "none"; exit 0; fi
ip=$(ipconfig getifaddr "$iface" 2>/dev/null)
# The interface's Link# line holds the totals; count columns from the end so a
# missing MAC address column does not shift them.
read ibytes obytes < <(netstat -ibn -I "$iface" 2>/dev/null | awk '$3 ~ /^<Link/ {print $(NF-4), $(NF-1); exit}')
port=$(networksetup -listallhardwareports 2>/dev/null | awk -v d="$iface" '/^Hardware Port:/{sub(/^Hardware Port: /,""); p=$0} $0=="Device: "d{print p; exit}')
echo "$iface ${ip:--} ${ibytes:-0} ${obytes:-0} ${port:-$iface}"
