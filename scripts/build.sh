#!/bin/bash
set -euo pipefail
source ./VERSION
source /etc/os-release
case "$ID:$VERSION_ID" in
    debian:12|ubuntu:22.04) export OIDC=disabled ;;
    debian:13|ubuntu:24.04|ubuntu:26.04) export OIDC=enabled ;;
    *) echo "Unsupported target: $ID $VERSION_ID" >&2; exit 1 ;;
esac

version="$OCSERV_VERSION-1+pkg$PKG_REVISION~${ID/debian/deb}$VERSION_ID"
archive="ocserv_${OCSERV_VERSION}.orig.tar.xz"
curl -fsSL --retry 2 "https://www.infradead.org/ocserv/download/ocserv-$OCSERV_VERSION.tar.xz" -o "$archive"
echo "$SHA256  $archive" | sha256sum -c -
tar -xf "$archive"
cp -r debian "ocserv-$OCSERV_VERSION/"
cd "ocserv-$OCSERV_VERSION"
cp doc/systemd/standalone/ocserv.service debian/
cat >debian/changelog <<END
ocserv ($version) $VERSION_CODENAME; urgency=medium

  * Package upstream ocserv $OCSERV_VERSION for $PRETTY_NAME.

 -- GentleKingson <GentleKingson@users.noreply.github.com>  $(date -Ru)
END
dpkg-buildpackage -us -uc -b
cp "../ocserv_${version}_$(dpkg --print-architecture).deb" /out/
