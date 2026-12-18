#!/bin/sh
# Stage 30: hardware layer.
#
# Order matters, and it is the order the working device has:
#   packages → local .debs → the unowned musl binaries → files/ overlay last,
# so the validated repository configuration always wins over package copies.
#
# Not installed, on purpose:
#   * Debian `fprintd` / `libfprint-2-2`. Their
#     net.reactivated.Fprint.service says Exec=/usr/libexec/fprintd and would
#     replace the Nura one (Exec=/usr/local/bin/fprintd-daemon), starting a
#     daemon built without the goodixoplus driver — devices enumerate as 0.
#     `oneplus-instantnoodlep-support` *Recommends* fprintd, so it must be
#     installed with --no-install-recommends.
#   * Debian `hexagonrpcd` 0.4.0: the support package Requires >= 0.5.0. The
#     local musl 0.5.0 build supplies the binary; the 736-byte version stub
#     supplies the dpkg version that satisfies the dependency.
set -eu
. "$(dirname "$0")/lib.sh"

need_root
[ -d "$ROOT/etc" ] || die "no rootfs at $ROOT"

say "repair a half-configured state left by an interrupted earlier run"
chroot_run "$ROOT" dpkg --force-confnew --configure -a 2>&1 | tail -3 || true
chroot_run "$ROOT" dpkg --audit 2>&1 | tail -3 | sed 's/^/  /' || true

say "runtime packages (recommends ON — do not add --no-install-recommends here)"
chroot_run "$ROOT" apt-get install -y \
    modemmanager network-manager bluetooth bluez \
    pipewire pipewire-pulse wireplumber \
    iio-sensor-proxy alsa-ucm-conf alsa-utils \
    qcom-phone-utils geoclue-2.0 \
    systemd-timesyncd 2>&1 | tail -5

# qcom-phone-utils ships q6voiced (the QDSP6 voice-call audio daemon used by the
# call audio path) and also qcom-modem-setup.service. The port brings the SDX55
# up with its own sdx55-sim/sdx55-rfsd scripts; mask Mobian's helper so nothing
# owns the modem bring-up twice (proven on the device 2026-12-14).
if [ -e "$ROOT/usr/lib/systemd/system/qcom-modem-setup.service" ]; then
    mkdir -p "$ROOT/etc/systemd/system"
    ln -sf /dev/null "$ROOT/etc/systemd/system/qcom-modem-setup.service"
    echo "  masked qcom-modem-setup.service"
fi
# q6voiced would open the same CS-Voice PCM (hw:0,14) that sdx55-callaudio holds
# open for the call audio path, and hits "Failed to open tx: Device or resource
# busy". On this device the audio path is sdx55-callaudio, so mask q6voiced.
if [ -e "$ROOT/usr/lib/systemd/system/q6voiced.service" ]; then
    ln -sf /dev/null "$ROOT/etc/systemd/system/q6voiced.service"
    echo "  masked q6voiced.service (sdx55-callaudio owns the CS-Voice PCM)"
fi

say "fastrpc user/group"
chroot_run "$ROOT" getent group fastrpc >/dev/null || chroot_run "$ROOT" groupadd -r fastrpc
chroot_run "$ROOT" getent passwd fastrpc >/dev/null || \
    chroot_run "$ROOT" useradd -r -g fastrpc -d /var/lib/fastrpc -s /usr/sbin/nologin fastrpc

say "local packages"
mkdir -p "$ROOT/tmp/debs"
install_deb() { # $1 = path on host, $2.. = extra apt args
    _d=$1; shift
    [ -f "$_d" ] || die "missing local package: $_d"
    cp -f "$_d" "$ROOT/tmp/debs/"
    printf '  installing %s\n' "$(basename "$_d")"
    # --force-confnew: these packages ship as conffiles some of the exact files
    # files/ also carries (ak7375.conf, the qsee drop-ins …). Without it dpkg asks
    # "File on system created locally / File also in package" and dies on EOF in a
    # non-interactive chroot. The package version lands first; files/ is overlaid
    # afterwards and wins, which is the order the working device has.
    # Do NOT pipe through `tail` without checking the exit status: with
    # `chroot_run … | tail -2` the pipeline returns tail's 0, so a deb that apt
    # refuses to install (the forky modemmanager deb needs libc6 >= 2.42 and
    # trixie has 2.41: "none of the choices are installable") went unnoticed and
    # every clean build shipped Debian's ModemManager 1.24.0 without mhi_net —
    # the modem then never enables (DeviceNotReady). Found on the r4 boot.
    _log="$ROOT/tmp/install-deb.log"
    if ! chroot_run "$ROOT" apt-get install -y \
        -o Dpkg::Options::=--force-confnew -o Dpkg::Options::=--force-confdef \
        "$@" "/tmp/debs/$(basename "$_d")" > "$_log" 2>&1; then
        tail -8 "$_log"
        die "failed to install $(basename "$_d") — refusing to continue with a missing package"
    fi
    tail -2 "$_log"
}

