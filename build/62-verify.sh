#!/bin/sh
# Stage 62: final closure check — must run AFTER every copying stage.
#
# This exists because the check that used to live in stage 30 was useless for the
# one case it mattered: fprintd.service runs a *shell wrapper*, `ldd` on a script
# prints "not a dynamic executable", and `grep 'not found'` therefore passed even
# when the daemon it execs did not exist anywhere in the new root.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

bad=0

say "required paths that no unit names"
for p in /usr/local/bin/fprintd-daemon \
         /usr/local/nura/bin/fprintd \
         /lib/ld-musl-aarch64.so.1 /lib/libc.musl-aarch64.so.1 /lib/libhexagonrpc.so.0.5 \
         /usr/sbin/qsee-supplicant /usr/sbin/qsee-app-loader /usr/bin/hexagonrpcd \
         /usr/share/dbus-1/system-services/net.reactivated.Fprint.service \
         /etc/ssh/ssh_host_ed25519_key \
         /etc/greetd/config.toml \
         /usr/share/wayland-sessions/plasma-mobile.desktop; do
    if [ -e "$ROOT$p" ]; then
        printf '  ok       %s\n' "$p"
    else
        printf '  MISSING  %s\n' "$p"
        bad=$((bad+1))
    fi
done

say "sensor proxy can reach the SDSP (libssc)"
if chroot_run "$ROOT" ldd /usr/libexec/iio-sensor-proxy 2>/dev/null | grep -q libssc; then
    echo "  ok       /usr/libexec/iio-sensor-proxy links libssc"
else
    echo "  BROKEN   iio-sensor-proxy has no libssc — no sensor will ever appear"
    bad=$((bad+1))
fi

say "display-manager points at greetd, not a stray sddm"
dm=$(readlink -f "$ROOT/etc/systemd/system/display-manager.service" 2>/dev/null || true)
case "$dm" in
    *greetd.service) echo "  ok       display-manager -> $(basename "$dm")" ;;
    '') echo "  MISSING  display-manager alias"; bad=$((bad+1)) ;;
    *)  echo "  WRONG    display-manager -> $dm"; bad=$((bad+1)) ;;
esac

# Environment= from the unit and its drop-ins: without it, ldd cannot see the
# LD_LIBRARY_PATH that the unit itself sets (fprintd needs /usr/local/nura/lib).
unit_env() {
    { grep -h '^Environment=' "$1" 2>/dev/null
      cat "$ROOT/etc/systemd/system/$2"/*.conf 2>/dev/null | grep '^Environment=' || true
    } | sed 's/^Environment=//' | tr '\n' ' '
}

check_one() {
    exe=$1; unit=$2; envs=$3
    if [ ! -x "$ROOT$exe" ]; then
        printf '  MISSING EXEC   %-40s (%s)\n' "$exe" "$unit"
        bad=$((bad+1)); return
    fi
    # follow a shell wrapper to what it really runs
    tgt=$(sed -n 's/^[[:space:]]*exec[[:space:]][[:space:]]*\(\/[^[:space:]]*\).*/\1/p' "$ROOT$exe" 2>/dev/null | tail -1)
    if [ -n "$tgt" ]; then
        if [ ! -x "$ROOT$tgt" ]; then
            printf '  MISSING TARGET %-40s (exec of %s in %s)\n' "$tgt" "$exe" "$unit"
            bad=$((bad+1)); return
        fi
        exe=$tgt
    fi
    out=$(chroot_run "$ROOT" env $envs ldd "$exe" 2>&1 || true)
    if printf '%s\n' "$out" | grep -q 'not found'; then
        printf '%s\n' "$out" | grep 'not found' | sed "s|^|  UNRESOLVED     ($exe) |"
        bad=$((bad+1))
    fi
}

say "ExecStart closure"
for u in greetd.service ssh.service hexagonrpcd-sdsp.service iio-sensor-proxy.service \
         81voltd.service sdx55-callaudio.service \
         dsp-firmware.service sdx55-firmware.service ois-gyro.service \
         rtc-keep-clock.service slpi-guard.service ModemManager.service \
         NetworkManager.service bluetooth.service fprintd.service \
         mobile-data-recover.service \
         qsee-supplicant.service qsee-app-loader@.service; do
    uf=""
    for f in "$ROOT/etc/systemd/system/$u" "$ROOT/usr/lib/systemd/system/$u"; do
        [ -f "$f" ] && { uf=$f; break; }
    done
    if [ -z "$uf" ]; then
        printf '  MISSING UNIT   %s\n' "$u"
        bad=$((bad+1))
        continue
    fi
    envs=$(unit_env "$uf" "$u")
    for exe in $(awk -F= '/^ExecStart=/{print $2}' "$uf" | awk '{print $1}' | grep '^/' | sed 's/^-//'); do
        check_one "$exe" "$u" "$envs"
    done
done

echo
echo "=== root/top-level ownership (systemd-tmpfiles refuses unsafe path transitions) ==="
if [ "$(stat -c '%U:%G' "$ROOT" 2>/dev/null)" = "root:root" ] && \
   [ "$(stat -c '%a' "$ROOT" 2>/dev/null)" = "755" ]; then
    echo "  ok       / root:root 755"
else
    printf '  BAD      / is %s %s (want root:root 755)\n' \
        "$(stat -c '%U:%G' "$ROOT")" "$(stat -c '%a' "$ROOT")"
    bad=$((bad+1))
fi
for d in etc usr var; do
    if [ "$(stat -c '%U:%G' "$ROOT/$d" 2>/dev/null)" = "root:root" ]; then
        echo "  ok       /$d root:root"
    else
        printf '  BAD      /%s is %s (want root:root)\n' "$d" "$(stat -c '%U:%G' "$ROOT/$d")"
        bad=$((bad+1))
    fi
done
# the r9 build found etc/pam.d/kde* and etc/fstab world-writable (Windows tar)
_ww=$(find "$ROOT/etc" -type f -perm -002 2>/dev/null | wc -l)
if [ "$_ww" -eq 0 ]; then
    echo "  ok       no world-writable files under /etc"
else
    echo "  BAD      $_ww world-writable files under /etc:"
    find "$ROOT/etc" -type f -perm -002 2>/dev/null | head -5 | sed 's/^/           /'
    bad=$((bad+1))
fi

echo
echo "=== mobile data prerequisites (ModemManager 1.24.2, libqmi 1.38, only CTNET) ==="
mmv=$(chroot "$ROOT" dpkg-query -W -f='${Version}' modemmanager 2>/dev/null || true)
case "$mmv" in
    1.24.2*) echo "  ok       ModemManager $mmv" ;;
    *)     printf '  BAD      ModemManager %s (needs the 1.24.2 mhi_net build; 1.24.0 never enables the modem: DeviceNotReady)\n' "$mmv"
           bad=$((bad+1)) ;;
