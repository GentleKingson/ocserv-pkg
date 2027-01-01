#!/bin/bash
set -euo pipefail
cd /home/tester
export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
conf=/etc/ocserv/ocserv.conf
if [[ -f package.rpm ]]; then
    certdir=/etc/pki/ocserv/public
    keydir=/etc/pki/ocserv/private
    dnf=(dnf -y --disablerepo=crb --setopt=install_weak_deps=False)
    install=("${dnf[@]}" install)
    package=./package.rpm
else
    certdir=/etc/ocserv
    keydir=$certdir
    install=(apt-get install -y --no-remove --no-install-recommends)
    package=./package.deb
fi
network() {
    for dev in /sys/class/net/*; do
        case $(cat "$dev/address") in
            52:54:00:01:00:02) addr=192.0.2.1 wan=${dev##*/} ;;
            52:54:00:01:00:03) addr=198.51.100.1 lan=${dev##*/} ;;
            *) continue ;;
        esac
        if systemctl is-active --quiet NetworkManager; then nmcli device set "${dev##*/}" managed no; fi
        ip link set "${dev##*/}" up
        ip addr replace "$addr/24" dev "${dev##*/}"
    done
    : "$wan" "$lan"
    if systemctl is-active --quiet firewalld; then
        firewall-cmd --add-port=443/tcp --add-port=443/udp
        firewall-cmd --zone=trusted --add-source=10.77.0.0/24
    fi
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
    sed -E -i '/^(dns|route|restrict-user-to-routes|ipv4-network|server-cert|server-key|ca-cert) =/d' "$conf"
    cat >>"$conf" <<CONFIG

server-cert = $certdir/test.crt
server-key = $keydir/test.key
ca-cert = $certdir/test.crt
ipv4-network = 10.77.0.0
dns = 198.51.100.2
route = 198.51.100.0/255.255.255.0
CONFIG
    if [[ $package == *.rpm ]]; then
        echo 'restrict-user-to-routes = true' >>"$conf"
    fi
    # Avoid accumulating empty lines on repeated application.
    sed -i '/^$/d' "$conf"
    ocserv --test-config --config "$conf"
}
case $1 in
    prepare)
        if [[ $package == *.rpm ]]; then
            "${install[@]}" epel-release
            "${dnf[@]}" makecache
        else
            apt-get update -o APT::Update::Error-Mode=any
        fi
        ;;
    install)
        if [[ $package == *.rpm ]]; then
            if rpm -q ocserv; then exit 1; fi
            "${install[@]}" "$package"
            "${dnf[@]}" check --dependencies
            command -v nft
            rpm -q ocserv | grep -Fx "ocserv-$2.$(uname -m)"
            rpm -q --qf '[%{FILENAMES} %{FILEFLAGS:fflags}\n]' ocserv | grep -Fx "$conf cn"
            grep -Fx 'run-as-user = ocserv' "$conf"
            grep -Fx "server-cert = $certdir/server.crt" "$conf"
            grep -Fx "server-key = $keydir/server.key" "$conf"
            test -s "$certdir/server.crt"
            test -s "$keydir/server.key"
            sha256sum "$certdir/server.crt" "$keydir/server.key" >certificates
        else
            ! dpkg-query -W ocserv >/dev/null 2>&1 || exit 1
            "${install[@]}" "$package"
            apt-get check
            dpkg-query -W -f='${Version}' ocserv | grep -Fx "$2"
        fi
        getent passwd ocserv
        for cmd in occtl ocpasswd ocserv; do command -v "$cmd"; done
        test -f /etc/pam.d/ocserv
        test -d /var/lib/ocserv/run
        test "$(stat -c %u:%g:%a "$conf")" = 0:0:644
        test "$(systemctl show -p LoadState --value ocserv)" = loaded
        test "$(systemctl is-enabled ocserv)" = disabled
        test "$(systemctl is-active ocserv)" = inactive
        ocserv --test-config --config "$conf"
        if [[ $package == *.rpm ]]; then
            echo '# acceptance local edit' >>"$conf"
            sha256sum "$conf" >original
            "${dnf[@]}" reinstall "$package"
            sha256sum -c certificates
        else
            sha256sum "$conf" >original
            "${install[@]}" --reinstall "$package"
        fi
        sha256sum -c original
        test "$(systemctl is-enabled ocserv)" = disabled
        test "$(systemctl is-active ocserv)" = inactive
        ;;
    tools)
        if [[ $package == *.rpm ]]; then
            "${install[@]}" iproute procps-ng diffutils
        else
            "${install[@]}" nftables iproute2
        fi
        ;;
    setup)
        network
        install -Z -m 600 test.key "$keydir/"
        install -Z -m 644 test.crt "$certdir/"
        install -Z -m 600 passwd /etc/ocserv/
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
        trap 'echo "Cleanup failed at line $LINENO: $BASH_COMMAND" >&2' ERR
        if [[ $package == *.rpm ]]; then
            cp "$conf" before-remove
            "${dnf[@]}" remove ocserv
            if rpm -q ocserv; then exit 1; fi
            cmp before-remove "$conf.rpmsave"
        else
            apt-get remove -y ocserv
            test -f "$conf"
        fi
        if systemctl is-active --quiet ocserv || pgrep -ax 'ocserv(-.*)?'; then
            echo "ocserv still running after remove" >&2
            exit 1
        fi
        listeners=$(ss -H -lntu 'sport = :443')
        if [[ -n $listeners ]]; then
            echo "Port 443 still in use after remove: $listeners" >&2
            exit 1
        fi
        test ! -e /usr/sbin/ocserv
        if [[ $package == *.deb ]]; then apt-get purge -y ocserv; fi
        test ! -e "$conf"
        if [[ -d /var/lib/ocserv/run ]]; then
            ls -la /var/lib/ocserv/run >&2
            exit 1
        fi
        test "$(systemctl show -p LoadState --value ocserv)" = not-found
        if ip -o link | grep 'vpns'; then exit 1; fi
        cmp passwd /etc/ocserv/passwd
        "${install[@]}" "$package"
        configure
        systemctl enable --now ocserv
        ;;
esac