# 1. the version stub, so the support package's "hexagonrpcd (>= 0.5.0)" resolves
install_deb "$DEBS/hexagonrpcd_0.5.0_arm64.deb" --allow-downgrades
# 1b. libqmi 1.38: with trixie's 1.36 the patched ModemManager 1.24.2 fails the
#     bearer setup right after boot with QMI "InvalidOperation" (data never comes
#     up). The verified 12-14 tree had 1.38.0-1 installed locally; the debs are
#     repackaged from it (docs/MOBILE-DATA-2026-12-14.md).
#     Install the three debs in ONE apt transaction: upgrading libqmi-glib5 alone
#     makes apt remove the reverse dependencies that still want the 1.36 set —
#     libqmi-proxy, libqmi-utils, modemmanager and qcom-phone-utils. The last one
#     ships bootmac + the udev rules that give hci0 its MAC; without it the
#     controller stays DOWN RAW with 00:00:00:00:5A:AD and bluetoothctl reports
#     "No default controller available" (seen in the r6 apt history 2026-12-16).
_libqmi=""
for d in "$DEBS"/libqmi-glib5_1.38*.deb "$DEBS"/libqmi-proxy_1.38*.deb "$DEBS"/libqmi-utils_1.38*.deb; do
    [ -f "$d" ] || die "missing local package: $d (libqmi 1.38 is required for mobile data)"
    cp -f "$d" "$ROOT/tmp/debs/"
    _libqmi="$_libqmi /tmp/debs/$(basename "$d")"
done
_libqmi_log="$ROOT/tmp/libqmi.log"
if ! chroot_run "$ROOT" apt-get install -y \
    -o Dpkg::Options::=--force-confnew -o Dpkg::Options::=--force-confdef \
    --allow-downgrades $_libqmi > "$_libqmi_log" 2>&1; then
    tail -8 "$_libqmi_log"
    die "libqmi 1.38 install failed"
fi
tail -2 "$_libqmi_log"
# 2. the two telephony packages
for d in "$DEBS"/81voltd_*.deb "$DEBS"/modemmanager_*mhi-net*.deb; do
    [ -f "$d" ] || continue
    install_deb "$d" --allow-downgrades
done
# 3. the device support package: ALSA UCM, wireplumber profiles, sensor registry
#    drop-in + tmpfiles, stable Wi-Fi MAC, initramfs hooks, device helpers
install_deb "$DEBS/oneplus-instantnoodlep-support_2026.11.22-7_arm64.deb" \
    --no-install-recommends --allow-downgrades
# 4. Mobian's alsa-ucm-conf is NOT installed: it Depends libasound2t64 >= 1.2.15
#    while trixie ships 1.2.14 (the backports 1.2.16.1 would satisfy it, but the
#    verified 2026-12-14 tree ran Debian's 1.2.14 UCM and had identical
#    /usr/share/alsa/ucm2 and the same /usr/share/qcom device profile, which comes
#    from oneplus-instantnoodlep-support). The previous silent install failure
#    was one of the reasons the clean build was not the verified tree — keep the
#    exact verified state instead of pulling backports audio libs.
echo "  alsa-ucm-conf: keeping Debian's 1.2.14 (mobian 1.2.16.1 needs libasound 1.2.15)"
# qcom-phone-utils must be installed: it ships bootmac + udev rules (Bluetooth MAC)
# and the modem helpers. It was silently removed by the libqmi upgrade in the r6
# build (see 1b above), which broke Bluetooth on the device.
if ! chroot_run "$ROOT" dpkg -s qcom-phone-utils >/dev/null 2>&1; then
    _qlog="$ROOT/tmp/qcom-phone-utils.log"
    if ! chroot_run "$ROOT" apt-get install -y qcom-phone-utils > "$_qlog" 2>&1; then
        tail -8 "$_qlog"
        die "qcom-phone-utils is missing and could not be installed (Bluetooth bootmac would be absent)"
    fi
    tail -2 "$_qlog"
