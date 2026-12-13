#!/bin/sh
# Install the configuration this port adds: systemd units, udev rules, helper
# scripts and NetworkManager profiles. Idempotent.
. "$(dirname "$0")/lib.sh"

need_root
say "installing files/ over /"

# udev rules
install_tree "$FILES/usr/lib/udev/rules.d" /usr/lib/udev/rules.d
install_tree "$FILES/etc/udev/rules.d"     /etc/udev/rules.d

# systemd units and drop-ins
install_tree "$FILES/etc/systemd/system"              /etc/systemd/system
install_tree "$FILES/usr/lib/systemd/system"          /usr/lib/systemd/system

# helper scripts
# (iio-sensor-proxy itself is a Debian package, not shipped here; /usr/libexec
#  holds only that binary, so there is nothing to install from it.)
install_tree "$FILES/usr/local/bin"  /usr/local/bin
install_tree "$FILES/usr/local/sbin" /usr/local/sbin

# module / kernel configuration
install_tree "$FILES/etc/modprobe.d"    /etc/modprobe.d
install_tree "$FILES/etc/modules-load.d" /etc/modules-load.d

# NetworkManager profiles must be 0600 or NM ignores them
if [ -d "$FILES/etc/NetworkManager" ]; then
    install_tree "$FILES/etc/NetworkManager/conf.d" /etc/NetworkManager/conf.d
    install_tree "$FILES/etc/NetworkManager/system-connections" /etc/NetworkManager/system-connections
    chmod 600 /etc/NetworkManager/system-connections/*.nmconnection 2>/dev/null || true
fi

say "fixing permissions"
chmod 755 /usr/local/bin/* /usr/local/sbin/* 2>/dev/null || true
for u in /usr/libexec/*; do
    [ -f "$u" ] && chmod 755 "$u"
done

say "creating the fastrpc user/group (required by hexagonrpcd-sdsp)"
if ! getent group fastrpc >/dev/null; then
    groupadd --system fastrpc && echo "created group fastrpc"
fi
if ! getent passwd fastrpc >/dev/null; then
    useradd --system -g fastrpc -d /var/lib/hexagonrpcd -s /usr/sbin/nologin fastrpc \
        && echo "created user fastrpc"
fi

say "preparing /var/lib/hexagonrpcd"
mkdir -p /var/lib/hexagonrpcd/sensors-registry
chown root:root /var/lib/hexagonrpcd
chown -R fastrpc:fastrpc /var/lib/hexagonrpcd/sensors-registry
chmod 755 /var/lib/hexagonrpcd /var/lib/hexagonrpcd/sensors-registry

say "reloading systemd and udev"
systemctl daemon-reload
udevadm control --reload
udevadm trigger --subsystem-match=misc --action=change

say "enabling the units this port relies on (those that exist)"
# Enable links are generated state, deliberately not shipped in files/.
for u in hexagonrpcd-sdsp.service iio-sensor-proxy.service \
         modem-wakeup-off.service qsee-supplicant.service \
         'qsee-app-loader@gfp9608.service' \
         dsp-firmware.service sdx55-firmware.service sdx55-sim.service \
         sdx55-rfsd.service sdx55-gnss.service sdx55-callaudio.service \
         pd-mapper.service qrtr-ns.service rmtfs.service droid-juicer.service \
         oneplus-ota-fetch.service ois-gyro.service bootmac-bluetooth.service \
         q6voiced.service slpi-guard.service grow-rootfs.service \
         ModemManager.service NetworkManager.service bluetooth.service ssh.service; do
    if systemctl cat "$u" >/dev/null 2>&1; then
        systemctl enable "$u" >/dev/null 2>&1 && echo "   enabled $u" || true
    fi
done

say "masking the one unit that cannot work on this layout"
# It copies /mnt/persist/rfs/msm/mpss for tqftpserv, which does not exist here
# (the kernel loads firmware from /lib/firmware/postmarketos). Left enabled it
# fails on every boot.
if systemctl cat tqftpserv-populate-readwrite.service >/dev/null 2>&1; then
    state=$(systemctl is-enabled tqftpserv-populate-readwrite.service 2>/dev/null || true)
    if [ "$state" != "masked" ]; then
        systemctl mask tqftpserv-populate-readwrite.service >/dev/null 2>&1 \
            && echo "   masked tqftpserv-populate-readwrite.service" || true
    fi
fi

say "done — next: ./apply/20-sensors.sh"
