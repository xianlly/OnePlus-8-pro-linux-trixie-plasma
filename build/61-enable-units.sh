#!/bin/sh
# Stage 61: enable the units. Must run inside chroot_run (mounts /proc, /sys,
# /dev) — plain `chroot systemctl enable` silently refuses.
set -eu
. "$(dirname "$0")/lib.sh"

need_root

say "finish package configuration left by the chroot installs"
# flatpak's postinst runs adduser, which failed in the chroot when /usr/local
# was world-writable (fixed in stage 30); greetd / plasma-discover-backend-flatpak
# were reported half-configured/unpacked in r8. Configure them here, after all
# package installs have finished.
chroot_run "$ROOT" dpkg --configure -a 2>&1 | tail -3 || true

say "enable"
for unit in greetd.service bluetooth.service 81voltd.service \
            hexagonrpcd-sdsp.service iio-sensor-proxy.service \
            qsee-supplicant.service NetworkManager.service ModemManager.service \
            ssh.service systemd-timesyncd.service \
            mobile-shell-restart.timer fprintd.service modem-lte-only.service \
            mobile-data-recover.service; do
    chroot_run "$ROOT" systemctl enable "$unit" 2>&1 | grep -E 'Created symlink|Failed|No such' | sed 's/^/  /' || true
done
# oneplus-ota-fetch blocks multi-user.target (see stage 30); make sure a package
# postinst did not enable it again.
chroot_run "$ROOT" systemctl disable oneplus-ota-fetch.service 2>&1 | grep -E 'Removed|Failed' | sed 's/^/  /' || true

say "verify: unit files present and wanted"
for unit in greetd bluetooth 81voltd hexagonrpcd-sdsp iio-sensor-proxy qsee-supplicant NetworkManager ModemManager ssh fprintd modem-lte-only mobile-data-recover; do
    link=$(ls "$ROOT"/etc/systemd/system/*.wants/${unit}.service 2>/dev/null | head -1)
    file=$(ls "$ROOT"/usr/lib/systemd/system/${unit}.service "$ROOT"/lib/systemd/system/${unit}.service "$ROOT"/etc/systemd/system/${unit}.service 2>/dev/null | head -1)
    printf '  %-22s unit=%-3s wanted=%s\n' "$unit" \
        "$([ -n "$file" ] && echo yes || echo NO)" \
        "$([ -n "$link" ] && echo yes || echo NO)"
done
printf '  %-22s %s\n' mobile-shell-restart.timer \
    "$([ -e "$ROOT/etc/systemd/system/timers.target.wants/mobile-shell-restart.timer" ] && echo "wanted=yes" || echo "wanted=NO")"
printf '  %-22s %s\n' oneplus-ota-fetch \
    "$([ -e "$ROOT/etc/systemd/system/multi-user.target.wants/oneplus-ota-fetch.service" ] && echo "STILL ENABLED" || echo "disabled=yes")"

say "default target"
chroot_run "$ROOT" systemctl get-default 2>&1 | sed 's/^/  /'

say "done"