fi
rm -rf "$ROOT/tmp/debs"

say "locally built binaries no package owns (see build/assets.manifest)"
for f in /usr/sbin/qsee-supplicant /usr/sbin/qsee-app-loader /usr/bin/hexagonrpcd \
         /usr/local/bin/fprintd-daemon; do
    [ -e "$f" ] || die "missing on this host: $f"
    mkdir -p "$ROOT$(dirname "$f")"
    cp -a "$f" "$ROOT$f"
done
for f in /lib/ld-musl-aarch64.so.1 /lib/libc.musl-aarch64.so.1 /lib/libhexagonrpc.so.0.5; do
    [ -e "$f" ] && cp -a "$f" "$ROOT/lib/"
done
# The support package's drop-in writable-registry.conf overrides ExecStart to
# /usr/libexec/hexagonrpc/hexagonrpcd — the path Debian's hexagonrpcd package
# uses. This image ships the 0.5.0 version stub (owns no files) plus the musl
# binary at /usr/bin/hexagonrpcd, so without this link the unit dies with
# 203/EXEC and restarts forever (measured: 112 restarts, no sensors at all).
mkdir -p "$ROOT/usr/libexec/hexagonrpc"
ln -sf /usr/bin/hexagonrpcd "$ROOT/usr/libexec/hexagonrpc/hexagonrpcd"
echo "  linked /usr/libexec/hexagonrpc/hexagonrpcd -> /usr/bin/hexagonrpcd"

# iio-sensor-proxy: the SDSP sensors are only reachable through libssc, and
# trixie's 3.7 is built WITHOUT it (ldd shows libgudev only; libssc2 does not
# even exist in trixie). Measured on the device 2026-12-13: with 3.7 the proxy
# restart-loops and net.hadess.SensorProxy never appears; with the host's 3.9
# plus libssc.so.2 it discovers proximity, ambient_light, accel and rotv.
# The host (Phosh) runs 3.9 and links cleanly against trixie's glibc 2.41, so
# copy the pair whenever the package in the root cannot do SSC.
if ! chroot_run "$ROOT" ldd /usr/libexec/iio-sensor-proxy 2>/dev/null | grep -q libssc; then
    say "iio-sensor-proxy without libssc -> carrying the host's 3.9 + libssc"
    for f in /usr/libexec/iio-sensor-proxy /usr/lib/aarch64-linux-gnu/libssc.so.2; do
        [ -e "$f" ] || die "host has no $f but the root needs it for sensors"
        mkdir -p "$ROOT$(dirname "$f")"
        cp -a "$f" "$ROOT$f"
        echo "  $f"
    done
    chroot_run "$ROOT" ldd /usr/libexec/iio-sensor-proxy 2>/dev/null | grep -q libssc \
        || die "copied iio-sensor-proxy still does not link libssc"
    echo "  sensor proxy now links libssc"
fi

# ModemManager: the modem's data port is mhi_hwip0 driven by mhi_net, and only
# the patched ModemManager knows that driver name. trixie has 1.24.0 (no
# mhi_net) and the patched forky deb (1.24.2-2) cannot be installed there: it
# Depends libc6 (>= 2.42) while trixie ships glibc 2.41.
#
# 2026-12-14: proven on the hardware that the patched *plugin alone is not
# enough*. With the host's plugin copied in, the port is accepted
# (ports: mhi_hwip0 (net), qrtr3 (qmi)) but every WDS call still failed:
#   QMI protocol error (70): 'InvalidOperation'   (before the 0003 patch)
#   call-already-present                           (before 0004)
# What works: the Mobian port's ModemManager at pin 7f0bf17 (1.25.95) with
# patches 0001-0007 (or Debian's 1.24.2 with 0003-0007), built on the phone
# against trixie's glibc, plus libqmi 1.38. See docs/MOBILE-DATA-2026-12-14.md.
# Put the built debs in $DEBS as modemmanager_*_mhi-net*.deb; the loop above
# installs them. The plugin copy below stays only as a visible last resort.
MMPLUG=/usr/lib/aarch64-linux-gnu/ModemManager/libmm-plugin-qcom-soc.so
if [ -f "$ROOT$MMPLUG" ] && ! chroot_run "$ROOT" grep -qa mhi_net "$MMPLUG" 2>/dev/null; then
    if [ -f "$MMPLUG" ]; then
        say "ModemManager without mhi_net -> carrying the host's qcom-soc plugin (NOT enough for mobile data — install the patched daemon deb)"
        [ -f "$MMPLUG.orig" ] || cp -a "$ROOT$MMPLUG" "$ROOT$MMPLUG.dist" 2>/dev/null || true
        cp -a "$MMPLUG" "$ROOT$MMPLUG"
        chroot_run "$ROOT" grep -qa mhi_net "$MMPLUG" \
            || die "host's qcom-soc plugin does not know mhi_net either"
        echo "  qcom-soc plugin now knows mhi_net"
    else
        warn "root's ModemManager has no mhi_net and the host has no patched plugin"
    fi
