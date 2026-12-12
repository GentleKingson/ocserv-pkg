#!/bin/bash
set -euo pipefail

fail() { echo "$*" >&2; exit 1; }
usage='用法: sudo bash install.sh [--version 1.6.0]'
base=https://github.com/GentleKingson/ocserv-pkg/releases
url="$base/latest/download"
if [[ $# == 1 && $1 == --help ]]; then
    echo "$usage"
    exit 0
elif (( $# )); then
    [[ $# == 2 && $1 == --version && $2 =~ ^[0-9]+\.[0-9]+\.[0-9]+(-([2-9]|[1-9][0-9]+))?$ ]] || fail "$usage"
    url="$base/download/$2"
fi

(( EUID == 0 )) || fail "请使用 sudo 运行"
[[ -d /run/systemd/system ]] || fail "需要运行中的 systemd"
source /etc/os-release
case "$ID:$VERSION_ID" in
    debian:12|debian:13) target=deb$VERSION_ID ;;
    ubuntu:22.04|ubuntu:24.04|ubuntu:26.04) target=ubuntu$VERSION_ID ;;
    *) fail "不支持的系统: $ID $VERSION_ID" ;;
esac
arch=$(dpkg --print-architecture)
[[ $arch == amd64 || $arch == arm64 ]] || fail "不支持的架构: $arch"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
curl -fsSL --retry 2 "$url/SHA256SUMS" -o SHA256SUMS
matches=0
while read -r hash file; do
    if [[ $file =~ ^ocserv_([0-9]+\.[0-9]+\.[0-9]+)-([1-9][0-9]*)".${target}_${arch}.deb"$ ]]; then
        expected_version="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}~$target"
        tag=${BASH_REMATCH[1]}
        if [[ ${BASH_REMATCH[2]} != 1 ]]; then tag+="-${BASH_REMATCH[2]}"; fi
        deb=$file
        digest=$hash
        ((++matches))
    fi
done <SHA256SUMS
[[ $matches == 1 && $digest =~ ^[[:xdigit:]]{64}$ ]] || fail "清单中需要唯一有效的 $target $arch 安装包"
[[ $# == 0 || $tag == "$2" ]] || fail "Release 标签与安装包不匹配"
curl -fsSL --retry 2 "$base/download/$tag/$deb" -o "$deb"
echo "$digest  $deb" | sha256sum -c -
version=$(dpkg-deb -f "$deb" Version)
[[ $(dpkg-deb -f "$deb" Package) == ocserv && $(dpkg-deb -f "$deb" Architecture) == "$arch" &&
   $version == "$expected_version" ]] || fail "安装包元数据不匹配"

running=no
if systemctl is-active --quiet ocserv.service; then running=yes; fi
if current=$(dpkg-query -W -f='${Status} ${Version}' ocserv 2>/dev/null) &&
   [[ $current == *" ok installed "* ]] && dpkg --compare-versions "${current##* }" ge "$version"; then
    echo "已安装同版或更高版本，跳过安装"
else
    export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
    apt-get update
    apt-get install -y --no-remove --no-install-recommends -o Dpkg::Options::=--force-confold "./$deb"
    [[ $(dpkg-query -W -f='${Version}' ocserv) == "$version" ]] || fail "安装版本不匹配"
    if [[ $running == yes ]]; then echo "服务仍在运行，请择时重启 ocserv.service"; fi
fi
systemctl enable ocserv.service
systemctl is-enabled ocserv.service
dpkg-query -W ocserv
echo '创建账户可使用: sudo ocpasswd -c /etc/ocserv/passwd 用户名'
