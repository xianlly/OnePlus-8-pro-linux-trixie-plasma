#!/bin/sh
# Stage 30: hardware support, taken from the repository's validated overlay.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

say "overlay files/ (udev rules, modprobe.d, systemd units, NetworkManager)"
[ -d "$REPO/files" ] || die "files/ missing in $REPO"
# etc/apt is deliberately skipped: the build sets its own mirror (stage 15).
tar -C "$REPO/files" -cpf - \
    --exclude=./etc/apt \
    --exclude=./etc/locale.conf \
    . 2>/dev/null | tar -C "$ROOT" -xpf - 2>/dev/null
echo "  units:"
find "$ROOT/etc/systemd/system" -maxdepth 1 -name '*.service' 2>/dev/null | sed 's|.*/|    |'
echo "  udev rules:"
ls "$ROOT/etc/udev/rules.d" 2>/dev/null | sed 's/^/    /'

say "fastrpc user/group (hexagonrpcd drops privileges)"
chroot_run "$ROOT" groupadd -r fastrpc 2>/dev/null || echo "  group exists"
chroot_run "$ROOT" useradd -r -g fastrpc -d /var/lib/fastrpc -s /usr/sbin/nologin fastrpc 2>/dev/null || echo "  user exists"

say "runtime packages"
chroot_run "$ROOT" apt-get install -y --no-install-recommends \
    modemmanager network-manager bluetooth bluez pipewire pipewire-pulse wireplumber \
    hexagonrpcd iio-sensor-proxy fprintd libpam-fprintd \
    alsa-ucm-conf alsa-utils rfkill-less 2>&1 | tail -5 || true
# rfkill-less may not exist; retry without it
chroot_run "$ROOT" apt-get install -y --no-install-recommends \
    alsa-ucm-conf alsa-utils 2>&1 | tail -3 || true

say "patched packages (81voltd + mhi-net ModemManager)"
mkdir -p "$ROOT/tmp/debs"
cp -f "$DEBS"/81voltd_1.2.0-2np1_arm64.deb "$ROOT/tmp/debs/" 2>/dev/null || true
cp -f "$DEBS"/modemmanager_1.24.2-2_arm64_mhi-net.deb "$ROOT/tmp/debs/" 2>/dev/null || true
ls "$ROOT/tmp/debs"
chroot_run "$ROOT" apt-get install -y /tmp/debs/81voltd_1.2.0-2np1_arm64.deb 2>&1 | tail -5 || warn "81voltd install failed"
chroot_run "$ROOT" apt-get install -y /tmp/debs/modemmanager_1.24.2-2_arm64_mhi-net.deb 2>&1 | tail -6 || warn "ModemManager install failed"
rm -rf "$ROOT/tmp/debs"

say "verify the two critical pieces"
chroot_run "$ROOT" dpkg-query -W -f='  ${Package} ${Version} ${Status}\n' modemmanager 81voltd 2>/dev/null || true
ls "$ROOT/usr/sbin/81voltd" "$ROOT/usr/bin/mmcli" 2>/dev/null || true

say "services"
for unit in hexagonrpcd-sdsp.service iio-sensor-proxy.service \
            qsee-supplicant.service qsee-app-loader@gfp9608.service \
            81voltd.service bluetooth.service NetworkManager.service \
            modem-wakeup-off.service; do
    if [ -e "$ROOT/usr/lib/systemd/system/$unit" ] || \
       [ -e "$ROOT/lib/systemd/system/$unit" ] || \
       [ -e "$ROOT/etc/systemd/system/$unit" ]; then
        enable_unit "$unit"
    else
        warn "unit not present: $unit"
    fi
done

say "fingerprint must stay D-Bus activated"
chroot_run "$ROOT" systemctl disable fprintd.service 2>/dev/null || true

say "done"
du -sh "$ROOT"
