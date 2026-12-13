#!/bin/sh
# Stage 40: Plasma session.
#
# greetd vt=7 (not 1: getty@tty1 would fight it) and the *desktop* shell first:
# Plasma Mobile 6.7.4's LockscreenOverlay swallows every tap after unlock, so a
# fresh rootfs should come up in a session that is known to be interactive.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "user accounts"
for f in passwd group shadow gshadow; do [ -f "/etc/$f" ] && cp -f "/etc/$f" "$ROOT/etc/$f"; done
chroot_run "$ROOT" getent passwd mobian >/dev/null || die "mobian user missing"
mkdir -p "$ROOT/home/mobian"
copy_contents "$ROOT/etc/skel" "$ROOT/home/mobian" 2>/dev/null || true
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian
# plasma cannot write its config if ~/.config is owned by root (audit D6 note)
mkdir -p "$ROOT/home/mobian/.config"
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.config
chroot_run "$ROOT" chmod 700 /home/mobian/.config

say "Plasma (no SDDM)"
chroot_run "$ROOT" apt-get install -y plasma-mobile plasma-workspace kwin-wayland \
    plasma-nm plasma-pa plasma-settings xdg-desktop-portal-kde polkitd \
    fonts-noto-cjk greetd tuigreet 2>&1 | tail -5
chroot_run "$ROOT" dpkg-query -W -f='  sddm: ${Status}\n' sddm 2>/dev/null || echo "  sddm: not installed (good)"

say "greetd"
exec_cmd=$(awk -F= '/^Exec=/{print $2; exit}' "$ROOT/usr/share/wayland-sessions/plasma.desktop" 2>/dev/null)
[ -n "$exec_cmd" ] || exec_cmd=startplasma-wayland
mkdir -p "$ROOT/etc/greetd"
cat > "$ROOT/etc/greetd/config.toml" <<EOF
[terminal]
vt = 7

# Start in the Plasma desktop shell. To try Plasma Mobile instead, replace the
# command with the Exec line of /usr/share/wayland-sessions/plasma-mobile.desktop
# (startplasmamobile) — but be aware of the LockscreenOverlay bug in 6.7.4.
[initial_session]
command = "${exec_cmd}"
user = "mobian"

[default_session]
command = "tuigreet --time --sessions /usr/share/wayland-sessions"
user = "greeter"
EOF

chroot_run "$ROOT" useradd -r -M -d /var/lib/greeter -s /usr/sbin/nologin greeter 2>/dev/null || true
chroot_run "$ROOT" systemctl set-default graphical.target 2>&1 | tail -1
chroot_run "$ROOT" systemctl enable greetd.service 2>&1 | tail -1 || true

say "done"
