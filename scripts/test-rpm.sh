#!/bin/bash
set -euo pipefail
source /VERSION
source /etc/os-release
arch=$(rpm --eval '%{_arch}')
version="$OCSERV_VERSION-$PKG_REVISION.el${VERSION_ID%%.*}"
package="/out/ocserv-$version.$arch.rpm"
format='%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE} %{ARCH} %{VENDOR}'
expected="ocserv 0:$version $arch GentleKingson/ocserv-pkg"
[[ $(rpm -qp --qf "$format" "$package") == "$expected" ]]
rpm -qp --requires "$package" | grep -Fx nftables
paths=$(rpm -qpl "$package")
for file in /usr/share/man/man8/{ocserv,occtl,ocpasswd}.8.gz /usr/lib/systemd/system/ocserv.service \
    /etc/pam.d/ocserv /usr/libexec/ocserv-fw /usr/share/licenses/ocserv/COPYING; do
    grep -Fx "$file" <<<"$paths"
done

dnf -y install epel-release
dnf=(dnf -y --setopt=install_weak_deps=False)
conf=/etc/ocserv/ocserv.conf
key=/etc/pki/ocserv/private/server.key
cert=/etc/pki/ocserv/public/server.crt
"${dnf[@]}" install "$package"
[[ $(rpm -q --qf "$format" ocserv) == "$expected" ]]
command -v nft
getent passwd ocserv
test -d /var/lib/ocserv/run
test ! -e /etc/systemd/system/multi-user.target.wants/ocserv.service
test "$(stat -c '%u:%g:%a' "$key")" = 0:0:600
openssl x509 -in "$cert" -noout -checkend 0
for bin in /usr/sbin/ocserv{,-worker} /usr/bin/{occtl,ocpasswd}; do
    libs=$(ldd -r "$bin" 2>&1)
    if grep -E 'not found|undefined symbol' <<<"$libs"; then exit 1; fi
done
info=$(ocserv --version 2>&1)
echo "$info"
[[ $info == "OpenConnect VPN Server $OCSERV_VERSION"$'\n'* ]]
for feature in seccomp oath radius gssapi PAM AnyConnect oidc_auth; do
    [[ $info == *"$feature"* ]]
done
ocserv --test-config --config "$conf"
printf 'trial123\ntrial123\n' | ocpasswd -c /etc/ocserv/passwd trial
echo '# local configuration' >>"$conf"
sha256sum "$key" "$cert" /etc/ocserv/passwd >/tmp/identity.sha256
sha256sum "$conf" >/tmp/config.sha256
socket=/var/lib/ocserv/run/ocserv-socket.12345678.0
python3 -c 'import socket, sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$socket"
touch "$socket.local"
"${dnf[@]}" reinstall "$package"
test -S "$socket"
sha256sum -c /tmp/config.sha256
sha256sum -c /tmp/identity.sha256
"${dnf[@]}" remove ocserv
test ! -e "$socket"
test -f "$socket.local"
test -f "$conf.rpmsave"
test ! -e /usr/sbin/ocserv
sha256sum -c /tmp/identity.sha256

# Migrate an edited EPEL configuration without replacing its credentials.
"${dnf[@]}" install ocserv
# EPEL ships no active address pool. Start from a working local configuration.
echo 'ipv4-network = 10.77.0.0/24' >>"$conf"
ocserv --test-config --config "$conf"
sha256sum "$conf" >/tmp/config.sha256
"${dnf[@]}" install "$package"
[[ $(rpm -q --qf "$format" ocserv) == "$expected" ]]
sha256sum -c /tmp/config.sha256
sha256sum -c /tmp/identity.sha256
test -f "$conf.rpmnew"
ocserv --test-config --config "$conf"
