#!/bin/bash
set -euo pipefail
read -r _ _ target _ _ < <(grep "^$DIST $ARCH " tests/acceptance/images)
mkdir pkg
if [[ $SOURCE == build ]]; then
    source VERSION
    version="$OCSERV_VERSION-$PKG_REVISION~$target"
    make build ARCH="$ARCH"
    cp "dist/$DIST-$ARCH/ocserv_${version}_$ARCH.deb" pkg/package.deb
else
    [[ $SOURCE == release && $TAG =~ ^([0-9]+\.[0-9]+\.[0-9]+)(-([1-9][0-9]*))?$ ]]
    base=${BASH_REMATCH[1]} rev=${BASH_REMATCH[3]:-1}
    version="$base-$rev~$target"
    file="ocserv_$base-$rev.${target}_$ARCH.deb"
    gh release download "$TAG" -p SHA256SUMS -p "$file"
    awk -v f="$file" '$2==f {print $1 "  " f}' SHA256SUMS | sha256sum -c -
    mv "$file" pkg/package.deb
fi
echo "$version" >pkg/version
