#!/bin/sh
# Stage 40: Plasma Mobile desktop, user accounts, session auto-login.
# No display manager is installed: greetd starts the Plasma session directly,
# which is the only path that boots reliably on this device.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

say "user accounts (mirror the live system: mobian=1000, fastrpc)"
for f in passwd group shadow gshadow; do
    [ -f "/etc/$f" ] && cp -f "/etc/$f" "$ROOT/etc/$f"
done
chroot_run "$ROOT" getent passwd mobian || die "mobian user missing"
mkdir -p "$ROOT/home/mobian"
chroot_run "$ROOT" chown 1000:1000 /home/mobian
if [ -d "$ROOT/etc/skel" ]; then
    copy_contents "$ROOT/etc/skel" "$ROOT/home/mobian"
    chroot_run "$ROOT" chown -R 1000:1000 /home/mobian
fi

say "Plasma Mobile (no SDDM)"
chroot_run "$ROOT" apt-get install -y \
    plasma-mobile plasma-workspace kwin-wayland \
    plasma-nm plasma-pa plasma-settings plasma-discover \
    xdg-desktop-portal-kde polkitd fonts-noto-cjk \
    pipewire pipewire-pulse wireplumber \
    greetd tuigreet 2>&1 | tail -8

say "make sure no display manager got pulled in"
chroot_run "$ROOT" dpkg-query -W -f='  sddm: ${Status}\n' sddm 2>/dev/null || echo "  sddm: not installed (good)"
ls "$ROOT/usr/share/wayland-sessions/" 2>/dev/null | sed 's/^/  session: /'

say "greetd: start the Plasma session directly, tuigreet as the manual fallback"
exec_cmd=$(awk -F= '/^Exec=/{print $2; exit}' "$ROOT/usr/share/wayland-sessions/plasma-mobile.desktop" 2>/dev/null || true)
[ -n "$exec_cmd" ] || exec_cmd=startplasma-wayland
echo "  plasma-mobile Exec: $exec_cmd"
mkdir -p "$ROOT/etc/greetd"
cat > "$ROOT/etc/greetd/config.toml" <<EOF
[terminal]
vt = 1

# Boot straight into Plasma Mobile. If it ever breaks, SSH in and either fix it
# or comment this block out: tuigreet then lets you pick another session.
[initial_session]
command = "${exec_cmd}"
user = "mobian"

[default_session]
command = "tuigreet --time --remember --cmd ${exec_cmd}"
user = "greeter"
EOF
cat "$ROOT/etc/greetd/config.toml"

say "greeter user for tuigreet"
chroot_run "$ROOT" useradd -r -M -d /var/lib/greeter -s /usr/sbin/nologin greeter 2>/dev/null || echo "  greeter exists"

say "services"
for unit in greetd.service NetworkManager.service bluetooth.service \
            hexagonrpcd-sdsp.service iio-sensor-proxy.service \
            qsee-supplicant.service 81voltd.service modem-wakeup-off.service; do
    if [ -e "$ROOT/usr/lib/systemd/system/$unit" ] || [ -e "$ROOT/lib/systemd/system/$unit" ] || \
       [ -e "$ROOT/etc/systemd/system/$unit" ]; then
        enable_unit "$unit"
    else
        warn "missing unit: $unit"
    fi
done

say "default target"
chroot_run "$ROOT" systemctl set-default graphical.target 2>&1 | tail -2

say "done"
du -sh "$ROOT"
