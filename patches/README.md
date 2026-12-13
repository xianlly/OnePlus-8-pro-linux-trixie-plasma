# Patches

Nothing in this directory is redistributed. The patches that matter for this
port are maintained by the upstream projects that make the device work; apply
them from there so licence and version stay correct.

## ModemManager — the `mhi_net` backport (required for mobile data)

Stock `modemmanager 1.24.2-2` refuses the SDX55 because it does not recognise the
`mhi_net` QMI driver:

```
Unsupported QMI kernel driver for mhi_net
```

Symptom: `mmcli -L` shows a modem, but no bearer comes up and `qmapmux0.0`
never gets an address. With the backport, NetworkManager binds `CTNET` to
`qrtr3` and `qmapmux0.0` gets a carrier `10.x.x.x/30` address.

The patch series lives in the Mobian OnePlus 8 Pro port:

- `mobile-broadband/ModemManager`, the SDX55 patch set used by the port
  (the port pins upstream commit `7f0bf17`, 1.25.95), plus
  `0007-build-with-libqmi-1.38.patch` when built against Debian's libqmi.

Build it on the phone:

```sh
apt-get build-dep modemmanager
apt-get source modemmanager        # or use the port's scripts/build-modem-debs.sh
# apply the port's mhi_net patches
dpkg-buildpackage -b -uc -us
sudo dpkg -i modemmanager_*.deb libmm-glib0_*.deb
```

Newer ModemManager releases may include the change upstream — check before
patching.

## hexagonrpcd — writable sensor registry

The sensor DSP wants to persist its registry. The port's hexagonrpcd build adds a
`-w DIR` persist directory; without it the accelerometer never comes up.

Instead of patching, this repository relies on the Nura/Mobian build of
`hexagonrpcd 0.5.0` together with the systemd drop-in
`files/usr/lib/systemd/system/hexagonrpcd-sdsp.service.d/writable-registry.conf`:

```ini
[Service]
ExecStart=
ExecStart=/usr/bin/hexagonrpcd -f /dev/fastrpc-sdsp -d sdsp -s -w /var/lib/hexagonrpcd/sensors-registry
```

Upstream: <https://github.com/linux-msm/hexagonrpc>

## iio-sensor-proxy

No patch is needed on Debian **3.9**: it already understands `ssc-light` and
`ssc-compass`. Earlier ports patched 3.9 for a claim/start race
(`Start sensors claimed while they were being opened`); if you are on 3.9 without
that fix and see sensors disappearing after a subsystem restart, apply the event
handler patch from the Mobian port's `debpatches/iio-sensor-proxy/`.

Upstream: <https://gitlab.freedesktop.org/hadess/iio-sensor-proxy>

## 81voltd (VoLTE)

The port builds `81voltd 1.2.0` with three patches to drive IMS. **It is not
used by this port**: nothing here implements an IMS client, which is why SMS and
calls do not work (see `docs/STATUS.md`). Kept here as a pointer only.

## No kernel patches

The kernel is the pmOS `sm8250` one the port ships; this repository adds no
kernel changes. The suspend fix is a userspace wakeup-source policy, not a patch.
