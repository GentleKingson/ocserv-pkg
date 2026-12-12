#!/bin/bash
set -euo pipefail
source ./VERSION
next=${1:-}
if [[ -z $next || $next == --check ]]; then
    report=$(uscan --dehs --report-status --watchfile debian/watch --package ocserv \
        --upstream-version "$OCSERV_VERSION") || [[ $? == 1 ]]
    next=$(sed -n 's:.*<upstream-version>\([^<]*\)</upstream-version>.*:\1:p' <<<"$report")
    if [[ ! $next =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
        echo "$report" >&2
        exit 1
    fi
    echo "Current: $OCSERV_VERSION  Upstream: $next"
    if [[ ${1:-} == --check ]] || ! dpkg --compare-versions "$next" gt "$OCSERV_VERSION"; then
        exit 0
    fi
fi
[[ $next =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && dpkg --compare-versions "$next" gt "$OCSERV_VERSION" ||
    { echo "Expected a newer stable version" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
url="https://www.infradead.org/ocserv/download/ocserv-$next.tar.xz"
curl -fsSL --retry 2 "$url" -o "$tmp/src"
curl -fsSL --retry 2 "$url.sig" -o "$tmp/src.sig"
gpg --batch --homedir "$tmp" --dearmor -o "$tmp/keys.gpg" debian/upstream/signing-key.asc
gpg --batch --homedir "$tmp" --no-default-keyring --keyring "$tmp/keys.gpg" --verify "$tmp/src.sig" "$tmp/src"
digest=$(sha256sum "$tmp/src")
printf 'OCSERV_VERSION=%s\nPKG_REVISION=1\nSHA256=%s\n' "$next" "${digest%% *}" >VERSION
