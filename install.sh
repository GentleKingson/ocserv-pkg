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
if [[ $ID =~ ^(rocky|almalinux|rhel)$ && $VERSION_ID =~ ^(9|10)(\.[0-9]+)?$ ]]; then
    target=el${VERSION_ID%%.*}
    arch=$(rpm --eval '%{_arch}')
    [[ $arch == x86_64 || $arch == aarch64 ]] || fail "不支持的架构: $arch"
    prefix=ocserv- suffix=.$target.$arch.rpm separator=.
else
    case "$ID:$VERSION_ID" in
        debian:12|debian:13) target=deb$VERSION_ID ;;
        ubuntu:22.04|ubuntu:24.04|ubuntu:26.04) target=ubuntu$VERSION_ID ;;
        *) fail "不支持的系统: $ID $VERSION_ID" ;;
    esac
    arch=$(dpkg --print-architecture)
    [[ $arch == amd64 || $arch == arm64 ]] || fail "不支持的架构: $arch"
    prefix=ocserv_ suffix=.${target}_${arch}.deb separator='~'
fi

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
curl -fsSL --retry 2 "$url/SHA256SUMS" -o SHA256SUMS
matches=0
while read -r hash file; do
    if [[ $file =~ ^"$prefix"([0-9]+\.[0-9]+\.[0-9]+)-([1-9][0-9]*)"$suffix"$ ]]; then
        version="${BASH_REMATCH[1]}-${BASH_REMATCH[2]}$separator$target"
        tag=${BASH_REMATCH[1]}
        if [[ ${BASH_REMATCH[2]} != 1 ]]; then tag+="-${BASH_REMATCH[2]}"; fi
        package=$file
        digest=$hash
        ((++matches))
    fi
done <SHA256SUMS
[[ $matches == 1 && $digest =~ ^[[:xdigit:]]{64}$ ]] || fail "清单中需要唯一有效的 $target $arch 安装包"
[[ $# == 0 || $tag == "$2" ]] || fail "Release 标签与安装包不匹配"
curl -fsSL --retry 2 "$base/download/$tag/$package" -o "$package"
echo "$digest  $package" | sha256sum -c -

running=no
if systemctl is-active --quiet ocserv.service; then running=yes; fi
if [[ $target == el* ]]; then
    format='%{NAME} %{EPOCHNUM}:%{VERSION}-%{RELEASE} %{ARCH} %{VENDOR}'
    expected="ocserv 0:$version $arch GentleKingson/ocserv-pkg"
    [[ $(rpm -qp --qf "$format" "$package") == "$expected" ]] || fail "安装包元数据不匹配"
    # Use the same RPM epoch/version/release ordering as DNF, including EPEL revisions.
    action=$(python3 -I - "$version" "$arch" <<'PY'
import rpm, sys

target = ('0', *sys.argv[1].split('-', 1))
installed = list(rpm.TransactionSet().dbMatch('name', 'ocserv'))
if not installed:
    print('install')
elif len(installed) != 1 or installed[0]['arch'] != sys.argv[2]:
    sys.exit('已安装的 ocserv 数量或架构不匹配')
else:
    pkg = installed[0]
    current = (str(pkg['epoch'] or 0), pkg['version'], pkg['release'])
    if rpm.labelCompare(current, target) >= 0:
        print('skip')
    elif pkg['vendor'] == 'GentleKingson/ocserv-pkg':
        print('upgrade')
    else:
        print('migrate')
PY
    )
    if [[ $action == skip ]]; then
        echo "已安装同版或更高版本，跳过安装"
    else
        [[ $action != migrate || $running == no ]] || fail "旧包可能重启服务，请在维护窗口停止 ocserv.service 后再迁移"
        if [[ $ID != rhel ]] && ! rpm -q epel-release >/dev/null; then
            dnf install -y epel-release
        fi
        dnf install -y --setopt=install_weak_deps=False "./$package"
        [[ $(rpm -q --qf "$format" ocserv) == "$expected" ]] || fail "安装版本不匹配"
    fi
    rpm -q ocserv
else
    [[ $(dpkg-deb -f "$package" Package) == ocserv && $(dpkg-deb -f "$package" Architecture) == "$arch" &&
       $(dpkg-deb -f "$package" Version) == "$version" ]] || fail "安装包元数据不匹配"
    if current=$(dpkg-query -W -f='${Status} ${Version}' ocserv 2>/dev/null) &&
       [[ $current == *" ok installed "* ]] && dpkg --compare-versions "${current##* }" ge "$version"; then
        echo "已安装同版或更高版本，跳过安装"
        action=skip
    else
        action=install
        export DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l
        apt-get update
        apt-get install -y --no-remove --no-install-recommends -o Dpkg::Options::=--force-confold "./$package"
        [[ $(dpkg-query -W -f='${Version}' ocserv) == "$version" ]] || fail "安装版本不匹配"
    fi
    dpkg-query -W ocserv
fi
if [[ $running == yes && $action != skip ]]; then echo "服务仍在运行，请择时重启 ocserv.service"; fi
systemctl enable ocserv.service
systemctl is-enabled ocserv.service
echo '创建账户可使用: sudo ocpasswd -c /etc/ocserv/passwd 用户名'
