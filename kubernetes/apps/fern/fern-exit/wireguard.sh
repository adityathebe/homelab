#!/bin/sh
set -eu -o pipefail

# In-place restarts reuse the pod network namespace. Replace the rules atomically
# before bringing up the interface, including after an unclean exit.
nft -f - <<'EOF'
add table inet fern
flush table inet fern
table inet fern {
  chain input {
    type filter hook input priority filter; policy accept;
    iifname "wg0" ct state established,related accept
    iifname "wg0" tcp dport 4750 ct state new accept
    iifname "wg0" drop
    iifname != "lo" tcp dport 4750 drop
  }
  chain forward {
    type filter hook forward priority filter; policy accept;
    iifname "wg0" drop
  }
}
EOF

if ip link show wg0 >/dev/null 2>&1; then ip link delete wg0; fi
ip link add wg0 type wireguard
trap 'ip link delete wg0' EXIT
trap 'exit 0' TERM INT
if [ "$(cat /proc/sys/net/ipv6/conf/wg0/disable_ipv6)" != 0 ]; then
    echo 'IPv6 disabled on wg0' >&2
    exit 1
fi

# Accept Fly's whole file, but never run wg-quick hooks or change pod DNS.
# Keep wg's parser errors private because they can include secret lines.
config=$(readlink -f /run/wireguard/wg0.conf)
if ! awk -F= '
    { sub(/#.*/, ""); gsub(/[[:space:]]/, "") }
    tolower($1) ~ /^(dns|persistentkeepalive)$/ { next }
    tolower($1) ~ /^(address|allowedips)$/ {
        split($2, parts, "/")
        if (NF != 2 || tolower($2) !~ /^fdaa:[0-9a-f:]+\/[0-9]+$/ || parts[2]+0 < 16) exit 1
        if (tolower($1) == "address") { addresses++; next }
        ranges++
    }
    { print }
    END {
        if (addresses != 1 || ranges != 1) exit 1
        print "PersistentKeepalive = 25"
    }
' "$config" | wg setconf wg0 /dev/stdin 2>/dev/null; then
    echo 'Failed to configure WireGuard peer' >&2
    exit 1
fi
address=$(awk -F= '{sub(/#.*/, ""); gsub(/[[:space:]]/, "")} tolower($1) == "address" {print $2}' "$config")
range=$(wg show wg0 allowed-ips | awk 'NF != 2 {exit 1} {print $2} END {if (NR != 1) exit 1}')
ip link set wg0 mtu 1280 up
ip -6 route add "$range" dev wg0

# The startup probe waits for this address before starting Smokescreen.
deadline=$(($(date +%s) + 120))
while :; do
    last=$(wg show wg0 latest-handshakes | awk '{print $2}')
    now=$(date +%s)
    if [ "$last" -gt 0 ]; then
        if [ "$deadline" -gt 0 ]; then
            # Share only the listener address, never the keys. The startup
            # probe releases Smokescreen once the address is on wg0.
            printf 'ip: "[%s]"\n' "$(echo "$address" | cut -d/ -f1)" > /run/fern/smokescreen.yaml
            ip -6 address add "$address" dev wg0 noprefixroute
            echo 'Kernel WireGuard and IPv6 ready on wg0'
            wg show wg0 | grep -E 'latest handshake:|persistent keepalive:'
            deadline=0
        fi
        # Keepalives drive rekeys even when the worker is idle.
        if [ $((now - last)) -gt 300 ]; then
            echo 'WireGuard handshake older than 300s' >&2
            exit 1
        fi
    elif [ "$now" -ge "$deadline" ]; then
        echo 'No WireGuard handshake' >&2
        exit 1
    fi
    sleep 15 &
    wait $!
done
