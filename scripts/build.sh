#!/bin/bash
set -euo pipefail
source ./VERSION
source /etc/os-release
case "$ID:$VERSION_ID" in
    debian:12|ubuntu:22.04) export OIDC=disabled ;;
    debian:13|ubuntu:24.04|ubuntu:26.04) export OIDC=enabled ;;
    rocky:9.*|rocky:10.*) ;;
    *) echo "Unsupported target: $ID $VERSION_ID" >&2; exit 1 ;;
esac

archive="ocserv-$OCSERV_VERSION.tar.xz"
curl -fsSL --retry 4 --retry-all-errors --curves X25519:P-256 \
    "https://www.infradead.org/ocserv/download/ocserv-$OCSERV_VERSION.tar.xz" -o "$archive"
echo "$SHA256  $archive" | sha256sum -c -
if [[ -z ${SOURCE_DATE_EPOCH:-} ]]; then
    tar -xf "$archive"
    SOURCE_DATE_EPOCH=$(find "ocserv-$OCSERV_VERSION" -printf '%T@\n' | sort -nr | sed -n '1p')
    SOURCE_DATE_EPOCH=${SOURCE_DATE_EPOCH%%.*}
fi
[[ $SOURCE_DATE_EPOCH =~ ^[0-9]+$ ]] || { echo "Invalid SOURCE_DATE_EPOCH: $SOURCE_DATE_EPOCH" >&2; exit 1; }
export SOURCE_DATE_EPOCH
if [[ $ID == rocky ]]; then
    cat >>ocserv.spec <<END

%changelog
* $(LC_ALL=C date -u -d "@$SOURCE_DATE_EPOCH" '+%a %b %d %Y') GentleKingson <GentleKingson@users.noreply.github.com> - $OCSERV_VERSION-$PKG_REVISION
- Package upstream ocserv $OCSERV_VERSION for Enterprise Linux ${VERSION_ID%%.*}.
END
    rpmbuild -bb --define "_sourcedir $PWD" --define "_rpmdir $PWD/RPMS" \
        --define "ocserv_version $OCSERV_VERSION" --define "pkg_revision $PKG_REVISION" ocserv.spec
    arch=$(rpm --eval '%{_arch}')
    cp "RPMS/$arch/ocserv-$OCSERV_VERSION-$PKG_REVISION.el${VERSION_ID%%.*}.$arch.rpm" /out/
    exit 0
fi

version="$OCSERV_VERSION-$PKG_REVISION~${ID/debian/deb}$VERSION_ID"
[[ -d ocserv-$OCSERV_VERSION ]] || tar -xf "$archive"
mv "$archive" "ocserv_${OCSERV_VERSION}.orig.tar.xz"
cp -r debian "ocserv-$OCSERV_VERSION/"
cd "ocserv-$OCSERV_VERSION"
cp doc/systemd/standalone/ocserv.service debian/
cat >debian/changelog <<END
ocserv ($version) $VERSION_CODENAME; urgency=medium

  * Package upstream ocserv $OCSERV_VERSION for $PRETTY_NAME.

 -- GentleKingson <GentleKingson@users.noreply.github.com>  $(date -Ru -d "@$SOURCE_DATE_EPOCH")
END
dpkg-buildpackage -us -uc -b
cp "../ocserv_${version}_$(dpkg --print-architecture).deb" /out/
