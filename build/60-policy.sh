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

# CTNET is the mobile-data APN. In this rootfs the modem stays in ModemManager
# state "enabling / power state off", so every activation attempt dies in the
# need-auth -> prepare loop within about 2 s (measured 28 attempts per minute),
# NetworkManager raises a notification for each one, and the mobile shell's
# notification popups keep re-creating the LockscreenOverlay until every tap on
# the screen is swallowed (the phone looks booted, the power menu works, nothing
# can be pressed). Turning auto-connection off stops the loop; mobile data can
# be brought up by hand once the modem problem is understood. This is the single
# change that made the shell usable, verified on the device 2026-12-13.
CTNET="$ROOT/etc/NetworkManager/system-connections/CTNET.nmconnection"
if [ -f "$CTNET" ]; then
    if grep -q '^autoconnect=' "$CTNET"; then
        sed -i 's/^autoconnect=.*/autoconnect=false/' "$CTNET"
    else
        awk '/^\[connection\]$/{print; print "autoconnect=false"; next} {print}' "$CTNET" > "$CTNET.tmp"
        mv "$CTNET.tmp" "$CTNET"
    fi
    chmod 600 "$CTNET"
    echo "  CTNET: autoconnect=false"
fi
grep -q '^autoconnect=false' "$CTNET" 2>/dev/null && echo "  CTNET auto-connect disabled (stops the notification storm)" || \
    warn "CTNET autoconnect not disabled — the notification storm may return"

say "power policy"
# Automatic suspend is OFF. Measured on trixie 2026-12-14: with
#   [AC][SuspendSession] suspendType=8 idleTime=300000
# PowerDevil asks for suspend every 5 idle minutes. While charging the kernel
# refuses it ("battery is charging, not suspending"), systemd-suspend.service
# fails, and the modem is gone afterwards until a reboot (mmcli: "No modems were
# found"; mhi0 loses its channels while mhi1 keeps bouncing M0/M1). The same
# suspend attempt also cost the mobile data connection on the live system.
# Suspend stays manual until the SDX55-over-suspend path is fixed (see
# docs/TRIXIE-CONTROL-2026-12-13.md). Screen blanking/Dim can still be enabled.
mkdir -p "$ROOT/home/mobian/.config"
cat > "$ROOT/home/mobian/.config/powerdevilrc" <<'EOF'
[AC][SuspendSession]
suspendType=0
idleTime=0
[AC][DimDisplay]
idleTime=300000
[AC][DPMSControl]
idleTime=600000
[Battery][SuspendSession]
suspendType=0
idleTime=0
EOF
chroot_run "$ROOT" chown 1000:1000 /home/mobian/.config/powerdevilrc

say "caches"
chroot_run "$ROOT" apt-get clean 2>/dev/null || true
rm -f "$ROOT"/var/cache/apt/archives/*.deb 2>/dev/null || true
