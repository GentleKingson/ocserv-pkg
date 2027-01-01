#!/bin/bash
: "${connect:?}" "${work:?}" "${here:?}" "${target:?}" "${out:?}"
# Sourced by vm.sh. The certificate is pinned and never installed on the host.
server=192.0.2.1
dest=198.51.100.2
client() { ip netns exec "$1" "${@:2}"; }
offline() {
    if ip -n "$1" route get "$dest" 2>/dev/null; then return 1; fi
}
online() {
    client "$1" ping -c 1 -W 5 -s 900 "$dest"
    [[ $(client "$1" curl --noproxy '*' -fsS --max-time 10 "http://$dest/") == acceptance ]]
}
declare -A pids
start() {
    local ns=$1 mode=$2 end=$((SECONDS+connect))
    local args=()
    if [[ $mode == tcp ]]; then args+=(--no-dtls); fi
    offline "$ns"
    ip netns exec "$ns" openconnect "${common[@]}" "${args[@]}" --user="$ns" "$server" \
        <"$ns.secret" >"$ns.log" 2>&1 &
    pids[$ns]=$!
    until ip -n "$ns" route get "$dest" 2>/dev/null | grep -q 'dev tun0' &&
        { [[ $mode == tcp ]] || grep -Eq 'Established DTLS|DTLS connected' "$ns.log"; }; do
        if ! kill -0 "${pids[$ns]}" 2>/dev/null; then
            local rc=0
            wait "${pids[$ns]}" || rc=$?
            echo "OpenConnect $ns ($mode) exited with status $rc before tunnel setup" >&2
            return 1
        fi
        (( SECONDS < end )) || return 1
        sleep 1
    done
    online "$ns"
    grep -F '198.51.100.1 - -' http.log
}
stop() {
    kill -TERM "${pids[$1]}"
    wait "${pids[$1]}" || true
    offline "$1"
}
common=(--non-inter --passwd-on-stdin --no-proxy --disable-ipv6 --interface=tun0
    --cafile="$work/test.crt" --no-system-trust --script="$here/tunnel.sh")
if [[ ${DEBUG:-false} == true ]]; then common+=(-v); fi
check_vpn() {
    if timeout "$connect" ip netns exec c1 openconnect "${common[@]}" --user=c1 "$server" \
        <wrong >reject.log 2>&1; then return 1; fi
    grep -Eiq 'authentication failed|login failed|401 Unauthorized|password is incorrect' reject.log
    start c1 tcp
    [[ $(client c1 dig +short +tries=1 +time=5 "@$dest" test.invalid A) == "$dest" ]]
    if [[ $target == el* ]]; then
        # Count the probe on both sides of ocserv-fw's forward hook (priority -10).
        remote nft -f - <<'RULES'
table ip acceptance {
    chain before_ocserv {
        type filter hook forward priority -11; policy accept;
        ip daddr 192.0.2.12 icmp type echo-request counter
    }
    chain after_ocserv {
        type filter hook forward priority -9; policy accept;
        ip daddr 192.0.2.12 icmp type echo-request counter
    }
}
RULES
        ip -n c1 route add 192.0.2.12/32 dev tun0
        if client c1 ping -n -c 1 -W 5 192.0.2.12; then return 1; fi
        remote nft list table ip acceptance >"$out/denied.log"
        grep -A3 'chain before_ocserv' "$out/denied.log" | grep -F 'counter packets 1 '
        grep -A3 'chain after_ocserv' "$out/denied.log" | grep -F 'counter packets 0 '
    fi
    stop c1
    start c1 dtls
    # Require an encrypted data-sized UDP packet, excluding keepalives.
    timeout 15 tcpdump -ni tapwan -c 1 'udp dst port 443 and greater 850' >capture 2>&1 &
    local capture_pid=$!
    sleep 1
    online c1
    wait "$capture_pid"
    start c2 tcp
    start c3 tcp
    for ns in c1 c2 c3; do
        online "$ns"
        ip -n "$ns" -o -4 addr show tun0 | awk '{print $4}' >>addresses
    done
    [[ $(sort -u addresses | wc -l) == 3 ]]
    stop c2
    online c1
    online c3
    stop c1
    stop c3
}
