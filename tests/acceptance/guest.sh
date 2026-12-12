#!/bin/bash
set -euo pipefail
cd /home/tester
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
conf=/etc/ocserv/ocserv.conf
install=(apt-get install -y --no-remove --no-install-recommends)
network() {
    for dev in /sys/class/net/*; do
        case $(cat "$dev/address") in
            52:54:00:01:00:02) addr=192.0.2.1 wan=${dev##*/} ;;
            52:54:00:01:00:03) addr=198.51.100.1 lan=${dev##*/} ;;
            *) continue ;;
        esac
        ip link set "${dev##*/}" up
        ip addr replace "$addr/24" dev "${dev##*/}"
    done
    : "$wan" "$lan"
    sysctl -qw net.ipv4.ip_forward=1
    nft -f - <<RULES
table ip acceptance {
 chain postrouting {
  type nat hook postrouting priority srcnat; policy accept;
  ip saddr 10.77.0.0/24 oifname "$lan" masquerade
 }
}
RULES
}
configure() {
    sed -E -i '/^(dns|route|ipv4-network|server-cert|server-key|ca-cert) =/d' "$conf"
    cat >>"$conf" <<'CONFIG'

server-cert = /etc/ocserv/test.crt
server-key = /etc/ocserv/test.key
ca-cert = /etc/ocserv/test.crt
ipv4-network = 10.77.0.0
dns = 198.51.100.2
route = 198.51.100.0/255.255.255.0
CONFIG
    # Avoid accumulating empty lines on repeated application.
    sed -i '/^$/d' "$conf"
    ocserv --test-config --config "$conf"
}
case $1 in
    prepare)
        apt-get update -o APT::Update::Error-Mode=any
        ;;
    install)
        ! dpkg-query -W ocserv >/dev/null 2>&1 || exit 1
        "${install[@]}" ./package.deb
        apt-get check
        dpkg-query -W -f='${Version}' ocserv | grep -Fx "$2"
        getent passwd ocserv
        for cmd in occtl ocpasswd ocserv; do command -v "$cmd"; done
        test -f /etc/pam.d/ocserv
        test -d /var/lib/ocserv/run
        test "$(stat -c %u:%g:%a "$conf")" = 0:0:644
        test "$(systemctl show -p LoadState --value ocserv)" = loaded
        test "$(systemctl is-enabled ocserv)" = disabled
        test "$(systemctl is-active ocserv)" = inactive
        ocserv --test-config --config "$conf"
        sha256sum "$conf" >original
        "${install[@]}" --reinstall ./package.deb
        sha256sum -c original
        test "$(systemctl is-active ocserv)" = inactive
        ;;
    tools)
        "${install[@]}" nftables iproute2
        ;;
    setup)
        network
        install -m 600 test.key /etc/ocserv/
        install -m 644 test.crt /etc/ocserv/
        install -m 600 passwd /etc/ocserv/
        configure
        sha256sum "$conf" >configured
        configure
        sha256sum -c configured
        systemctl enable --now ocserv
        systemctl is-active ocserv
        systemctl stop ocserv
        test "$(systemctl is-active ocserv)" = inactive
        systemctl start ocserv
        old=$(systemctl show -p MainPID --value ocserv)
        systemctl restart ocserv
        test "$old" != "$(systemctl show -p MainPID --value ocserv)"
        ;;
    boot)
        systemctl is-enabled ocserv
        systemctl is-active ocserv
        network
        ;;
    clean)
        apt-get remove -y ocserv
        if systemctl is-active --quiet ocserv || pgrep -ax 'ocserv(-.*)?'; then
            echo "ocserv still running after remove" >&2
            exit 1
        fi
        listeners=$(ss -H -lntu 'sport = :443')
        if [[ -n $listeners ]]; then
            echo "Port 443 still in use after remove: $listeners" >&2
            exit 1
        fi
        test -f "$conf"
        test ! -e /usr/sbin/ocserv
        apt-get purge -y ocserv
        test ! -e "$conf"
        test ! -d /var/lib/ocserv/run
        test "$(systemctl show -p LoadState --value ocserv)" = not-found
        if ip -o link | grep 'vpns'; then exit 1; fi
        cmp passwd /etc/ocserv/passwd
        "${install[@]}" ./package.deb
        configure
        systemctl enable --now ocserv
        ;;
esac
