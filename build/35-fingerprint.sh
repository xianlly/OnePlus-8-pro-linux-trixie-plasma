#!/bin/sh
# Stage 35: the fingerprint runtime — a *trimmed* /usr/local/nura.
#
# fprintd.service runs /usr/local/bin/fprintd-daemon, which execs
# /usr/local/nura/bin/fprintd (a musl build) with LD_LIBRARY_PATH=/usr/local/nura/lib.
# The whole nura tree is 1.27 GiB; the files actually needed are 21 (see
# nura-fprintd.closure). Proven sufficient on the device: with only those files,
# `fprintd --help` resolves every library and exits 0.
#
# Not shipped: /usr/sbin/goodix-fp-overlay. It is dead code (needs Qt_6.12, no unit
# or PAM entry invokes it) and it drags in 249 MiB of musl Mesa/LLVM. forky has no
# layer-shell-qt-dev, so it cannot be rebuilt against Debian Qt either.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"
LIST="$REPO/build/nura-fprintd.closure"
[ -f "$LIST" ] || die "missing $LIST"

say "trimmed nura runtime (audit Q3 = trim, Q4 = overlay not shipped)"
say "copy + verify"
n=0
while read -r sum path; do
    case "$sum" in ''|'#'*) continue ;; esac
    [ -e "$path" ] || die "missing on this host: $path"
    cp -a --parents "$path" "$ROOT"
    # sonames are symlinks: carry the target file too or the link dangles
    tgt=$(readlink -f "$path")
    [ "$tgt" = "$path" ] || cp -a --parents "$tgt" "$ROOT"
    got=$(sha256sum "$ROOT$path" | cut -d' ' -f1)
    [ "$got" = "$sum" ] || die "hash mismatch for $path (want $sum, got $got)"
    n=$((n+1))
done < "$LIST"
echo "  verified $n entries"
du -sh "$ROOT/usr/local/nura" 2>/dev/null

say "the daemon must resolve and run with this tree alone"
bad=0
for exe in /usr/local/nura/bin/fprintd; do
    out=$(chroot_run "$ROOT" env LD_LIBRARY_PATH=/usr/local/nura/lib ldd "$exe" 2>&1 || true)
    if printf '%s\n' "$out" | grep -q 'not found'; then
        printf '%s\n' "$out" | grep 'not found' | sed 's/^/  MISSING /'
        bad=1
    fi
done
[ "$bad" -eq 0 ] || die "fingerprint runtime does not resolve"
echo "  ldd: clean"

if chroot_run "$ROOT" env LD_LIBRARY_PATH=/usr/local/nura/lib /usr/local/nura/bin/fprintd --help >/dev/null 2>&1; then
    echo "  smoke: fprintd --help exits 0"
else
    die "fingerprint runtime does not start — do not ship this rootfs"
fi

say "fprintd D-Bus policy and polkit actions (the nura daemon is installed by hand)"
# Without the distro fprintd package's policy files the daemon dies with
#   Failed to get name: net.reactivated.Fprint
# and fprintd-list reports
#   Action net.reactivated.fprint.device.verify is not registered
# Both files live in files/ now; proven on the device 2026-12-14.
for f in /usr/share/dbus-1/system.d/net.reactivated.Fprint.conf \
         /usr/share/polkit-1/actions/net.reactivated.fprint.device.policy; do
    [ -e "$ROOT$f" ] || die "missing $f (should come from files/)"
    echo "  ok: $f"
done

say "fprintd state directories"
# fprintd (as root) stores the templates under /var/lib/fprint/<user>/<driver>
# and the goodixoplus Gatekeeper credential in /var/lib/goodix-oplus. Without
# them ListEnrolledFingers fails with "Failed to discover prints".
mkdir -p "$ROOT/var/lib/fprint" "$ROOT/var/lib/goodix-oplus"
chmod 700 "$ROOT/var/lib/fprint" "$ROOT/var/lib/goodix-oplus"
chown root:root "$ROOT/var/lib/fprint" "$ROOT/var/lib/goodix-oplus"

say "fprintd CLI clients (enroll/verify are only in Debian's fprintd package)"
# The nura tree ships only fprintd-list/fprintd-delete. enroll/verify are the
# distro's clients (they speak the same D-Bus API). Take them from the deb
# without installing its daemon or unit.
if chroot_run "$ROOT" sh -c 'cd /tmp && apt-get download fprintd >/dev/null 2>&1 &&
   dpkg-deb -x fprintd_*.deb /tmp/fpclient &&
   install -m 755 /tmp/fpclient/usr/bin/fprintd-enroll /usr/local/bin/ &&
   install -m 755 /tmp/fpclient/usr/bin/fprintd-verify /usr/local/bin/ &&
   rm -rf /tmp/fpclient /tmp/fprintd_*.deb'; then
    echo "  installed fprintd-enroll, fprintd-verify"
