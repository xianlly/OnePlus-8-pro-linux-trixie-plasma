#!/bin/sh
# Make the Goodix under-display fingerprint reader work:
#   - bring up the two Qualcomm TEE layers the TA needs
#   - make fprintd pull them, and keep a single fprintd instance
#   - replace the broken CLI wrappers with working ones
. "$(dirname "$0")/lib.sh"

need_root

say "1/5 checking the device node and the TEE pieces"
if [ ! -e /dev/goodix_fp ]; then
    warn "/dev/goodix_fp is missing — the goodix-oplus driver is not loaded."
    warn "Nothing to do until the driver exists (see the Nura device support)."
    exit 1
fi
ls -l /dev/goodix_fp
for u in qsee-supplicant.service qsee-app-loader@.service; do
    if [ -e "/etc/systemd/system/$u" ] || [ -e "/usr/lib/systemd/system/$u" ]; then
        echo "   found $u"
    else
        die "$u missing — install the Nura/Mobian support package first"
    fi
done

say "2/5 enabling the TEE layers"
systemctl enable qsee-supplicant.service
systemctl enable qsee-app-loader@gfp9608.service
systemctl start  qsee-supplicant.service
sleep 2
systemctl start  qsee-app-loader@gfp9608.service
sleep 2
systemctl is-active qsee-supplicant.service
systemctl is-active qsee-app-loader@gfp9608.service
journalctl -u qsee-app-loader@gfp9608 --no-pager -n 5 | tail -5

say "3/5 making fprintd depend on them"
mkdir -p /etc/systemd/system/fprintd.service.d
cat > /etc/systemd/system/fprintd.service.d/10-pull-qsee.conf <<'EOF'
[Unit]
# The Goodix TA lives in the Qualcomm TEE: without the supplicant and the
# gfp9608 loader the driver cannot open the sensor at all.
Wants=qsee-supplicant.service qsee-app-loader@gfp9608.service
After=qsee-supplicant.service qsee-app-loader@gfp9608.service
EOF
systemctl daemon-reload

say "4/5 collapsing to a single fprintd instance"
# fprintd is Type=dbus AND dbus-activatable: enabling it as well produces two
# daemons fighting for the bus name and a restart loop.
if [ -e /etc/systemd/system/multi-user.target.wants/fprintd.service ]; then
    rm -f /etc/systemd/system/multi-user.target.wants/fprintd.service
    echo "   removed the enable symlink (leave it to D-Bus activation)"
fi
systemctl stop fprintd.service 2>/dev/null || true
pkill -f '/usr/local/nura/bin/fprintd' 2>/dev/null && echo "   killed a stray fprintd"
sleep 1
systemctl reset-failed fprintd.service 2>/dev/null || true

say "5/5 installing working CLI wrappers"
cat > /usr/local/bin/fprintd-list <<'EOF'
#!/bin/sh
U="${1:-$(id -un)}"
busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
    net.reactivated.Fprint.Manager GetDevices >/dev/null 2>&1 || {
    echo "fprintd is not running" >&2; exit 1; }
echo "user $U:"
busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
    net.reactivated.Fprint.Device ListEnrolledFingers s "$U" 2>&1 |
    sed -e 's/^as [0-9]* //' -e 's/"//g' | tr ' ' '\n' | sed '/^$/d'
EOF
chmod 755 /usr/local/bin/fprintd-list

say "verifying (this is exactly what Settings does)"
busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Manager \
    net.reactivated.Fprint.Manager GetDevices || warn "no fingerprint device"
if busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
        net.reactivated.Fprint.Device Claim s "${FPRINT_USER:-mobian}" 2>/dev/null; then
    echo "   CLAIM OK — the sensor can be opened"
    busctl --system call net.reactivated.Fprint /net/reactivated/Fprint/Device/0 \
        net.reactivated.Fprint.Device Release >/dev/null 2>&1 || true
else
    warn "claim failed — see docs/FINGERPRINT.md (usually the TA is not loaded yet)"
fi

say "done — enroll a finger from Settings → Fingerprint"
