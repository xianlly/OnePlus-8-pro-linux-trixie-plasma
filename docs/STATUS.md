# Hardware status — measured, not assumed

> **2026-12-14**: this table is the **Phosh** system on `/` (Debian forky), which is the
> working daily driver and where mobile data is verified. The Plasma Mobile build is a
> separate root (`/new-root`, Debian trixie, Plasma Mobile 6.3.6); its per-item state is in
> [PLASMA-ACCEPTANCE.md](PLASMA-ACCEPTANCE.md).


Verified on an **IN2020** (OnePlus 8 Pro, `instantnoodlep`), December 2026.
Values marked as examples are from that device; MAC/IP/serial are anonymised.

| Item | Result | Evidence |
|---|---|---|
| Kernel | ✅ | `7.2.0 #114-postmarketos-qcom-sm8250`, pmOS tag `sm8250-7.2.0_git20261010` |
| Root filesystem | ✅ | Debian `forky/sid`, ext4 grown online to 217 GiB, 13 GiB used |
| Display / touch | ✅ | `msm_dpu` DRM, panel up, touch through `s6sy761` |
| GPU | ✅ | `GL vendor: freedreno`, EGL driver `msm`, phoc GLES2 renderer |
| Desktop | ✅ | Phosh: `phoc` + `gnome-session --session=phosh` + `phosh` + `phosh-osk-stevia`, started via `greetd` |
| Wi-Fi | ✅ | `wlp1s0` DHCP address (e.g. `192.0.2.26/24`), `<YOUR_HOTSPOT>` profile |
| Bluetooth | ✅ | `hci0 UP RUNNING`, QCA, stable MAC via `bootmac-bluetooth`, no rfkill block |
| Audio | ✅ | `pipewire`/`wireplumber`/`pipewire-pulse` active, card `OnePlus 8 Pro` (MultiMedia1/2), `CallAudio` client attached |
| Accelerometer | ✅ | `monitor-sensor`: `Tilt changed: face-down`, `Accelerometer orientation changed: normal` |
| Ambient light | ✅ | `monitor-sensor`: `Light changed: 160.8 → 145.5 → 230.4 (lux)` |
| Proximity | ✅ | `Has proximity sensor (near: 0)`, toggles with a hand over the sensor |
| Compass | ✅ | `Compass heading changed: 332.90 → 333.13 → 333.79` |
| Gyroscope | ➖ | present (`lsm6dso`), but `iio-sensor-proxy` has no gyro D-Bus API — not exposed |
| Fingerprint | ✅ | Goodix optical under-display; `net.reactivated.Fprint` enumerates `/net/reactivated/Fprint/Device/0`, `Claim` succeeds, print enrolled, authentication verified from Settings |
| Mobile data | ✅ | SDX55 over PCIe/MHI: `mmcli` `state: connected`, `access tech: lte, 5gnr`, `qmapmux0.0` with a carrier `10.x.x.x/30` address |
| Suspend | ✅ | `s2idle`: 90 s RTC-alarm test slept 92 s; `suspend_stats.success` increments; wakes on power key. Only with `modem-wakeup-off` active — see docs/IMS.md for the tradeoff |
| Resume health | ✅ | after resume: sensors 4/4, Wi-Fi, `qmapmux0.0`, Bluetooth, TEE all still active, `systemctl --failed` empty |
| Volume keys | ✅ | `gpio-keys` `KEY=c000000000000` (VOLUME_UP/DOWN) |
| Failed units | ✅ none | `tqftpserv-populate-readwrite` masked (not used on this layout) |
| SMS | ✅ | `mmcli -s 0 --send` → `successfully sent the SMS` (needs `81voltd`) |
| Calls / VoLTE | ✅ | `dialling → ringing-out → active → terminated` to 10086; audio path `q6voiced` + `sdx55-callaudio` |
| WWAN toggle | ⚠️ | no rfkill device for the modem |
| Cameras | ⚠️ | opens and streams through libcamera, but colours are uncalibrated (`imx689.yaml` missing → `uncalibrated.yaml`) and nothing drives the VCM (`focus_absolute` stays at 0). See [CAMERA](CAMERA.md) |

## Numbers worth remembering

```
# sensors
IIO_SENSOR_PROXY_TYPE = ssc-accel ssc-proximity ssc-light ssc-compass
/dev/fastrpc-sdsp     = crw-rw---- fastrpc:fastrpc
/usr/share/qcom       = 716 files (sm8250/OnePlus/instantnoodlep/{sensors,dsp})
registry              = /var/lib/hexagonrpcd/sensors-registry, ~609 files, fastrpc:fastrpc

# fingerprint
/dev/goodix_fp              = crw------- root:root
qsee-app-loader@gfp9608     = event=application_loaded app=gfp9608 session=1
/var/lib/fprint/<user>/goodixoplus/oplus:gfp9608/...

# power
/sys/power/mem_sleep        = [s2idle]
suspend_stats.success       = grows (was 0 before the fix)
modem wakeup nodes          = mhi0, mhi1, 0002:01:00.0  ->  power/wakeup = disabled
```

## Reproducing the checks

`apply/90-verify.sh` runs all of the above and prints PASS/FAIL per item.
The raw dumps this table was built from are in [`../meta/`](../meta)
(`system.txt` = kernel/cmdline/units/versions, `packages.tsv` = full package list).


## Chosen configuration: power first

The device is used as a rarely-called phone, so the verified configuration keeps
the modem's wakeup sources disabled (`modem-wakeup-off.service` enabled). That
gives real `s2idle` (92 s in a 90 s test) at the cost of incoming calls not
waking the device. SMS and outgoing calls work normally.

If you want incoming calls instead:

```sh
sudo systemctl disable --now modem-wakeup-off.service
```

and expect ~5 s idle windows instead.