else
    warn "could not fetch the fprintd CLI clients (enroll/verify) — not fatal"
fi

say "PAM for lock-screen fingerprint (kde-fingerprint, no blocking pam_kwallet5)"
# libpam-fprintd supplies pam_fprintd.so. The PAM services come from files/:
# kscreenlocker 6.3.5 ships them only in /usr/lib/pam.d (PAM then looks for
# modules in /usr/lib/security, which does not exist on Debian arm64), and the
# stock kde-fingerprint has "auth optional pam_kwallet5.so" which prompts for a
# password and blocks pam_authenticate() forever after a fingerprint success.
chroot_run "$ROOT" apt-get install -y libpam-fprintd 2>&1 | tail -3
# libpam-fprintd Depends: fprintd (= ...), so Debian's fprintd + libfprint-2-2
# come in too and overwrite the D-Bus service file with Exec=/usr/libexec/fprintd.
# Our daemon is the Nura one, started by /etc/systemd/system/fprintd.service
# (files/). Put the service file back so D-Bus activation lands on the Nura
# wrapper as well (build/README.md rule 8).
install -D -m 644 \
    "$REPO/files/usr/share/dbus-1/system-services/net.reactivated.Fprint.service" \
    "$ROOT/usr/share/dbus-1/system-services/net.reactivated.Fprint.service"
grep -q 'Exec=/usr/local/bin/fprintd-daemon' \
    "$ROOT/usr/share/dbus-1/system-services/net.reactivated.Fprint.service" \
    || die "the D-Bus service file points at Debian's fprintd, not the Nura daemon"
[ -e "$ROOT/etc/systemd/system/fprintd.service" ] \
    || die "missing /etc/systemd/system/fprintd.service (Nura daemon unit, files/)"
for f in /etc/pam.d/kde /etc/pam.d/kde-fingerprint /etc/pam.d/kde-smartcard; do
    [ -e "$ROOT$f" ] || die "missing $f (should come from files/)"
done
grep -q 'pam_fprintd.so' "$ROOT/etc/pam.d/kde-fingerprint" || die "kde-fingerprint lacks pam_fprintd"
if grep -q '^auth.*pam_kwallet5' "$ROOT/etc/pam.d/kde-fingerprint"; then
    die "auth pam_kwallet5 in kde-fingerprint blocks the fingerprint unlock"
fi

say "goodix-fp-overlay (the ring over the lock screen)"
# A Nura-source binary, built on the device 2026-12-14 (see patches/README.md);
# without it the fingerprint works but the lock screen shows no light.
# The systemd user drop-in belongs in the directory systemd derives for the XDG
# autostart entry: app-goodix\x2dfp\x2doverlay@autostart.service.d (the backslashes
# are literal). Git through the Windows filesystem mangled that name (it became
# U+1D5C bytes), so the file is stored under a plain name and installed here.
install -D -m 644 "$REPO/files/usr/lib/systemd/user/goodix-fp-overlay.restart.conf" \
    "$ROOT/usr/lib/systemd/user/app-goodix\x2dfp\x2doverlay@autostart.service.d/restart.conf" \
    || die "could not install the overlay systemd user drop-in"
for f in /usr/bin/goodix-fp-overlay \
         /etc/xdg/autostart/goodix-fp-overlay.desktop \
         /usr/share/applications/goodix-fp-overlay.desktop \
         '/usr/lib/systemd/user/app-goodix\x2dfp\x2doverlay@autostart.service.d/restart.conf'; do
    [ -e "$ROOT$f" ] || die "missing $f (should come from files/)"
done
echo "  overlay present"

say "Plasma Mobile lock screen: unlock on fingerprint success"
qml="$ROOT/usr/share/plasma/shells/org.kde.plasma.mobileshell/contents/lockscreen/LockScreenState.qml"
if [ -f "$qml" ]; then
    grep -q 'Unlock on any success' "$qml" || die "stock lock screen QML still gates on hadPrompt"
else
    warn "LockScreenState.qml not found (plasma-mobile not installed yet?)"
fi

say "done"