esac
if chroot "$ROOT" grep -qa mhi_net /usr/lib/aarch64-linux-gnu/ModemManager/libmm-plugin-qcom-soc.so 2>/dev/null; then
    echo "  ok       qcom-soc plugin knows mhi_net"
else
    echo "  BAD      qcom-soc plugin has no mhi_net"; bad=$((bad+1))
fi
qv=$(chroot "$ROOT" dpkg-query -W -f='${Version}' libqmi-glib5 2>/dev/null || true)
case "$qv" in
    1.38*) echo "  ok       libqmi $qv" ;;
    *)     printf '  BAD      libqmi %s (needs 1.38; 1.36 fails the bearer with InvalidOperation)\n' "$qv"
           bad=$((bad+1)) ;;
esac
nm="$ROOT/etc/NetworkManager/system-connections"
extra=$(for f in "$nm"/*.nmconnection; do
    [ -f "$f" ] || continue
    [ "$(sed -n 's/^type=//p' "$f" | head -1)" = "gsm" ] || continue
    [ "$(sed -n 's/^id=//p' "$f" | head -1)" = "CTNET" ] && continue
    basename "$f"
done)
if [ -z "$extra" ]; then echo "  ok       no gsm profile besides CTNET"; else
    printf '  BAD      extra gsm profiles: %s\n' "$extra"; bad=$((bad+1)); fi
cn="$nm/CTNET.nmconnection"
if [ -f "$cn" ] && grep -q '^autoconnect=true' "$cn" && ! grep -q '^autoconnect-retries=' "$cn" \
   && grep -q '^password=' "$cn" && ! grep -q '^password=REDACTED' "$cn"; then
    echo "  ok       CTNET autoconnect=true (the mobile-data toggle can activate it), password present"
else
    echo "  BAD      CTNET must be autoconnect=true / no retries line / password present"; bad=$((bad+1))
fi
# NM keyfile booleans are true/false — "yes"/"no" are rejected by the keyfile
# parser ("connection.autoconnect: 无效设置") and the setting silently falls back
# to its default (autoconnect yes → the r5 "CTNET 已禁用" popup storm on 2026-12-16).
bools=$(grep -nE '^autoconnect[^=]*=(yes|no|on|off|1|0)$' "$nm"/*.nmconnection 2>/dev/null | sed 's|.*/||')
if [ -z "$bools" ]; then echo "  ok       NM keyfile booleans use true/false"; else
    printf '  BAD      invalid NM keyfile booleans: %s\n' "$bools"; bad=$((bad+1)); fi

echo
echo "=== fingerprint: lock-screen ring above the greeter ==="
_greeter="$ROOT/usr/lib/aarch64-linux-gnu/libexec/kscreenlocker_greet"
if [ -f "$_greeter" ] && [ "$(md5sum "$_greeter" | awk '{print $1}')" = "e3ba6587aef336ef1b200a48dc21b8a9" ]; then
    echo "  ok       kscreenlocker greeter is the Top-layer build (ring visible above the lock screen)"
else
    echo "  BAD      stock kscreenlocker greeter (Overlay) hides the fingerprint ring — install debs/libkscreenlocker6_6.3.5-1_arm64.deb"
    bad=$((bad+1))
fi

echo
echo "=== bluetooth: qcom-phone-utils / bootmac ==="
if chroot "$ROOT" dpkg -s qcom-phone-utils >/dev/null 2>&1 \
   && [ -x "$ROOT/usr/bin/bootmac" ] \
   && [ -e "$ROOT/etc/systemd/system/bluetooth.target.wants/bootmac-bluetooth.service" ]; then
    echo "  ok       qcom-phone-utils + bootmac + bootmac-bluetooth.service enabled"
else
    echo "  BAD      qcom-phone-utils/bootmac missing → hci0 stays DOWN RAW 00:00:00:00:5A:AD, no Bluetooth"
    bad=$((bad+1))
fi

echo
echo "=== waydroid: Android in a container ==="
if chroot "$ROOT" dpkg-query -W -f='${Status}' waydroid 2>/dev/null | grep -q 'install ok installed' \
   && [ -f "$ROOT/var/lib/waydroid/waydroid.cfg" ] \
   && [ -f "$ROOT/var/lib/waydroid/images/system.img" ] \
   && [ -f "$ROOT/var/lib/waydroid/images/vendor.img" ] \
   && [ -e "$ROOT/etc/systemd/system/multi-user.target.wants/waydroid-container.service" ]; then
    echo "  ok       waydroid 1.6.3 + images + waydroid-container enabled"
else
    echo "  BAD      waydroid, its images or the container service missing"; bad=$((bad+1))
fi

echo
echo "=== flatpak: Flathub mirror + appstream ==="
if chroot "$ROOT" dpkg-query -W -f='${Status}' flatpak 2>/dev/null | grep -q 'install ok installed' \
   && grep -q 'url=https://mirrors.ustc.edu.cn/flathub' "$ROOT/var/lib/flatpak/repo/config" 2>/dev/null \
   && [ -e "$ROOT/var/lib/flatpak/appstream/flathub/aarch64/active" ]; then
    echo "  ok       flatpak + flathub (USTC) + appstream metadata"
else
    echo "  BAD      flatpak, the USTC flathub mirror or its appstream metadata is missing"; bad=$((bad+1))
fi

echo
echo "=== camera: libcamera 0.8 (Nura patches) + plasma-camera ==="
cam_ok=1
[ -e "$ROOT/usr/local/lib/aarch64-linux-gnu/libcamera.so.0.8.0" ] || {
    echo "  BAD      libcamera 0.8 not installed"; cam_ok=0; }
for y in imx689 imx586 s5k3m5 imx471; do
    [ -f "$ROOT/usr/local/share/libcamera/ipa/softisp/$y.yaml" ] || {
        echo "  BAD      softisp tuning $y.yaml missing"; cam_ok=0; }
done
[ -x "$ROOT/usr/bin/plasma-camera" ] || {
    echo "  BAD      plasma-camera missing"; cam_ok=0; }
[ -f "$ROOT/usr/share/applications/org.kde.plasma.camera.desktop" ] || {
    echo "  BAD      plasma-camera .desktop missing"; cam_ok=0; }
if [ "$cam_ok" = 1 ]; then
    echo "  ok       libcamera 0.8 + tuning YAMLs + plasma-camera"
else
    bad=$((bad+1))
fi

echo
echo "=== communication apps: phone / SMS / phonebook ==="
comm_ok=1
for p in plasma-mobile-phone plasma-dialer spacebar plasma-phonebook calindori mmsd-tng callaudiod; do
    chroot "$ROOT" dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q 'install ok installed' || {
        echo "  BAD      $p missing"; comm_ok=0; }
done
[ -x "$ROOT/usr/lib/aarch64-linux-gnu/libexec/kde-telephony-daemon" ] && \
    [ -x "$ROOT/usr/lib/aarch64-linux-gnu/libexec/modem-daemon" ] || {
    echo "  BAD      telephony/modem daemon binaries missing"; comm_ok=0; }
# spacebar-daemon 6.3.4 deletes every other bearer on each bearerAdded -> it kills
# the CTNET (or IMS) bearer; the patched build (upstream's loop removed) must win.
_sb_md5=$(md5sum "$ROOT/usr/lib/aarch64-linux-gnu/libexec/spacebar-daemon" 2>/dev/null | awk '{print $1}')
[ "$_sb_md5" = "19648c6322dc79e19062147bc8b3b551" ] || {
    echo "  BAD      spacebar-daemon is not the patched build (md5 ${_sb_md5:-missing}) — it will delete the CTNET/IMS bearer"; comm_ok=0; }
# plasma-dialer 6.3.5's in-call Speaker/Mute buttons never update toggledOn
# (upstream 979e4eda), so the Speaker button does nothing.
_pd_md5=$(md5sum "$ROOT/usr/bin/plasma-dialer" 2>/dev/null | awk '{print $1}')
[ "$_pd_md5" = "6bfb661d700702f0598bb970a9b07be7" ] || {
    echo "  BAD      plasma-dialer is not the patched build (md5 ${_pd_md5:-missing}) — the in-call Speaker button does nothing"; comm_ok=0; }
# the daemon's DialerUtils::setSpeakerMode used to emit only when the value
# changed; the QML toggle starts at false, so a stale true swallowed the click.
_daemon_md5=$(md5sum "$ROOT/usr/lib/aarch64-linux-gnu/libexec/kde-telephony-daemon" 2>/dev/null | awk '{print $1}')
[ "$_daemon_md5" = "87210c155362b929e164ad33114b9584" ] || {
    echo "  BAD      kde-telephony-daemon is not the patched build (md5 ${_daemon_md5:-missing}) — speaker clicks can be swallowed by a stale state"; comm_ok=0; }
# the CallAudio D-Bus name must activate the port's stand-in; the stock
# callaudiod finds no voice profile/ports on this card and does nothing.
if grep -q '^Exec=/usr/local/bin/sdx55-callaudiod' \
       "$ROOT/usr/share/dbus-1/services/org.mobian_project.CallAudio.service" 2>/dev/null; then
    echo "  ok       CallAudio D-Bus activation -> sdx55-callaudiod (earpiece/speaker switch)"
else
    echo "  BAD      CallAudio D-Bus activation does not point at sdx55-callaudiod (stock callaudiod does nothing on this card)"; comm_ok=0
fi
if grep -q 'poll_volume' "$ROOT/usr/local/bin/sdx55-callaudiod" 2>/dev/null; then
    echo "  ok       sdx55-callaudiod follows the PipeWire sink volume (volume keys)"
else
    echo "  BAD      sdx55-callaudiod has no volume-key mirroring"; comm_ok=0
fi
if [ "$comm_ok" = 1 ]; then
    echo "  ok       plasma-mobile-phone: dialer + spacebar + phonebook + calindori + mmsd-tng + callaudiod"
    echo "  ok       spacebar-daemon is the patched build (no deleteBearer of other bearers)"
else
    bad=$((bad+1))
fi

echo
echo "=== input method: maliit only (no fcitx5) ==="
if chroot "$ROOT" dpkg-query -W -f='${Status}' maliit-keyboard 2>/dev/null | grep -q 'install ok installed' \
   && ls "$ROOT"/usr/lib/aarch64-linux-gnu/maliit/keyboard2/languages/ 2>/dev/null | grep -q '^zh' \
   && ! chroot "$ROOT" dpkg-query -W -f='${Status}' fcitx5 2>/dev/null | grep -q 'installed'; then
    echo "  ok       maliit-keyboard (zh layouts) installed, no fcitx5"
else
    echo "  BAD      input method: need maliit-keyboard with zh layouts and no fcitx5"; bad=$((bad+1))
fi

echo
echo "=== geoclue (system location service) ==="
if chroot "$ROOT" dpkg-query -W -f='${Status}' geoclue-2.0 2>/dev/null | grep -q 'install ok installed'; then
    echo "  ok       geoclue-2.0 installed"
else
    echo "  BAD      geoclue-2.0 missing (no system location service)"; bad=$((bad+1))
fi

echo "  problems: $bad"
[ "$bad" -eq 0 ] || die "closure is not satisfied — do not ship or boot this rootfs"
say "closure clean"
