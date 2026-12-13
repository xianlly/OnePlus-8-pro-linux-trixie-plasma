#!/bin/sh
# Mobile data (SDX55 over PCIe/MHI): units, udev bindings and the NetworkManager
# handling for qmapmux0.0.
. "$(dirname "$0")/lib.sh"

need_root

say "1/4 checking the modem stack"
for u in sdx55-firmware.service sdx55-sim.service sdx55-rfsd.service \
         pd-mapper.service ModemManager.service; do
    if systemctl list-unit-files "$u" >/dev/null 2>&1 && systemctl cat "$u" >/dev/null 2>&1; then
        printf '   %-28s %s\n' "$u" "$(systemctl is-enabled "$u" 2>/dev/null)"
    else
        warn "$u not found (install the Nura/Mobian support package)"
    fi
done
ls -l /dev/mhi_hwip0 2>/dev/null || warn "/dev/mhi_hwip0 missing — is the module loaded?"
modprobe mhi_net 2>/dev/null || true

say "2/4 enabling the modem units"
for u in sdx55-firmware.service sdx55-sim.service sdx55-rfsd.service pd-mapper.service; do
    systemctl enable "$u" 2>/dev/null && echo "   enabled $u" || true
done

say "3/4 NetworkManager must manage qmapmux, not mhi_hwip"
mkdir -p /etc/NetworkManager/conf.d
cat > /etc/NetworkManager/conf.d/99-qmapmux.conf <<'EOF'
# The SDX55 carries data on qmapmux0.0 (IP_HW0 channel). mhi_hwip0 is the raw
# parent device and must not be managed directly.
[keyfile]
unmanaged-devices=interface-name:mhi_hwip0;interface-name:mhi_swip*

[device-qmapmux0.0]
managed=true
EOF
systemctl reload NetworkManager 2>/dev/null || systemctl restart NetworkManager

say "4/4 status"
sleep 5
mmcli -L 2>/dev/null | head -3 || warn "mmcli found no modem"
mmcli -m 0 2>/dev/null | grep -E 'state:|access tech:' || true
ip -4 -o addr show qmapmux0.0 2>/dev/null || warn "qmapmux0.0 has no address yet"

cat <<'EOF'

If the modem is not detected, restart the chain in this order:

    systemctl restart pd-mapper sdx55-firmware sdx55-sim ModemManager

Mobile data needs ModemManager built with the port's mhi_net backport — the
stock Debian package rejects mhi_net with "Unsupported QMI kernel driver".
EOF
