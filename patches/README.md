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
`qrtr3` and `qmapmux0.0` gets a carrier `10.x.x.x/28` address (IPv4+IPv6).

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

## 81voltd — the IMS Data (IMSD) responder — **required for SMS and VoLTE**

This is the one that decides whether telephony works at all.

On a VoLTE-only network there is no CS domain, so SMS and calls must go over IMS.
IMS registration is driven by the modem firmware, but the modem first asks the
application processor to bring up the IMS PDN over QMI **service 770** (IMSD,
requests `0x20` start / `0x21` stop). `ModemManager` does not implement IMSD:

```
mmcli -s 0 --send   →  error: cs-domain-not-available
```

`81voltd` is a minimal IMSD responder. postmarketOS ships it as a dependency of
`soc-qcom-modem` and enables it at boot (`rc-update add 81voltd default`), which
is why Nura has working SMS and calls.

The Mobian OnePlus 8 Pro port packages it for Debian with three patches:
`81voltd 1.2.0-2np1`. Install it as described in `docs/IMS.md` and
`apply/60-telephony.sh`.

Verified here:

```
[modem0/bearer1] apn: IMS | ip type: ipv6 | profile id: 2 | connected
call0: dialing (outgoing-started) → ringing-out → active → terminated
mmcli -s 0 --send → successfully sent the SMS
```

Upstream: the `81voltd` project; packaging and patches from the port.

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

## kscreenlocker — greeter layer-shell Top (lock-screen fingerprint ring)

Without this, the fingerprint ring (`goodix-fp-overlay`) is drawn under the lock
screen: the kscreenlocker 6.3.5 greeter puts its layer surface in the Overlay
layer, so it covers the overlay window. Upstream lowered it to Top
(kscreenlocker!283); this is the same one-line change:

```diff
-            layerShellWindow->setLayer(LayerShellQt::Window::LayerOverlay);
+            layerShellWindow->setLayer(LayerShellQt::Window::LayerTop);
```

`patches/kscreenlocker-6.3.5-greeter-layershell-top.patch` applies to the
trixie source package. Build it on the phone:

```sh
apt-get source kscreenlocker=6.3.5-1
patch -p1 -d kscreenlocker-6.3.5 < patches/kscreenlocker-6.3.5-greeter-layershell-top.patch
apt-get build-dep -y kscreenlocker
cd kscreenlocker-6.3.5 && DEB_BUILD_OPTIONS=nocheck dpkg-buildpackage -b -uc -us -j4
sudo dpkg -i ../libkscreenlocker6_6.3.5-1_arm64.deb   # unlock + lock to start a new greeter
```

Note: `apt-get source` picks the newest source version (sid 6.7.4 already has
the fix); use `=6.3.5-1` and park `sid-src.list` while installing build-deps so
apt does not resolve 6.7.4's dependencies.

## Plasma Mobile lock screen — fingerprint unlock

`files/usr/share/plasma/shells/org.kde.plasma.mobileshell/contents/lockscreen/LockScreenState.qml`
is the stock 6.3.6 file with one change: `onSucceeded()` no longer gates on
`authenticator.hadPrompt`. A fingerprint/smartcard authentication is
non-interactive — no prompt is shown, so `hadPrompt` stays false and the stock
QML would receive the successful PAM result and *not* unlock.

The same file is also shipped by the `plasma-mobile` package; the overlay in
`files/` wins because the build stages copy `files/` over the rootfs.

## PAM — `kde-fingerprint` must not ask for a password

`files/etc/pam.d/{kde,kde-fingerprint,kde-smartcard}` come from the
kscreenlocker package's `/usr/lib/pam.d/`, but with the
`auth optional pam_kwallet5.so` line removed from `kde-fingerprint`: that module
prompts for a password ("Password:"), which blocks `pam_authenticate()` forever
for a fingerprint (there is no password to type), so `pam_fprintd`'s success is
never reported. `libpam-fprintd` supplies `pam_fprintd.so`.

## No kernel patches

The kernel is the pmOS `sm8250` one the port ships; this repository adds no
kernel changes. The suspend fix is a userspace wakeup-source policy, not a patch.
