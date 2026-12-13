#!/bin/sh
# Stage 60: remote access, network profiles, power policy.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "openssh + host keys (audit D7: keys were never generated)"
chroot_run "$ROOT" apt-get install -y openssh-server 2>&1 | tail -2
chroot_run "$ROOT" ssh-keygen -A
chroot_run "$ROOT" systemctl enable ssh.service 2>&1 | tail -1 || true
mkdir -p "$ROOT/run/sshd"
printf 'd /run/sshd 0755 root root -\n' > "$ROOT/usr/lib/tmpfiles.d/openssh-server.conf"
for k in ed25519 rsa; do
    [ -s "$ROOT/etc/ssh/ssh_host_${k}_key" ] && echo "  host key ok: $k" || warn "missing host key: $k"
done

say "authorized keys"
mkdir -p "$ROOT/root/.ssh" "$ROOT/home/mobian/.ssh"
[ -f /root/.ssh/authorized_keys ] && cp -f /root/.ssh/authorized_keys "$ROOT/root/.ssh/"
[ -f /home/mobian/.ssh/authorized_keys ] && cp -f /home/mobian/.ssh/authorized_keys "$ROOT/home/mobian/.ssh/"
chroot_run "$ROOT" chown -R 1000:1000 /home/mobian/.ssh 2>/dev/null || true
chmod 700 "$ROOT/root/.ssh" "$ROOT/home/mobian/.ssh" 2>/dev/null || true
chmod 600 "$ROOT"/root/.ssh/authorized_keys "$ROOT"/home/mobian/.ssh/authorized_keys 2>/dev/null || true

say "network profiles from the live system (repo copy is sanitised)"
mkdir -p "$ROOT/etc/NetworkManager/system-connections"
cp -a /etc/NetworkManager/system-connections/. "$ROOT/etc/NetworkManager/system-connections/" 2>/dev/null || true
chmod 600 "$ROOT"/etc/NetworkManager/system-connections/* 2>/dev/null || true

say "power policy"
mkdir -p "$ROOT/home/mobian/.config"
cat > "$ROOT/home/mobian/.config/powerdevilrc" <<'EOF'
[AC][SuspendSession]
suspendType=8
idleTime=300000
EOF
chroot_run "$ROOT" chown 1000:1000 /home/mobian/.config/powerdevilrc

say "caches"
chroot_run "$ROOT" apt-get clean 2>/dev/null || true
rm -f "$ROOT"/var/cache/apt/archives/*.deb 2>/dev/null || true
