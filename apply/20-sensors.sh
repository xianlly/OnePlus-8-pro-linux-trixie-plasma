#!/bin/sh
# Bring up the SSC sensor stack: accel + proximity + light + compass.
# Prints precise instructions instead of guessing when vendor material is absent.
. "$(dirname "$0")/lib.sh"

need_root

say "1/5 prerequisites"
have_cmd udevadm || die "udevadm missing"
dpkg -s iio-sensor-proxy >/dev/null 2>&1 || die "iio-sensor-proxy is not installed"

iio_ver=$(dpkg-query -W -f='${Version}' iio-sensor-proxy 2>/dev/null || echo "?")
echo "   iio-sensor-proxy: $iio_ver"
case "$iio_ver" in
    3.9*|4.*) : ;;
    *) warn "3.9 or newer is required for ambient light and compass (this is $iio_ver)" ;;
esac
dpkg -s libssc2 >/dev/null 2>&1 && echo "   libssc2: $(dpkg-query -W -f='${Version}' libssc2)"

if ! have_cmd hexagonrpcd && [ ! -x /usr/bin/hexagonrpcd ]; then
    die "hexagonrpcd not found — install the Nura/Mobian sensor daemon (see vendor/README.md)"
fi
echo "   hexagonrpcd: $(command -v hexagonrpcd || echo /usr/bin/hexagonrpcd)"

say "2/5 sensor configuration tree (/usr/share/qcom)"
n=$(qcom_tree_files)
echo "   files under /usr/share/qcom: $n"
if [ "$n" -lt 100 ]; then
    warn "the OnePlus OTA sensor tree looks incomplete (expected ~716 files)."
    warn "enable oneplus-ota-fetch.service, or run: systemctl start oneplus-ota-fetch"
    warn "WARNING: 'no accel sensor available' is the symptom of a missing tree."
fi

say "3/5 fastrpc user/group and device permissions"
getent passwd fastrpc >/dev/null || die "fastrpc user missing — run ./apply/10-install-files.sh first"
cat > /usr/lib/udev/rules.d/60-hexagonrpcd.rules <<'EOF'
SUBSYSTEM=="misc", KERNEL=="fastrpc-*", OWNER="fastrpc", GROUP="fastrpc", MODE="660"
EOF
udevadm control --reload
udevadm trigger --subsystem-match=misc --action=change

say "4/5 registry ownership"
mkdir -p /var/lib/hexagonrpcd/sensors-registry
chown root:root /var/lib/hexagonrpcd
chown -R fastrpc:fastrpc /var/lib/hexagonrpcd/sensors-registry

say "5/5 enable and start"
systemctl daemon-reload
systemctl enable hexagonrpcd-sdsp.service
systemctl enable iio-sensor-proxy.service
systemctl reset-failed hexagonrpcd-sdsp iio-sensor-proxy 2>/dev/null || true
systemctl restart hexagonrpcd-sdsp.service
sleep 8
systemctl restart iio-sensor-proxy.service
sleep 8

echo
echo "hexagonrpcd-sdsp : $(systemctl is-active hexagonrpcd-sdsp)"
echo "iio-sensor-proxy : $(systemctl is-active iio-sensor-proxy)"
echo
say "now REBOOT ONCE"
cat <<'EOF'
The DSP builds its sensor table only when the SLPI starts. If you installed the
sensor configuration tree while the DSP was already running, the table stays
empty until the next boot and you will see:

    iio-sensor-proxy: No 'accel' sensor available
    iio-sensor-proxy: No sensors or missing kernel drivers for the sensors. Exiting

That is expected before the reboot, not a failure of this script.
EOF
