#!/bin/sh
# Acceptance checks. Prints PASS/FAIL for every capability this port claims.
# Run as root on the device. Exits non-zero if anything fails.
. "$(dirname "$0")/lib.sh"

fails=0
pass() { printf '  PASS  %-34s %s\n' "$1" "${2:-}"; }
fail() { printf '  FAIL  %-34s %s\n' "$1" "${2:-}"; fails=$((fails+1)); }
skip() { printf '  skip  %-34s %s\n' "$1" "${2:-}"; }

say "system"
[ "$(uname -m)" = "aarch64" ] && pass "architecture" "$(uname -m)" || fail "architecture" "$(uname -m)"
grep -q forky /etc/os-release && pass "release" "forky" || skip "release" "$(. /etc/os-release; echo $PRETTY_NAME)"
failed=$(systemctl --failed --no-legend --no-pager 2>/dev/null | wc -l)
[ "$failed" -eq 0 ] && pass "failed units" "none" || fail "failed units" "$failed"

say "sensors"
if have_cmd hexagonrpcd || [ -x /usr/bin/hexagonrpcd ]; then
    pass "hexagonrpcd present"
else
    fail "hexagonrpcd present"
fi
[ "$(systemctl is-active hexagonrpcd-sdsp 2>/dev/null)" = active ] \
    && pass "hexagonrpcd-sdsp active" || fail "hexagonrpcd-sdsp active"
[ -c /dev/fastrpc-sdsp ] && pass "fastrpc device" "$(stat -c '%U:%G %a' /dev/fastrpc-sdsp 2>/dev/null)" \
    || fail "fastrpc device"
types=$(udevadm info -q property /sys/class/misc/fastrpc-sdsp 2>/dev/null | sed -n 's/^IIO_SENSOR_PROXY_TYPE=//p')
case "$types" in
  *ssc-accel*ssc-light*ssc-compass*) pass "udev sensor types" "$types" ;;
  *) fail "udev sensor types" "${types:-unset}" ;;
esac
n=$(qcom_tree_files)
[ "$n" -ge 100 ] && pass "sensor config tree" "$n files" || fail "sensor config tree" "$n files"
[ "$(systemctl is-active iio-sensor-proxy 2>/dev/null)" = active ] \
    && pass "iio-sensor-proxy active" || fail "iio-sensor-proxy active"
if have_cmd busctl; then
    props=$(timeout 10 monitor-sensor 2>/dev/null | grep -c '^=== Has')
    [ "${props:-0}" -ge 3 ] && pass "monitor-sensor sees sensors" "$props present" \
        || fail "monitor-sensor sees sensors" "$props present"
fi

say "fingerprint"
[ -e /dev/goodix_fp ] && pass "goodix device" || fail "goodix device"
[ "$(systemctl is-active qsee-supplicant 2>/dev/null)" = active ] \
    && pass "qsee-supplicant active" || fail "qsee-supplicant active"
[ "$(systemctl is-active 'qsee-app-loader@gfp9608' 2>/dev/null)" = active ] \
    && pass "gfp9608 TA loaded" || fail "gfp9608 TA loaded"
if busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
        net.reactivated.Fprint.Device Claim s "${FPRINT_USER:-mobian}" 2>/dev/null; then
    pass "fprintd claim"
    busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
        net.reactivated.Fprint.Device Release >/dev/null 2>&1 || true
else
    fail "fprintd claim"
fi

say "mobile data"
if have_cmd mmcli; then
    st=$(mmcli -m 0 2>/dev/null | sed -n 's/.*state: *//p' | head -1 | tr -d ' ')
    [ "$st" = connected ] && pass "modem state" "connected" || fail "modem state" "${st:-unknown}"
    ip -4 -o addr show qmapmux0.0 2>/dev/null | grep -q inet \
        && pass "qmapmux0.0 address" "$(ip -4 -o addr show qmapmux0.0 | awk '{print $4}')" \
        || fail "qmapmux0.0 address"
fi

say "suspend"
for d in /sys/bus/mhi/devices/mhi0/power/wakeup /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] || continue
    [ "$(cat "$d")" = disabled ] && pass "wakeup disabled $(basename $(dirname $(dirname $d)))" \
        || fail "wakeup disabled $(basename $(dirname $(dirname $d)))"
done
succ=$(cat /sys/power/suspend_stats/success 2>/dev/null || echo 0)
[ "$succ" -ge 1 ] && pass "has suspended at least once" "$succ" \
    || skip "has suspended at least once" "0 (test on battery)"

say "result"
if [ "$fails" -eq 0 ]; then
    echo "  ALL CHECKS PASSED"
else
    echo "  $fails CHECK(S) FAILED — see docs/ for the matching section"
    exit 1
fi
