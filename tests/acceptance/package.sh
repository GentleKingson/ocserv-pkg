#!/bin/bash
set -euo pipefail
read -r _ _ target _ _ < <(grep "^$DIST $ARCH " tests/acceptance/images)
mkdir pkg
if [[ $SOURCE == build ]]; then
    source VERSION
    base=$OCSERV_VERSION rev=$PKG_REVISION
else
    [[ $SOURCE == release && $TAG =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-([1-9][0-9]*))?$ ]]
    base=${BASH_REMATCH[1]} rev=${BASH_REMATCH[3]:-1}
fi
if [[ $target == el* ]]; then
    rpm_arch=x86_64
    if [[ $ARCH == arm64 ]]; then rpm_arch=aarch64; fi
    version="$base-$rev.$target"
    file="ocserv-$version.$rpm_arch.rpm"
    DIST=$target
else
    version="$base-$rev~$target"
    file="ocserv_$base-$rev.${target}_$ARCH.deb"
    if [[ $SOURCE == build ]]; then file="ocserv_${version}_$ARCH.deb"; fi
fi
if [[ $SOURCE == build ]]; then
    make build DIST="$DIST" ARCH="$ARCH"
    cp "dist/$DIST-$ARCH/$file" "pkg/package.${file##*.}"
else
    gh release download "$TAG" -p SHA256SUMS -p "$file"
    awk -v f="$file" '$2==f {print $1 "  " f}' SHA256SUMS | sha256sum -c -
    mv "$file" "pkg/package.${file##*.}"
fi
echo "$version" >pkg/version