fi
[ -d /usr/local/nura ] || die "host has no /usr/local/nura — stage 35 cannot build the fingerprint runtime"

say "overlay files/ LAST so the validated configuration wins"
# --no-same-owner: if the repo copy came from Windows via tar -p it carries uid
# 1000 and 0777 dirs; tar -xp would then chown/chmod $ROOT, /etc, /usr to that
# user and systemd-tmpfiles refuses to create directories ("unsafe path
# transition / (owned by mobian) → /var"), so /var/lib/hexagonrpcd/sensors-registry
# never appears and iio-sensor-proxy loops with "No sensors" (found 2026-12-15).
tar -C "$REPO/files" -cpf - --exclude=./etc/apt --exclude=./etc/locale.conf . \
    2>/dev/null | tar -C "$ROOT" -xp --no-same-owner -f - 2>/dev/null
# and make sure the top-level dirs are root-owned 0755 whatever the overlay did
chown root:root "$ROOT" 2>/dev/null || true
chmod 755 "$ROOT" 2>/dev/null || true
for d in etc usr var home; do
    if [ -d "$ROOT/$d" ]; then
        chown root:root "$ROOT/$d"
        chmod 755 "$ROOT/$d"
    fi
done

say "normalize modes"
# The repository is authored on Windows, where there is no executable bit and
# tar through a drvfs mount delivers 0777 for everything. Without this, systemd
# reports "Configuration file … is marked executable / world-writable" for every
# unit and any user could edit a root service. /etc/ssh, /etc/shadow and
# NetworkManager credentials are deliberately NOT touched here.
for rel in etc/systemd/system etc/udev/rules.d etc/modprobe.d etc/default etc/kernel \
           etc/wireplumber etc/xdg etc/systemd/resolved.conf.d etc/NetworkManager/conf.d \
           etc/pam.d \
           usr/lib/systemd/system usr/lib/udev/rules.d usr/share/dbus-1; do
    [ -d "$ROOT/$rel" ] || continue
    find "$ROOT/$rel" -type d -exec chmod 755 {} +
    find "$ROOT/$rel" -type f -exec chmod 644 {} +
done
# etc/fstab comes from the overlay too (r9 had it 0777); it must stay 0644
[ -f "$ROOT/etc/fstab" ] && chmod 644 "$ROOT/etc/fstab"
for rel in usr/local/bin usr/local/sbin usr/libexec/tqftpserv; do
    [ -d "$ROOT/$rel" ] || continue
    find "$ROOT/$rel" -type d -exec chmod 755 {} +
    find "$ROOT/$rel" -type f -exec chmod 755 {} +
done
# usr/local itself (and lib/share/...) came from Windows tar as 0777; a
# world-writable directory in PATH makes adduser refuse with "Insecure
# directory in $ENV{PATH}", which broke flatpak's postinst (adduser _flatpak)
# and left flatpak / plasma-discover-backend-flatpak half-configured in r8.
if [ -d "$ROOT/usr/local" ]; then
    find "$ROOT/usr/local" -type d -exec chmod 755 {} +
fi
# The same Windows tar also made pre-existing directories 0777: usr/bin,
# usr/lib, usr/share, etc/pam.d, etc/systemd, ... (22 dirs in r8). /usr/bin is a
# PATH entry, so adduser refused; a world-writable /etc is unsafe anyway.
for t in usr etc; do
    find "$ROOT/$t" -type d -perm -0002 -exec chmod 755 {} + 2>/dev/null || true
