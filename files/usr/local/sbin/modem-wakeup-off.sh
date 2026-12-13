#!/bin/sh
# The SDX55 modem sits behind PCIe/MHI. Its M3<->M0 bouncing fires PCIe
# interrupts that end every s2idle window after ~2s, so the phone never
# actually sleeps. Disable the modem's ability to wake the SoC.
#
# Tradeoff: an incoming call/SMS can no longer wake the device by itself.
# Calls need IMS/VoLTE anyway, and data resumes when the user wakes the phone.
for d in /sys/bus/mhi/devices/mhi0/power/wakeup \
         /sys/bus/mhi/devices/mhi1/power/wakeup \
         /sys/bus/pci/devices/0002:01:00.0/power/wakeup; do
    [ -e "$d" ] || continue
    if [ "$(cat "$d" 2>/dev/null)" = "enabled" ]; then
        echo disabled > "$d" 2>/dev/null && \
            logger -t modem-wakeup "$d -> disabled"
    fi
done
exit 0
