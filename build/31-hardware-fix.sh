#!/bin/sh
# Stage 30b: finish the hardware layer — the runtime packages that were skipped
# when a bogus package name aborted the batch, and the mhi-net ModemManager
# downgrade.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "runtime packages (corrected list)"
chroot_run "$ROOT" apt-get install -y --no-install-recommends \
    modemmanager network-manager bluetooth bluez \
    pipewire pipewire-pulse wireplumber wireplumber-doc \
    hexagonrpcd iio-sensor-proxy \
    fprintd libpam-fprintd \
    alsa-ucm-conf alsa-utils \
    systemd-timesyncd sudo 2>&1 | tail -6

say "mhi-net ModemManager (patched build, downgrade allowed)"
mkdir -p "$ROOT/tmp/debs"
cp -f "$DEBS"/modemmanager_1.24.2-2_arm64_mhi-net.deb "$ROOT/tmp/debs/" 2>/dev/null || true
chroot_run "$ROOT" apt-get install -y --allow-downgrades \
    /tmp/debs/modemmanager_1.24.2-2_arm64_mhi-net.deb 2>&1 | tail -6
rm -rf "$ROOT/tmp/debs"

say "fastrpc user"
chroot_run "$ROOT" getent passwd fastrpc || \
    chroot_run "$ROOT" useradd -r -g fastrpc -d /var/lib/fastrpc -s /usr/sbin/nologin fastrpc
chroot_run "$ROOT" getent group fastrpc

say "verify"
chroot_run "$ROOT" dpkg-query -W -f='  ${Package} ${Version}\n' \
    modemmanager 81voltd hexagonrpcd iio-sensor-proxy fprintd network-manager bluetooth 2>/dev/null || true
echo "  binaries:"
for b in usr/bin/mmcli usr/sbin/81voltd usr/bin/hexagonrpcd usr/sbin/iio-sensor-proxy; do
    [ -e "$ROOT/$b" ] && echo "    /$b" || echo "    /$b MISSING"
done

say "enable the units that exist now"
for unit in hexagonrpcd-sdsp.service iio-sensor-proxy.service \
            qsee-supplicant.service 81voltd.service \
            bluetooth.service NetworkManager.service ModemManager.service \
            modem-wakeup-off.service systemd-timesyncd.service; do
    if [ -e "$ROOT/usr/lib/systemd/system/$unit" ] || \
       [ -e "$ROOT/lib/systemd/system/$unit" ] || \
       [ -e "$ROOT/etc/systemd/system/$unit" ]; then
        enable_unit "$unit"
    else
        warn "still missing: $unit"
    fi
done

say "qsee-app-loader template needs the TA binary name"
ls "$ROOT/etc/systemd/system/qsee-app-loader@.service.d/" 2>/dev/null | sed 's/^/  /'
find "$ROOT" -name 'gfp9608*' 2>/dev/null | head -3 | sed 's/^/  TA: /'

say "done"
du -sh "$ROOT"
