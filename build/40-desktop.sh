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
say "shell defaults that must be in place before the first boot"
# Two settings, for two measured reasons (OnePlus 8 Pro, 2026-12-13):
#
#  * wizardRun=true: the restart timer (mobile-shell-restart.timer, 25 s after
#    boot) would kill the first-run wizard in the middle. The wizard also ends
#    with the shell locking itself, which is the state in which the upstream
#    LockscreenOverlay bug swallows every tap. Skipping it is both safer and
#    avoids that transition.
#  * Autolock/LockOnStartup off: so the shell is not sitting on the lock screen
#    when the restart timer fires — a restart while locked does not clear the
#    overlay. Locking with the power button still works.
# Neither of these alone fixes the tap bug; the restart does that.
cat > "$ROOT/home/mobian/.config/kscreenlockerrc" <<'EOF'
[Daemon]
Autolock=false
LockOnStartup=false
Timeout=0
EOF
cat > "$ROOT/home/mobian/.config/plasmamobilerc" <<'EOF'
[InitialStart]
wizardRun=true
EOF
chmod 644 "$ROOT/home/mobian/.config/kscreenlockerrc" "$ROOT/home/mobian/.config/plasmamobilerc"
chroot_run "$ROOT" chown 1000:1000 /home/mobian/.config/kscreenlockerrc /home/mobian/.config/plasmamobilerc

say "Plasma (no SDDM)"
chroot_run "$ROOT" apt-get install -y plasma-mobile plasma-workspace kwin-wayland \
    plasma-nm plasma-pa plasma-settings xdg-desktop-portal-kde polkitd \
    plasma-mobile-phone \
    fonts-noto-cjk greetd tuigreet 2>&1 | tail -5
chroot_run "$ROOT" dpkg-query -W -f='  sddm: ${Status}\n' sddm 2>/dev/null || echo "  sddm: not installed (good)"

say "drop the session that cannot work here"
# plasma.desktop starts plasmashell with corona "org.kde.plasma.desktop", which
# lives in the plasma-desktop package. Without it plasmashell logs
#   starting invalid corona "org.kde.plasma.desktop"
# and exits 1 in a restart loop -> a black screen with a working compositor.
# Verified on the device 2026-12-13. Either install plasma-desktop (464 extra
# packages) or do not offer the session; this build does the latter, so the
# greeter cannot lead anyone into a black screen.
[ -f "$ROOT/usr/share/wayland-sessions/plasma.desktop" ] && \
    mv "$ROOT/usr/share/wayland-sessions/plasma.desktop" \
       "$ROOT/usr/share/wayland-sessions/plasma.desktop.disabled-no-plasma-desktop"
ls "$ROOT/usr/share/wayland-sessions/" | sed 's/^/  session: /'

say "greetd"
# Plasma Mobile is the phone shell and the only session that works here: it is
# what plasma-mobile ships (startplasmamobile + the org.kde.plasma.mobileshell
# shell package, whose corona name matches).
exec_cmd=$(awk -F= '/^Exec=/{print $2; exit}' "$ROOT/usr/share/wayland-sessions/plasma-mobile.desktop" 2>/dev/null)
[ -n "$exec_cmd" ] || exec_cmd=startplasmamobile
mkdir -p "$ROOT/etc/greetd"
cat > "$ROOT/etc/greetd/config.toml" <<EOF
[terminal]
vt = 7

# Boot straight into Plasma Mobile. The desktop session is not installed (see
# above), so there is nothing else to pick unless someone adds plasma-desktop.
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

say "lock-screen fingerprint pieces (after plasma-mobile's own files)"
# plasma-mobile ships LockScreenState.qml and overwrites the files/ copy applied
# in stage 30. Restore the version that unlocks on any successful PAM result
# (fingerprint is non-interactive: hadPrompt stays false).
_QML=usr/share/plasma/shells/org.kde.plasma.mobileshell/contents/lockscreen/LockScreenState.qml
install -D -m 644 "$REPO/files/$_QML" "$ROOT/$_QML"
grep -q 'Unlock on any success' "$ROOT/$_QML" || die "lock-screen QML patch was lost"
# kscreenlocker 6.3.5 greeter on the layer-shell Top layer, so the fingerprint
# ring (Overlay layer) is visible above the lock screen. Stock 6.3.5 uses
# Overlay and hides it; see patches/README.md for the source patch and build.
#
# The patched .deb is kept in the repo (debs/) because it was once lost: the
# r7 image shipped the stock greeter (md5 1b8a3e2d...) and the ring stayed
# invisible on the lock screen until 2026-12-17. $DEBS wins if it has one.
_ks="$DEBS/libkscreenlocker6_6.3.5-1_arm64.deb"
[ -f "$_ks" ] || _ks="$REPO/debs/libkscreenlocker6_6.3.5-1_arm64.deb"
cp -f "$_ks" "$ROOT/tmp/" \
    || die "missing libkscreenlocker6_6.3.5-1_arm64.deb (patched kscreenlocker, repo debs/)"
