#!/bin/sh
# Stage 60: policy + the things that keep the device reachable after the swap.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "remote access must survive the swap"
chroot_run "$ROOT" apt-get install -y openssh-server 2>&1 | tail -3
enable_unit ssh.service
mkdir -p "$ROOT/root/.ssh"
[ -f /root/.ssh/authorized_keys ] && cp -f /root/.ssh/authorized_keys "$ROOT/root/.ssh/" && echo "  root authorized_keys copied"
mkdir -p "$ROOT/home/mobian/.ssh"
[ -f /home/mobian/.ssh/authorized_keys ] && cp -f /home/mobian/.ssh/authorized_keys "$ROOT/home/mobian/.ssh/" && echo "  mobian authorized_keys copied"
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.ssh 2>/dev/null || true
chmod 700 "$ROOT/root/.ssh" "$ROOT/home/mobian/.ssh" 2>/dev/null || true
chmod 600 "$ROOT/root/.ssh/authorized_keys" "$ROOT/home/mobian/.ssh/authorized_keys" 2>/dev/null || true

say "network profiles (the repo strips credentials, so take the live ones)"
cp -a /etc/NetworkManager/system-connections/. "$ROOT/etc/NetworkManager/system-connections/" 2>/dev/null || true
chmod 600 "$ROOT"/etc/NetworkManager/system-connections/* 2>/dev/null || true
ls "$ROOT/etc/NetworkManager/system-connections/" 2>/dev/null | sed 's/^/  /'

say "power policy: keep the power-first sleep behaviour"
mkdir -p "$ROOT/home/mobian/.config"
cat > "$ROOT/home/mobian/.config/powerdevilrc" <<'EOF'
[AC][SuspendSession]
suspendType=8
idleTime=300000
EOF
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.config/powerdevilrc

say "no Phosh / phrog leftovers in a clean Plasma image"
chroot_run "$ROOT" dpkg-query -W -f='  ${Package} ${Version}\n' phosh phrog phoc 2>/dev/null || echo "  none installed (clean)"

say "mask anything that would fight the session"
for unit in sddm.service lightdm.service gdm3.service ibus-daemon.service; do
    [ -e "$ROOT/lib/systemd/system/$unit" ] && disable_unit "$unit"
done

say "clean caches to keep the image small"
chroot_run "$ROOT" apt-get clean 2>/dev/null || true
rm -rf "$ROOT/var/cache/apt/archives/"*.deb 2>/dev/null || true
rm -rf "$ROOT/tmp/"* 2>/dev/null || true

say "final inventory"
chroot_run "$ROOT" bash -c 'echo "  packages: $(dpkg -l | grep -c "^ii")"; echo "  size: $(du -sh / | cut -f1)"' 2>/dev/null || true
du -sh "$ROOT"
