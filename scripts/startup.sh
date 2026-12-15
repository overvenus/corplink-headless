#!/usr/bin/env sh
#
# Modified from https://github.com/sleepymole/docker-corplink

if [ -z "${CONTAINER:-}" ]; then
    echo "CONTAINER=1 is not set"
    exit 1
fi

set -e

# Apply local files and hooks before any managed process reads its config.
if [ -f /opt/Corplink/load_private.sh ]; then
    . /opt/Corplink/load_private.sh
fi

# Corplink reads these upstreams before switching resolv.conf to its own
# dnsmasq on VPN connect. Leave subsequent changes and cleanup to Corplink.
printf '%s\n' 'nameserver 223.5.5.5' 'nameserver 114.114.114.114' >/etc/resolv.conf
mkdir -p /run/dbus /run/NetworkManager
dbus-uuidgen --ensure

iptables -t nat -F
iptables -t nat -A POSTROUTING -j MASQUERADE

if [ -f /etc/supervisord.conf ]; then
    /usr/bin/supervisord -c /etc/supervisord.conf 2>/dev/null || true
elif [ -f /etc/supervisor/supervisord.conf ]; then
    /usr/bin/supervisord -c /etc/supervisor/supervisord.conf 2>/dev/null || true
else
    /usr/bin/supervisord 2>/dev/null || true
fi

while true; do
    sleep 86400
done
