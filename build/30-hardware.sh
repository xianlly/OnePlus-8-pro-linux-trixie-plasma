#!/bin/sh
# Stage 30: hardware layer.
#
# Two rules learned the hard way (audit D3/D4):
#   * packages that form a runtime stack (network, desktop, IME) keep their
#     Recommends — dropping them is what removed wpasupplicant and broke WPA;
#   * the locally built musl binaries that no package owns must be copied
#     explicitly. The closure check that proves they all resolve lives in stage
#     62, which runs *after* every copying stage — in stage 30 it could not see
#     the fingerprint runtime that stage 35 installs.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

say "overlay files/ (skip etc/apt: the build sets its own mirror)"
tar -C "$REPO/files" -cpf - --exclude=./etc/apt --exclude=./etc/locale.conf . \
    2>/dev/null | tar -C "$ROOT" -xpf - 2>/dev/null

say "fastrpc user/group"
chroot_run "$ROOT" getent group fastrpc >/dev/null || chroot_run "$ROOT" groupadd -r fastrpc
chroot_run "$ROOT" getent passwd fastrpc >/dev/null || \
    chroot_run "$ROOT" useradd -r -g fastrpc -d /var/lib/fastrpc -s /usr/sbin/nologin fastrpc

say "runtime packages (recommends ON — do not add --no-install-recommends here)"
# Deliberately NOT installed here: Debian's `fprintd` / `libfprint-2-2`.
# They ship /usr/share/dbus-1/system-services/net.reactivated.Fprint.service with
# Exec=/usr/libexec/fprintd, which overwrites the Nura one we need
# (Exec=/usr/local/bin/fprintd-daemon). D-Bus would then activate a daemon built
# without the goodixoplus driver and fingerprint devices would enumerate as 0.
# `libpam-fprintd` drags both of them back in; it is a P4 decision, not P1.
chroot_run "$ROOT" apt-get install -y \
    modemmanager network-manager bluetooth bluez \
    pipewire pipewire-pulse wireplumber \
    hexagonrpcd iio-sensor-proxy \
    alsa-ucm-conf alsa-utils 2>&1 | tail -5

say "patched packages"
mkdir -p "$ROOT/tmp/debs"
for deb in "$DEBS"/81voltd_*.deb "$DEBS"/modemmanager_*mhi-net*.deb; do
    [ -f "$deb" ] || continue
    cp -f "$deb" "$ROOT/tmp/debs/"
    chroot_run "$ROOT" apt-get install -y --allow-downgrades "/tmp/debs/$(basename "$deb")" \
        2>&1 | tail -2
done
rm -rf "$ROOT/tmp/debs"

say "locally built binaries no package owns (see build/assets.manifest)"
for f in /usr/sbin/qsee-supplicant /usr/sbin/qsee-app-loader /usr/bin/hexagonrpcd \
         /usr/local/bin/fprintd-daemon; do
    [ -e "$f" ] || { warn "missing on this host: $f"; continue; }
    mkdir -p "$ROOT$(dirname "$f")"
    cp -a "$f" "$ROOT$f"
done
for f in /lib/ld-musl-aarch64.so.1 /lib/libc.musl-aarch64.so.1 /lib/libhexagonrpc.so.0.5; do
    [ -e "$f" ] && cp -a "$f" "$ROOT/lib/"
done
[ -d /usr/local/nura ] || die "host has no /usr/local/nura — stage 35 cannot build the fingerprint runtime"
say "  /usr/local/nura is trimmed by stage 35 (build/nura-fprintd.closure)"

say "services"
for unit in hexagonrpcd-sdsp.service iio-sensor-proxy.service qsee-supplicant.service \
            qsee-app-loader@gfp9608.service 81voltd.service bluetooth.service \
            NetworkManager.service ModemManager.service modem-wakeup-off.service; do
    chroot_run "$ROOT" systemctl enable "$unit" 2>&1 | grep -q 'Created symlink' && echo "  enabled $unit" || true
done
chroot_run "$ROOT" systemctl disable fprintd.service 2>/dev/null || true

say "done"