chroot_run "$ROOT" dpkg -i /tmp/libkscreenlocker6_6.3.5-1_arm64.deb 2>&1 | tail -2
rm -f "$ROOT/tmp/libkscreenlocker6_6.3.5-1_arm64.deb"
_greeter="$ROOT/usr/lib/aarch64-linux-gnu/libexec/kscreenlocker_greet"
[ "$(md5sum "$_greeter" | awk '{print $1}')" = "e3ba6587aef336ef1b200a48dc21b8a9" ] \
    || die "the kscreenlocker greeter is not the patched build — the fingerprint ring will be hidden"

# spacebar 6.3.4's daemon, on every bearerAdded, disconnects and deletes every
# *other* bearer (lib/telephonySupport/modemcontroller.cpp): 81voltd's IMS bearer
# and NM's CTNET bearer therefore kill each other, NM fails with
# 'modem-no-carrier' and 81voltd logs 'Bearer removed remotely'. Upstream master
# removed the loop; this deb is 6.3.4 rebuilt with it deleted
# (patches/spacebar-6.3.4-remove-deleteBearer.patch). Verified on the device
# 2026-12-18: CTNET (qmapmux0.1) and IMS (qmapmux0.0) coexist.
_sb="$DEBS/spacebar_6.3.4-1_arm64.deb"
[ -f "$_sb" ] || _sb="$REPO/debs/spacebar_6.3.4-1_arm64.deb"
cp -f "$_sb" "$ROOT/tmp/" \
    || die "missing spacebar_6.3.4-1_arm64.deb (patched spacebar, repo debs/)"
chroot_run "$ROOT" dpkg -i /tmp/spacebar_6.3.4-1_arm64.deb 2>&1 | tail -2
rm -f "$ROOT/tmp/spacebar_6.3.4-1_arm64.deb"
[ "$(md5sum "$ROOT/usr/lib/aarch64-linux-gnu/libexec/spacebar-daemon" | awk '{print $1}')" \
    = "19648c6322dc79e19062147bc8b3b551" ] \
    || die "the spacebar daemon is not the patched build — it will delete the CTNET/IMS bearer"

# plasma-dialer 6.3.5's in-call Speaker/Mute buttons never update toggledOn
# (upstream 979e4eda), so tapping Speaker does nothing. Patched deb; the call
# audio itself is handled by sdx55-callaudios (see files/ + the CallAudio
# D-Bus activation file that points at it instead of the stock callaudiod).
_pd="$DEBS/plasma-dialer_6.3.5-1_arm64.deb"
[ -f "$_pd" ] || _pd="$REPO/debs/plasma-dialer_6.3.5-1_arm64.deb"
cp -f "$_pd" "$ROOT/tmp/" \
    || die "missing plasma-dialer_6.3.5-1_arm64.deb (patched plasma-dialer, repo debs/)"
chroot_run "$ROOT" dpkg -i /tmp/plasma-dialer_6.3.5-1_arm64.deb 2>&1 | tail -2
rm -f "$ROOT/tmp/plasma-dialer_6.3.5-1_arm64.deb"
[ "$(md5sum "$ROOT/usr/bin/plasma-dialer" | awk '{print $1}')" = "6bfb661d700702f0598bb970a9b07be7" ] \
    || die "the plasma-dialer is not the patched build — the in-call speaker button will not work"

# The CallAudio D-Bus activation must point at our sdx55-callaudiod stand-in.
# The callaudiod package (pulled by plasma-mobile-phone above) installs its own
# file pointing at /usr/bin/callaudiod, which clobbers the stage 30 overlay;
# stock callaudiod finds no voice profile on this card and does nothing.
install -D -m 644 "$REPO/files/usr/share/dbus-1/services/org.mobian_project.CallAudio.service" \
    "$ROOT/usr/share/dbus-1/services/org.mobian_project.CallAudio.service"

say "done"
