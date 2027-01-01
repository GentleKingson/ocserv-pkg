#!/bin/bash
set -euo pipefail
source ./VERSION
source /etc/os-release
case "$ID:$VERSION_ID" in
    debian:12|ubuntu:22.04) oidc=disabled ;;
    debian:13|ubuntu:24.04|ubuntu:26.04|rocky:9.*|rocky:10.*) oidc=enabled ;;
    *) echo "Unsupported target: $ID $VERSION_ID" >&2; exit 1 ;;
esac

archive="ocserv_${OCSERV_VERSION}.orig.tar.xz"
curl -fsSL --retry 4 --retry-all-errors --curves X25519:P-256 \
    "https://www.infradead.org/ocserv/download/ocserv-$OCSERV_VERSION.tar.xz" -o "$archive"
echo "$SHA256  $archive" | sha256sum -c -
tar -xf "$archive"
cd "ocserv-$OCSERV_VERSION"

meson setup _build -Dc_std=gnu99 -Dtests=true -Dtun-tests=false -Droot-tests=false \
    -Dpam=enabled -Dradius=enabled -Dgssapi=enabled -Dliboath=enabled -Dlibnl=enabled \
    -Dmaxmind=enabled -Dlz4=enabled -Dseccomp=enabled -Dsystemd=enabled \
    -Dlatency-stats=enabled -Doidc-auth="$oidc" -Dlocal-llhttp=true
meson compile -C _build

mapfile -t tests < <(python3 -c '
import json, os, subprocess, sys
root = os.path.realpath("_build/tests") + os.sep
data = json.loads(subprocess.check_output(["meson", "introspect", "--tests", "_build"], text=True))
names = [t["name"] for t in data if t["cmd"] and os.path.realpath(t["cmd"][0]).startswith(root)]
if len(names) < 15:
    sys.exit(f"Expected at least 15 compiled C unit tests, found {len(names)}")
for name in names:
    print(name)
')
echo "Running ${#tests[@]} upstream C unit tests: ${tests[*]}"
meson test -C _build --print-errorlogs "${tests[@]}"
