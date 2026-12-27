#!/bin/bash
set -euo pipefail
source /VERSION
source /etc/os-release
export DEBIAN_FRONTEND=noninteractive
version="$OCSERV_VERSION-$PKG_REVISION~${ID/debian/deb}$VERSION_ID"
deb="/out/ocserv_${version}_$(dpkg --print-architecture).deb"
conf=/etc/ocserv/ocserv.conf
apt-get update
install=(apt-get install -y --no-install-recommends -o Dpkg::Options::=--force-confold)
"${install[@]}" "$deb"
[[ $(dpkg-query -W -f='${Version}' ocserv) == "$version" ]]
[[ $(dpkg-deb -f "$deb" Pre-Depends) == *init-system-helpers* ]]
for tool in occtl ocpasswd ocserv; do command -v "$tool"; done
getent passwd ocserv
test -f /etc/pam.d/ocserv
# Check the .deb archive directly because Ubuntu container images exclude docs/manpages.
deb_paths=$(dpkg-deb -c "$deb" | awk '{print $6}')
for path in \
    ./usr/share/doc/ocserv/NEWS.Debian.gz \
    ./usr/share/doc/ocserv/README.Debian \
    ./usr/share/man/man8/occtl.8.gz \
    ./usr/share/man/man8/ocpasswd.8.gz \
    ./usr/share/man/man8/ocserv.8.gz; do
    grep -Fxq "$path" <<<"$deb_paths" || { echo "Missing from package: $path" >&2; exit 1; }
done
test -f /lib/systemd/system/ocserv.service || test -f /usr/lib/systemd/system/ocserv.service
test ! -e /etc/systemd/system/multi-user.target.wants/ocserv.service
info=$(ocserv --version 2>&1)
echo "$info"
[[ $info == "OpenConnect VPN Server $OCSERV_VERSION"$'\n'* ]]
for feature in seccomp oath radius gssapi PAM AnyConnect; do
    [[ $info == *"$feature"* ]]
done
case $VERSION_CODENAME in
    bookworm|jammy) [[ $info != *oidc_auth* ]] ;;
    *) [[ $info == *oidc_auth* ]] ;;
esac
ocserv --test-config --config "$conf"

# Exercise an upgrade from the distribution's own package.
apt-get purge -y ocserv
"${install[@]}" ocserv
echo '# locally edited' >>"$conf"
sha256sum "$conf" >/tmp/ocserv.sha256
"${install[@]}" "$deb"
sha256sum -c /tmp/ocserv.sha256
[[ $(dpkg-query -W -f='${Version}' ocserv) == "$version" ]]
