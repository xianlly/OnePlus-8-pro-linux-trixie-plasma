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

# CTNET is the mobile-data APN. With the patched ModemManager + libqmi 1.38
# (docs/MOBILE-DATA-2026-12-14.md) it works, so it should auto-connect.
# NetworkManager 1.52 also *falls back* to the next connection on the same device
# after an activation fails, even if that connection has autoconnect=no. The build
# host's other gsm profile ("China Telecom - CTLTE", apn=ctlte, password-flags=1)
# needs an interactive password: at the 2026-12-15 r2/r3 boots the prompt came up,
# and its failed activation took the modem into MHI recovery ("reset failed /
# Recovery failed: -25", "No modems were found"). So remove every gsm profile except
# CTNET instead of merely disabling its auto-connect.
for f in "$ROOT"/etc/NetworkManager/system-connections/*.nmconnection; do
    [ -f "$f" ] || continue
    _id=$(sed -n 's/^id=//p' "$f" | head -1)
    _type=$(sed -n 's/^type=//p' "$f" | head -1)
    if [ "$_type" = "gsm" ] && [ "$_id" != "CTNET" ]; then
        rm -f "$f"
        echo "  removed extra gsm profile: $_id"
    fi
done

# CTNET: auto-connect ON (2026-12-18).
# The Plasma Mobile quick-settings "mobile data" switch and the cellular
# settings only flip NetworkManager's wwan radio / the modem device's
# Autoconnect (NetworkManager::setWwanEnabled / Device::setAutoconnect). With
# autoconnect=false in the profile those toggles could not bring CTNET up at
# all: data was reachable only with a manual `nmcli con up CTNET`.
# Keep the default retry count (do NOT set autoconnect-retries=0): the modem can
# sit in 'enabling' (DeviceNotReady) for a while at boot, and with auto-connect
# + infinite retries NM fired a failed activation every ~2 s, the notification
# popups kept re-creating the mobile shell's LockscreenOverlay and the desktop
# showed only the wallpaper and swallowed every touch (r4, 2026-12-15 23:45).
# Verified on r9 (2026-12-18 23:53): after a reboot CTNET auto-activated with
# IMS/81voltd up too, qmapmux0.1 got IPv4+IPv6 and TCP over it worked.
CTNET="$ROOT/etc/NetworkManager/system-connections/CTNET.nmconnection"
if [ -f "$CTNET" ]; then
    # the repo copy is sanitised (password=REDACTED); the real one comes from the
    # build host's live connection
    if grep -q '^password=REDACTED' "$CTNET" || ! grep -q '^password=' "$CTNET"; then
        die "CTNET has no real password in $CTNET — set it on the build host (nmcli con mod CTNET gsm.password …) before building"
    fi
    if grep -q '^autoconnect=' "$CTNET"; then
        sed -i 's/^autoconnect=.*/autoconnect=true/' "$CTNET"
    else
        awk '/^\[connection\]$/{print; print "autoconnect=true"; next} {print}' "$CTNET" > "$CTNET.tmp"
        mv "$CTNET.tmp" "$CTNET"
    fi
    # no infinite retry loop (default retries only)
    sed -i '/^autoconnect-retries=/d' "$CTNET"
    chmod 600 "$CTNET"
    echo "  CTNET: autoconnect=true, password present"
else
    warn "CTNET.nmconnection missing — mobile data will not come up"
fi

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
