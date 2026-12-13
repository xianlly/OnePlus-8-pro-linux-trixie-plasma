#!/bin/sh
# SMS + VoLTE calls: install the IMSD responder (81voltd) the modem needs.
#
# Without it the modem's IMS Data requests (QMI service 770) go unanswered, the
# modem never registers IMS, and SMS fails with cs-domain-not-available because
# a VoLTE-only network has no CS domain. See docs/IMS.md.
. "$(dirname "$0")/lib.sh"

need_root

say "1/5 current state"
if systemctl cat 81voltd.service >/dev/null 2>&1; then
    echo "   81voltd installed: $(dpkg-query -W -f='${Version}' 81voltd 2>/dev/null)"
else
    echo "   81voltd NOT installed"
fi
echo "   modem: $(mmcli -L 2>/dev/null | head -1 || echo 'none')"

say "2/5 dependencies"
for p in libqmi-proxy libqmi-glib5 libmm-glib0 libqrtr1; do
    dpkg -s "$p" >/dev/null 2>&1 || die "missing package $p (apt-get install $p)"
done
echo "   dependencies present"

say "3/5 install 81voltd"
if ! dpkg -s 81voltd >/dev/null 2>&1; then
    deb=$(ls "$REPO_ROOT"/vendor/81voltd_*_arm64.deb /root/81voltd_*_arm64.deb 2>/dev/null | head -1)
    [ -n "$deb" ] || die "no 81voltd deb found — put 81voltd_*_arm64.deb in vendor/ (see vendor/README.md)"
    dpkg -i "$deb" || die "dpkg -i failed"
fi
echo "   $(dpkg-query -W -f='${Package} ${Version}' 81voltd)"

say "4/5 enable and start"
systemctl daemon-reload
systemctl enable --now 81voltd.service
sleep 8
systemctl is-active 81voltd.service

say "5/5 wait for the IMS bearer"
for i in $(seq 1 15); do
    if mmcli -b 1 2>/dev/null | grep -qi 'apn: IMS'; then break; fi
    sleep 4
done
mmcli -b 1 2>/dev/null | sed 's/\x1b\[[0-9;]*m//g' | grep -iE 'connected:|apn|ip type|interface' || \
    warn "IMS bearer not up yet — check journalctl -u 81voltd and ModemManager"

echo
echo "voice interface: $(mmcli -m 0 --voice-list-calls 2>&1 | head -1)"
echo
cat <<'EOF'
Test:
  mmcli -m 0 --voice-create-call="number=10086"   # free service number
  journalctl -u ModemManager -f | grep call0      # dialing -> ringing-out -> active
  mmcli -m 0 --voice-hangup-all

  mmcli -m 0 --messaging-create-sms="text='test',number='10086'"
  mmcli -s 0 --send
  mmcli -m 0 --messaging-delete-sms=0

Then decide the suspend trade-off (docs/IMS.md):
  systemctl disable --now modem-wakeup-off.service   # receive calls, worse idle power
  systemctl enable  --now modem-wakeup-off.service   # sleep well, no incoming calls
EOF
