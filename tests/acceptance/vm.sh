#!/bin/bash
# Run as root on a disposable Linux runner.
set -euo pipefail
here=$(dirname "$(realpath "$0")")
out=$PWD/results
mkdir -p "$out"
: "${DIST:?missing target distribution}"
case $ARCH in
    amd64) qemu=(qemu-system-x86_64) rpm_arch=x86_64 ;;
    arm64) qemu=(qemu-system-aarch64 -machine virt -bios /usr/share/AAVMF/AAVMF_CODE.fd) rpm_arch=aarch64 ;;
    *) echo "Unsupported guest architecture: $ARCH" >&2; exit 1 ;;
esac
if [[ $# == 0 ]]; then
    echo INFRA_ERROR > "$out/status"
    accel=tcg
    if "${qemu[@]}" -accel kvm -cpu host -nodefaults -display none -S -daemonize -pidfile "$out/probe"; then
        kill "$(cat "$out/probe")"
        rm -f "$out/probe"
        accel=kvm
    fi
    echo "$accel" > "$out/accel"
    budget=7200
    if [[ $accel == kvm ]]; then budget=2700; fi
    exec timeout -k 30 "$budget" bash "$here/vm.sh" "$accel"
fi
accel=$1
if [[ $accel == kvm ]]; then
    boot=180 service=30 connect=30 cpu=host
else
    boot=600 service=120 connect=90 cpu=max
    # Emulating all optional ARM extensions can exceed systemd boot deadlines.
    if [[ $ARCH == arm64 ]]; then cpu=max,pauth=off,sve=off; fi
fi
export connect
opts=(-i key -o BatchMode=yes -o ConnectTimeout=10 -o StrictHostKeyChecking=accept-new -o UserKnownHostsFile=hosts)
# Do not take over devices or namespaces belonging to another process.
for dev in tapwan taplan vpnbr lanbr peerc1 peerc2 peerc3 peertarget; do
    if ip link show "$dev" >/dev/null 2>&1; then exit 1; fi
done
for ns in c1 c2 c3 target; do test ! -e "/run/netns/$ns"; done
work=$(mktemp -d)
cd "$work"
cleanup() {
    set +e
    if [[ -f serial ]]; then
        grep -E 'Linux version|Reached target|Starting OpenConnect|Started OpenConnect|Failed to start OpenConnect|emergency.target|Timed out waiting for device|Dependency failed for' serial > "$out/serial.log"
        timeout 8 ssh "${opts[@]}" -p 2222 tester@127.0.0.1 sudo journalctl -u ocserv --no-pager -o cat |
            grep -E '^(Starting|Started|Stopping|Stopped|Failed to start) |exec .*worker failed ' > "$out/service.log"
    fi
    for log in c?.log reject.log; do
        [[ -f $log ]] || continue
        grep -hE '^(Established DTLS|Connected to HTTPS|CSTP connected|DTLS connected|Login failed|SSL connection failure|Failed to open HTTPS|Failed to complete authentication)' "$log" >> "$out/client.log"
    done
    if [[ -f pid ]]; then kill "$(cat pid)"; fi
    for ns in c1 c2 c3 target; do
        ip netns pids "$ns" | xargs -r kill
        if ip link show "peer$ns" >/dev/null 2>&1; then ip link del "peer$ns"; fi
        ip netns del "$ns"
    done
    for bridge in vpnbr lanbr; do
        if [[ -f "$bridge.rule" ]]; then
            iptables -w -D FORWARD -i "$bridge" -o "$bridge" -j ACCEPT
        fi
    done
    for dev in tapwan taplan vpnbr lanbr; do ip link del "$dev"; done
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 143' TERM
read -r dist _ target digest _ < <(grep "^$DIST $ARCH " "$here/images")
echo "$digest  $out/../base.img" | sha256sum -c -
qemu-img create -q -f qcow2 -F qcow2 -b "$out/../base.img" disk 16G
ssh-keygen -q -t ed25519 -N '' -f key
cat >user-data <<DATA
#cloud-config
users:
  - name: tester
    shell: /bin/bash
    sudo: ALL=(ALL) NOPASSWD:ALL
    ssh_authorized_keys:
      - $(cat key.pub)
ssh_pwauth: false
DATA
cat >network <<'DATA'
version: 2
ethernets:
  mgmt:
    match:
      macaddress: "52:54:00:01:00:01"
    dhcp4: true
    dhcp6: false
DATA
if [[ $target == el* ]]; then
    # NetworkManager otherwise waits for DHCP on both isolated bridges at boot.
    cat >>network <<'DATA'
  wan:
    match:
      macaddress: "52:54:00:01:00:02"
    addresses: [192.0.2.1/24]
  lan:
    match:
      macaddress: "52:54:00:01:00:03"
    addresses: [198.51.100.1/24]
DATA
fi
cloud-localds -N network seed user-data
ip link add vpnbr type bridge
ip link set vpnbr up
for dev in tapwan taplan; do
    ip tuntap add dev "$dev" mode tap
    ip link set "$dev" up
done
ip link set tapwan master vpnbr
# QEMU opens both TAP devices in the host namespace. Bridge the target via veth.
ip link add lanbr type bridge
ip link set lanbr up
ip link set taplan master lanbr
# Docker on the host may set FORWARD to DROP for bridged IPv4 traffic.
if [[ $(cat /proc/sys/net/bridge/bridge-nf-call-iptables 2>/dev/null) == 1 ]]; then
    for bridge in vpnbr lanbr; do
        iptables -w -I FORWARD -i "$bridge" -o "$bridge" -j ACCEPT
        touch "$bridge.rule"
    done
fi
for ns in target c1 c2 c3; do
    ip netns add "$ns"
    if [[ $ns == target ]]; then
        bridge=lanbr addr=198.51.100.2
    else
        bridge=vpnbr addr=192.0.2.1${ns#c}
    fi
    ip link add "peer$ns" type veth peer name eth0 netns "$ns"
    ip link set "peer$ns" master "$bridge"
    ip link set "peer$ns" up
    ip -n "$ns" link set lo up
    ip -n "$ns" link set eth0 up
    ip -n "$ns" addr add "$addr/24" dev eth0
done
mkdir www
echo acceptance >www/index.html
ip netns exec target python3 -m http.server 80 --directory www >http.log 2>&1 &
ip netns exec target dnsmasq -k --pid-file= --conf-file=/dev/null --no-resolv --no-hosts --address=/test.invalid/198.51.100.2 >dns.log 2>&1 &
# Prove the isolated destination itself works before testing the VPN.
for i in {1..15}; do
    if ip netns exec target curl --noproxy '*' -fsS http://198.51.100.2/ 2>/dev/null &&
        [[ $(ip netns exec target dig +short +time=1 +tries=1 @198.51.100.2 test.invalid A) == 198.51.100.2 ]]; then
        break
    fi
    (( i < 15 )) || exit 1
    sleep 1
done
"${qemu[@]}" -accel "$accel" -cpu "$cpu" -m 2048 -smp 2 -display none -daemonize -pidfile pid \
    -serial file:serial -drive file=disk,if=virtio,format=qcow2 -drive file=seed,if=virtio,format=raw \
    -netdev user,id=m,hostfwd=tcp:127.0.0.1:2222-:22 -device virtio-net-pci,romfile=,netdev=m,mac=52:54:00:01:00:01 \
    -netdev tap,id=w,ifname=tapwan,script=no,downscript=no -device virtio-net-pci,romfile=,netdev=w,mac=52:54:00:01:00:02 \
    -netdev tap,id=l,ifname=taplan,script=no,downscript=no -device virtio-net-pci,romfile=,netdev=l,mac=52:54:00:01:00:03
remote() { ssh "${opts[@]}" -p 2222 tester@127.0.0.1 sudo "$@"; }
ready() {
    local end=$((SECONDS+boot)) remaining rc
    # Bound stale SSH sessions during reboot. SSH can restart during cloud-init.
    while (( SECONDS < end )); do
        if current=$(timeout -k 2 15 ssh "${opts[@]}" -p 2222 tester@127.0.0.1 cat /proc/sys/kernel/random/boot_id) &&
            [[ -n $current && $current != "${1:-}" ]]; then
            remaining=$((end-SECONDS))
            (( remaining > 0 )) || break
            rc=0
            timeout "$remaining" ssh "${opts[@]}" -p 2222 tester@127.0.0.1 sudo cloud-init status --wait || rc=$?
            if (( rc != 255 )); then return "$rc"; fi
        fi
        sleep 3
    done
    echo "Guest did not become ready within ${boot}s" >&2
    return 1
}
ready
phase() { echo "$1" > "$out/phase"; echo "== $1 =="; }
passed() { printf '%s\n' "$@" >> "$out/passed"; }
guest() { remote bash /home/tester/guest.sh "$@"; }
selinux() {
    if [[ $target == el* ]]; then
        local mode
        mode=$(remote getenforce)
        echo "SELINUX_$1=$mode" >>"$out/environment.log"
        [[ $mode == Enforcing ]]
    fi
}
wait_service() {
    local end=$((SECONDS+service))
    until remote "ss -lnt" | grep -q ':443 '; do
        (( SECONDS < end )) || return 1
        sleep 1
    done
}
phase environment
remote cat /etc/os-release > "$out/environment.log"
if [[ $target == el* ]]; then
    package=package.rpm
    guest_arch=$(remote uname -m)
    [[ $guest_arch == "$rpm_arch" ]]
    major=${target#el}
    grep -Ex "ID=\"?${dist%"$major"}\"?" "$out/environment.log"
    grep -Ex "VERSION_ID=\"?$major(\.[0-9]+)?\"?" "$out/environment.log"
    selinux INITIAL
else
    package=package.deb
    grep -Fx "VERSION_CODENAME=$dist" "$out/environment.log"
    guest_arch=$(remote dpkg --print-architecture)
    [[ $guest_arch == "$ARCH" ]]
fi
printf 'ARCH=%s\nCPU=%s\n' "$guest_arch" "$cpu" >>"$out/environment.log"
remote cat /proc/version >>"$out/environment.log"
remote cat /proc/cmdline >baseline
remote cat /sys/kernel/security/lsm >security
cat security >>"$out/environment.log"
cat baseline >>"$out/environment.log"
passed ENV-{01..04}
phase artifact
cp "$out/../pkg/$package" .
version=$(cat "$out/../pkg/version")
scp "${opts[@]}" -P 2222 "$package" "$here/guest.sh" tester@127.0.0.1:
echo FAIL >"$out/status"
if [[ $target == el* ]]; then
    [[ $version == *".$target" ]]
    nevra=$(remote rpm -qp package.rpm)
    [[ $nevra == "ocserv-$version.$rpm_arch" ]]
    package_arch=${nevra##*.}
else
    package_arch=$(dpkg-deb -f package.deb Architecture)
    [[ $(dpkg-deb -f package.deb Package) == ocserv && $package_arch == "$ARCH" ]]
    [[ $(dpkg-deb -f package.deb Version) == "$version" && $version == *"~$target" ]]
fi
sha256sum "$package" >"$out/package.log"
echo "$version" >>"$out/package.log"
echo "ARCH=$package_arch" >>"$out/package.log"
passed PKG-01
echo INFRA_ERROR >"$out/status"
openssl req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=192.0.2.1 \
    -addext subjectAltName=IP:192.0.2.1 -keyout test.key -out test.crt 2>/dev/null
openssl rand -hex 16 >wrong
for ns in c1 c2 c3; do
    openssl rand -hex 16 >"$ns.secret"
    echo "$ns:*:$(openssl passwd -6 -stdin <"$ns.secret")" >>passwd
done
scp "${opts[@]}" -P 2222 test.key test.crt passwd tester@127.0.0.1:
guest prepare
phase install
echo FAIL >"$out/status"
if ! guest install "$version" 2>&1 | tee "$out/install.log"; then
    if grep -Eq 'Failed to fetch|Temporary failure resolving|Could not connect|Curl error|Failed to download metadata' "$out/install.log"; then
        echo INFRA_ERROR >"$out/status"
    fi
    exit 1
fi
passed PKG-{02..08} SVC-01
echo INFRA_ERROR >"$out/status"
guest tools
phase service
echo FAIL >"$out/status"
guest setup
wait_service
selinux SERVICE
passed SVC-{02..05}
phase vpn
# shellcheck source=tests/acceptance/vpn.sh
source "$here/vpn.sh"
check_vpn
passed AUTH-{01..03} VPN-{01..10} MULTI-{01..03}
phase reboot
remote systemctl reboot || [[ $? == 255 ]]
ready "$current"
passed BOOT-01
remote cat /proc/cmdline | cmp baseline -
remote cat /sys/kernel/security/lsm | cmp security -
guest boot
wait_service
selinux REBOOT
passed BOOT-02
start c1 tcp
stop c1
passed BOOT-03
phase cleanup
guest clean | tee "$out/uninstall.log"
passed CLEAN-{01..03}
wait_service
selinux REINSTALL
start c1 tcp
stop c1
passed CLEAN-04
echo PASS >"$out/status"
