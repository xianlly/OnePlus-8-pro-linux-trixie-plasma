#!/bin/sh
# Stage 30: hardware layer.
#
# Two rules learned the hard way (audit D3/D4):
#   * packages that form a runtime stack (network, desktop, IME) keep their
#     Recommends — dropping them is what removed wpasupplicant and broke WPA;
#   * every ExecStart= a unit references must exist and resolve its libraries,
#     including the locally built musl binaries that no package owns.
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
chroot_run "$ROOT" apt-get install -y \
    modemmanager network-manager bluetooth bluez \
    pipewire pipewire-pulse wireplumber \
    hexagonrpcd iio-sensor-proxy \
    fprintd alsa-ucm-conf alsa-utils 2>&1 | tail -5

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
[ -d /usr/local/nura ] && { warn "/usr/local/nura (1.3G) is NOT copied yet — see docs/AUDIT-ANSWER-Q1-Q9.md Q3"; }

say "ExecStart closure: every path a unit runs must exist and link cleanly"
bad=0
for u in "$ROOT"/etc/systemd/system/*.service "$ROOT"/usr/lib/systemd/system/*.service; do
    [ -f "$u" ] || continue
    for exe in $(awk -F= '/^ExecStart=/{print $2}' "$u" 2>/dev/null | awk '{print $1}' | grep '^/' | sed 's/^-//'); do
        if [ ! -x "$ROOT$exe" ]; then
            echo "  MISSING EXEC $exe  (from $(basename "$u"))"
            bad=$((bad+1))
            continue
        fi
        if chroot_run "$ROOT" ldd "$exe" 2>/dev/null | grep -q 'not found'; then
            echo "  UNRESOLVED LIBS $exe"
            chroot_run "$ROOT" ldd "$exe" 2>/dev/null | grep 'not found' | sed 's/^/      /'
            bad=$((bad+1))
        fi
    done
done
echo "  problems: $bad"
[ "$bad" -eq 0 ] || warn "ExecStart closure has $bad problem(s) — fix before trial boot"

say "services"
for unit in hexagonrpcd-sdsp.service iio-sensor-proxy.service qsee-supplicant.service \
            qsee-app-loader@gfp9608.service 81voltd.service bluetooth.service \
            NetworkManager.service ModemManager.service modem-wakeup-off.service; do
    chroot_run "$ROOT" systemctl enable "$unit" 2>&1 | grep -q 'Created symlink' && echo "  enabled $unit" || true
done
chroot_run "$ROOT" systemctl disable fprintd.service 2>/dev/null || true

say "done"
