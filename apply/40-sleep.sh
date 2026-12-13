#!/bin/sh
# Make s2idle actually stick: the SDX55 modem behind PCIe/MHI wakes the SoC every
# couple of seconds unless its wakeup sources are disabled.
. "$(dirname "$0")/lib.sh"

need_root

say "1/3 current wakeup state"
for d in /sys/bus/mhi/devices/mhi0/power/wakeup \
         /sys/bus/mhi/devices/mhi1/power/wakeup \
         /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] && printf '   %-55s %s\n' "$d" "$(cat "$d")"
done

say "2/3 installing the helper and the unit"
mkdir -p /usr/local/sbin
cat > /usr/local/sbin/modem-wakeup-off.sh <<'EOF'
#!/bin/sh
# The SDX55 modem sits behind PCIe/MHI. Its M3<->M0 bouncing fires PCIe
# interrupts that end every s2idle window after ~2s, so the phone never
# actually sleeps. Disable the modem's ability to wake the SoC.
#
# Tradeoff: an incoming call/SMS can no longer wake the device by itself.
for d in /sys/bus/mhi/devices/mhi0/power/wakeup \
         /sys/bus/mhi/devices/mhi1/power/wakeup \
         /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] || continue
    if [ "$(cat "$d" 2>/dev/null)" = "enabled" ]; then
        echo disabled > "$d" 2>/dev/null && logger -t modem-wakeup "$d -> disabled"
    fi
done
exit 0
EOF
chmod 755 /usr/local/sbin/modem-wakeup-off.sh

cat > /etc/systemd/system/modem-wakeup-off.service <<'EOF'
[Unit]
Description=Keep SDX55 PCIe/MHI from aborting s2idle
Before=sleep.target

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/modem-wakeup-off.sh

[Install]
WantedBy=multi-user.target sleep.target
EOF

systemctl daemon-reload
systemctl enable modem-wakeup-off.service
systemctl start  modem-wakeup-off.service

say "3/3 verify"
for d in /sys/bus/mhi/devices/mhi0/power/wakeup \
         /sys/bus/mhi/devices/mhi1/power/wakeup \
         /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] && printf '   %-55s %s\n' "$d" "$(cat "$d")"
done

cat <<'EOF'

To test (on battery only — the charger refuses to suspend while charging):

    cat /sys/class/power_supply/bq27411-0/status      # must be Discharging
    echo 0 > /sys/class/rtc/rtc0/wakealarm
    echo "+90" > /sys/class/rtc/rtc0/wakealarm
    S=$(date +%s); echo mem > /sys/power/state; echo "slept $(( $(date +%s) - S ))s"

A healthy result is ~90 s asleep and suspend_stats.success incremented by one.
EOF
