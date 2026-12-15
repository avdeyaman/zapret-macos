#!/bin/sh
# Invoked from the compiled application, with a unique run ID and embedded data.
set -eu
PATH=/usr/bin:/bin:/usr/sbin:/sbin
export PATH
umask 077
engine='/Library/PrivilegedHelperTools/local.zapret.mac.utunws'
fail() { echo "$*" >&2; exit 1; }
alive() { [ -d "/private/tmp/zapret-$run" ] && kill -0 "$owner" 2>/dev/null; }
alive || exit 0
[ -x "$engine" ] || fail "Не найден установленный utunws."
[ "$(shasum -a 256 "$engine" | cut -d' ' -f1)" = a9661969ff6fe401f764559102d13a58f04d226633080a080067510f946a9ef0 ] || fail "Версия utunws изменилась."
if pgrep -x utunws >/dev/null || ifconfig utun50 >/dev/null 2>&1; then
    fail "utunws или интерфейс utun50 уже занят. Если вы только что вышли из Zapret, повторите запуск через несколько секунд."
fi
routeinfo=$(route -n get default)
iface=$(echo "$routeinfo" | awk '/interface:/{print $2; exit}')
gw=$(echo "$routeinfo" | awk '/gateway:/{print $2; exit}')
echo "$iface" | grep -Eq '^en[0-9]+$' || fail "Нужен прямой маршрут через Wi-Fi или Ethernet."
echo "$gw" | grep -Eq '^[0-9.]+$' || fail "Нет шлюза IPv4."
ping -c 1 -t 1 "$gw" >/dev/null 2>&1 || true
mac=$(arp -n "$gw" | awk '/ at /{print $4; exit}')
echo "$mac" | grep -Eq '^([0-9a-fA-F]{1,2}:){5}[0-9a-fA-F]{1,2}$' || fail "Не удалось определить адрес шлюза."
pfctl -sr 2>/dev/null | grep -Fq 'anchor "com.apple/*"' || fail "Нет системной точки подключения PF."
dir=$(mktemp -d /var/run/localzapret.XXXXXXXX)
anchor=com.apple/localzapret-$run
ready=/var/run/localzapret-$run.ready
pid=
token=
stop_child() {
    [ -n "$pid" ] || return 0
    # Some utunws builds stay blocked on a read after SIGTERM.
    if kill -TERM "$pid" 2>/dev/null; then
        attempts=0
        while kill -0 "$pid" 2>/dev/null && [ "$attempts" -lt 5 ]; do
            sleep 0.1
            attempts=$((attempts + 1))
        done
        if kill -0 "$pid" 2>/dev/null; then
            parent=$(ps -p "$pid" -o ppid= | tr -d '[:space:]')
            [ "$parent" = "$$" ] || return 0
            kill -KILL "$pid" 2>/dev/null || return 0
        fi
    fi
    wait "$pid" 2>/dev/null || :
}
cleanup() {
    trap - EXIT INT TERM HUP
    set +e
    pfctl -a "$anchor" -F rules >/dev/null 2>&1
    stop_child
    if [ -n "$token" ]; then pfctl -X "$token" >/dev/null 2>&1; fi
    rm -f "$ready"
    cd /
    rm -f "$dir"/*
    rmdir "$dir"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
cd "$dir"
# EMBED_DATA
chmod 711 "$dir"
chmod 644 ./*.txt ./*.bin
printf '\n--user=nobody\n' >> profile.conf
export ZAPRET_IFACE="$iface" ZAPRET_GATEWAY_MAC="$mac" ZAPRET_GATEWAY6_MAC='' ZAPRET_UTUN_UNIT=51
alive || exit 0
"$engine" @profile.conf >engine.log 2>&1 &
pid=$!
i=0
while ! ifconfig utun50 >/dev/null 2>&1; do
    alive || exit 0
    if ! kill -0 "$pid" 2>/dev/null || [ "$i" -gt 100 ]; then
        tail -4 engine.log >&2
        fail "utunws не создал utun50."
    fi
    i=$((i + 1))
    sleep 0.1
done
ifconfig utun50 10.77.0.1 10.77.0.2 netmask 255.255.255.255 up
{
    echo "pass out quick on $iface route-to (utun50 10.77.0.2) inet proto tcp from any to any port {80,443,2053,2083,2087,2096,8443} user { >root } no state"
    udp='19294:19344,50000:50100'
    if [ "$block" = 1 ]; then
        echo "block drop out quick on $iface inet proto udp from any to any port 443 user { >root } no state"
    else
        udp="443,$udp"
    fi
    echo "pass out quick on $iface route-to (utun50 10.77.0.2) inet proto udp from any to any port {$udp} user { >root } no state"
} >rules
pfctl -a "$anchor" -nf rules
token=$(pfctl -E 2>&1 | awk '/Token :/{print $3}')
[ -n "$token" ] || fail "Не удалось включить PF."
pfctl -a "$anchor" -f rules
kill -0 "$pid" || fail "utunws завершился."
touch "$ready"
while alive; do
    kill -0 "$pid" 2>/dev/null || fail "utunws завершился."
    ticks=0
    while [ "$ticks" -lt 10 ]; do
        sleep 0.1
        alive || exit 0
        ticks=$((ticks + 1))
    done
    current=$(route -n get default)
    [ "$(echo "$current" | awk '/interface:/{print $2;exit}')" = "$iface" ] &&
    [ "$(echo "$current" | awk '/gateway:/{print $2;exit}')" = "$gw" ] || fail "Сеть изменилась. Включите Zapret заново."
done