done
find "$ROOT/var" -type d -perm -0002 ! -path "$ROOT/var/tmp" ! -path "$ROOT/var/tmp/*" \
     -exec chmod 755 {} + 2>/dev/null || true
if [ -d "$ROOT/etc/kernel/postinst.d" ]; then
    find "$ROOT/etc/kernel/postinst.d" "$ROOT/etc/kernel/postrm.d" -type f -exec chmod 755 {} + 2>/dev/null || true
fi
# Wi-Fi credentials must never be world readable
chmod 600 "$ROOT"/etc/NetworkManager/system-connections/* 2>/dev/null || true
# conffile backups left by the --force-confnew installs are not part of an image
find "$ROOT/etc" "$ROOT/usr" \( -name '*.dpkg-old' -o -name '*.dpkg-dist' -o -name '*.dpkg-new' \) -delete 2>/dev/null || true
ww=$(find "$ROOT/etc" -type f -perm -002 2>/dev/null | wc -l)
echo "  world-writable files left under /etc: $ww"
[ "$ww" -eq 0 ] || warn "$ww world-writable files under /etc — check the overlay"

say "assertions: the pieces that were silently missing before"
must() {
    if [ -e "$ROOT$1" ]; then printf '  ok   %s\n' "$1"
    else printf '  MISS %s  (%s)\n' "$1" "$2"; bad=$((bad+1)); fi
}
bad=0
must /usr/share/alsa/ucm2/OnePlus8Pro/HiFi.conf                                   "audio: device UCM"
must "/usr/share/alsa/ucm2/conf.d/sm8250/OnePlus 8 Pro.conf"                      "audio: UCM mapping"
must /etc/wireplumber/wireplumber.conf.d/61-oneplus-instantnoodlep-speaker-s16.conf "audio: speaker profile"
must /etc/wireplumber/wireplumber.conf.d/60-oneplus-instantnoodlep-cameras.conf    "audio: camera profile"
must /usr/lib/systemd/system/hexagonrpcd-sdsp.service.d/writable-registry.conf    "sensors: writable registry"
must /usr/lib/tmpfiles.d/hexagonrpcd-oneplus-instantnoodlep.conf                  "sensors: registry tmpfiles"
must /usr/lib/NetworkManager/conf.d/90-oneplus-instantnoodlep-wifi-mac.conf       "network: stable Wi-Fi MAC"
must /etc/systemd/resolved.conf.d/10-dnssec-off.conf                              "network: DNSSEC off"
must /usr/local/bin/pil-squasher                                                  "firmware squasher"
[ "$bad" -eq 0 ] || die "the support package did not install properly — do not continue"

# dpkg-query -W succeeds even for "unknown ok not-installed", so test the status,
# not the exit code.
fstat=$(chroot_run "$ROOT" dpkg-query -W -f='${Status}' fprintd 2>/dev/null || true)
if [ "$fstat" = "install ok installed" ]; then
    die "Debian fprintd got installed — it would hijack the D-Bus name from the Nura daemon"
fi
echo "  ok   Debian fprintd absent (D-Bus name stays with /usr/local/bin/fprintd-daemon)"

say "services"
for unit in hexagonrpcd-sdsp.service iio-sensor-proxy.service qsee-supplicant.service \
            qsee-app-loader@gfp9608.service 81voltd.service bluetooth.service \
            NetworkManager.service ModemManager.service modem-wakeup-off.service; do
    chroot_run "$ROOT" systemctl enable "$unit" 2>&1 | grep -q 'Created symlink' && echo "  enabled $unit" || true
done
chroot_run "$ROOT" systemctl disable fprintd.service 2>/dev/null || true

# oneplus-ota-fetch (enabled by the support package's postinst) is Type=oneshot
# with TimeoutStartUSec=infinity and WantedBy=multi-user.target: it downloads
# ~40 MB from the OnePlus OTA server before multi-user.target can be reached, so
# everything wanted by multi-user.target *and* graphical.target stays queued.
# Measured on the device 2026-12-13: both targets were still "inactive" minutes
# after boot, and a unit ordered after graphical.target never ran at all.
# Its outputs are already in this image (sensor tree = 716 files, gfp9608.mbn,
# dsp/sdsp); only the acdb voice calibration is missing, so the fetch stays
# available by hand: `systemctl start oneplus-ota-fetch`.
chroot_run "$ROOT" systemctl disable oneplus-ota-fetch.service 2>/dev/null || true

say "done"
