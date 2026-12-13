# trixie control build: the shell bug is gone (2026-12-13, night)

The forky image cannot run Plasma Mobile 6.7.4 usable
(`docs/P3-HARDWARE-BOOT-2026-12-13.md` §2). To test whether that is specific to
6.7.4, the same stages were run with `SUITE=trixie`:

```sh
ROOT=/srv/build/root-trixie SUITE=trixie sh run-build-trixie.sh
```

## Result

| item | forky (today) | **trixie (13.8)** |
|---|---|---|
| Plasma Mobile | 6.7.4 | **6.3.6-3** |
| iio-sensor-proxy | 3.9 | **3.7** |
| stages 10→62 | all OK | **all OK** (stage 40 took 1161 s) |
| `62-verify.sh` | problems: 0 | **problems: 0** |
| container smoke | pass | pass (two extra container-only failures) |
| **touch after boot** | dead until a lock/unlock cycle | **works immediately** |
| `raiselockscreenplugin` | 8–11 log lines per start, 4 overlays created | **0 lines — the plugin does not exist in 6.3.6** |
| plasmashell CPU | 40–70 % | **4 %**, stable for 16 min |
| plasmashell crashes | SIGSEGV every few minutes | one SIGABRT during startup, then stable |

The mobile shell's QML directory in 6.3.6 has no `raiselockscreenplugin` at all
(`ls …/mobileshell/` lists ActionDrawer, NotificationDrawer, QuickSettings … and
the plugin dirs `dpmsplugin`, `hapticsplugin`, `taskswitcherplugin`,
`screenbrightnessplugin`, `windowplugin` — no `raiselockscreenplugin`). The whole
class of bug that makes 6.7.4 unusable simply is not there.

**Conclusion: build the product on trixie, not forky.**

## Sensors: solved, and why 3.7 could never work

trixie's `iio-sensor-proxy` **3.7-3 is built without libssc** — `ldd` shows
libgudev only, and `libssc2` does not exist in trixie at all. The SDSP sensors
are only reachable over the SSC protocol, so with 3.7 the proxy restart-looped
("not a valid switch" over the PMIC ADCs, then exit) and
`net.hadess.SensorProxy` never appeared.

Fix, verified on the device: carry the host's **3.9** and **libssc.so.2**. The
forky-built binary links cleanly against trixie's glibc 2.41 (`ldd` resolves every
dependency) and then:

```
QRTR node discovered for SSC service
'registry' sensor available, discovering sensor now
Discovered 'proximity' (stk_stk2232), 'ambient_light' (tcs3701),
          'accel' (lsm6dsm), 'rotv' (Rotation Vector)
```

`HasAccelerometer`, `HasAmbientLight`, `HasProximity` are all true and the proxy
stays up. Stage 30 now performs this copy whenever the packaged proxy cannot do
SSC, and stage 62 fails the build if `iio-sensor-proxy` does not link libssc.

Known imperfection: the DSP reports `mount-matrix: all 0` for the accelerometer,
so the proxy falls back to an identity matrix (it warns about exactly that).

## Auto-rotation works (an earlier revision of this file got this wrong)

With the sensor proxy working, `AccelerometerOrientation` reads `"normal"` and the
screen really does rotate when the phone is turned — confirmed on the device by
hand.

An earlier revision of this file claimed Debian's KWin cannot do it, based on
`grep -a` over `/usr/bin/kwin_wayland` finding no `iio-sensor-proxy` /
`AccelerometerOrientation` strings. That check was inconclusive (the support can
live in a plugin or another `.so`) and the conclusion drawn from it was wrong:
nothing has to be patched and no rotation daemon has to be written.

Known imperfection: the DSP reports `mount-matrix: all 0` for the accelerometer,
so the proxy falls back to an identity matrix (it warns about exactly that). It
evidently does not stop rotation from working.

## Mobile network: two blockers found, neither is the SIM

The SIM is not the problem — after a clean boot the modem registers on its own:

```
state: registered   power state: on   access tech: lte, 5gnr
signal quality: 100%   operator id: 46011   packet service state: attached
```

(The earlier `lock: sim-pin2` reading is stale; it does not stop registration.)

### 1. `modem-wakeup-off.service` ran at boot and killed the modem (fixed)

The unit was `WantedBy=multi-user.target sleep.target`, so it also ran at boot.
It disabled the SDX55's PCIe/MHI wakeup, the device fell to
`runtime_status=suspended`, and every attempt to bring the modem up failed:

```
mmcli -m 0 --enable -> QMI protocol error (52): 'DeviceNotReady'
```

`files/etc/systemd/system/modem-wakeup-off.service` is now `WantedBy=sleep.target`
only, and after a clean boot the modem registers normally.

### 2. trixie's ModemManager cannot use `mhi_net` (workaround applied, data still unverified)

```
network-manager: failed to connect modem:
  Unsupported QMI kernel driver for 'net/mhi_hwip0': mhi_net
```

The message comes from ModemManager's `libmm-plugin-qcom-soc.so`, and the two
trees differ exactly there:

| | ModemManager | `libmm-plugin-qcom-soc.so` knows `mhi_net` |
|---|---|---|
| trixie | 1.24.0-1+deb13u1 (Debian) | **no** |
| forky | 1.24.2-2 (Nura mhi-net patch) | **yes** |

Stage 30 *tries* to install the patched .deb, but it cannot be installed on
trixie: `Depends: libc6 (>= 2.42)` while trixie has **glibc 2.41**, so apt
refuses and the stage's `|| warn` swallows the failure. Carrying just the patched
`libmm-plugin-qcom-soc.so` across is enough to get past the driver check, but the
bearer then fails with

```
couldn't start IPv6 network: QMI protocol error (70): 'InvalidOperation'
... port qrtr3 timed out 4-6 consecutive times
```

so mobile data is **not verified**. Next attempt should: boot cleanly, swap only
the plugin, and try `nmcli connection up CTNET` *once* before touching anything
else — repeated failed connect attempts appear to push the modem firmware into a
degraded state (QMI timeouts).

### Cross-check: the same hardware, same SIM, works on the Phosh system

Booting back into Phosh (forky) settles where the problem is not:

```
ModemManager: state: connected   power state: on   access tech: 5gnr
              packet service state: attached
nmcli:        CTNET:qrtr3:activated
address:      10.3.216.78/30 on qmapmux0.0
```

(IP captured after the reboot on 2026-12-13 23:3x.)

So the modem, the SIM and the carrier are fine, and forky's ModemManager 1.24.2
plus NetworkManager 1.58 do bring the data call up. The trixie gap is therefore
the ModemManager **version**, not the plugin alone: the daemon itself handles the
`mhi_net` net port. The patched .deb refuses to install because of
`libc6 (>= 2.42)`; that dependency is worth testing with `dpkg -i --force-depends`
(the plugin links against 2.41 fine, so the version bound may be an artefact of
the forky build environment) before rebuilding ModemManager for trixie.

Long-term options: build ModemManager 1.24.2 with the mhi-net patch against
trixie, or drop the bogus `libc6 (>= 2.42)` dependency from the patched .deb and
install it properly (the plugin itself links fine against 2.41).

### Attempt: build 1.24.2 for trixie and add the `mhi_net` branch (did not fix it)

Built upstream 1.24.2 on the device (`dpkg-buildpackage` with
`DEB_BUILD_OPTIONS=nocheck`; the test suite's `test-plugin-generic` needs real
udev devices and times out). The source already knows `mhi_net` in the generic
path — `src/mm-broadband-modem-qmi.c` has
`peek_port_qmi_for_data_mhi()` — but the **qcom-soc plugin variant**
(`src/plugins/qcom-soc/mm-broadband-modem-qmi-qcom-soc.c`) only handles `ipa` and
`bam-dmux`, so it rejects the data port before the bearer is created.

A one-function patch adding the `mhi_net` branch (and a variant that skips the
endpoint fill) gets the plugin past the driver check, and the modem reports
`ports: mhi_hwip0 (net), mhi_swip0 (ignored), qrtr3 (qmi)`, but every WDS call
still fails:

```
[modem0/bearer1] couldn't start IPv4 network: QMI protocol error (70): 'InvalidOperation'
[modem0/bearer1] couldn't start IPv6 network: QMI protocol error (70): 'InvalidOperation'
```

`mmcli -m 0 --simple-connect="apn=ctnet,ip-type=ipv4"` fails the same way, with
and without the APN credentials, so it is not the profile. The port's patch
therefore does more than the plugin branch — most likely the QMI data endpoint /
WDS bind sequence for `mhi_net`. Next step: take the Mobian OnePlus 8 Pro port's
`mobile-broadband/ModemManager` patch series (the one that produced the working
`1.24.2-2` used on forky) and apply it to the trixie source rather than
re-deriving it.

## What the trixie image still needs

1. **Sensors.** `iio-sensor-proxy` 3.7 restart-loops because `hexagonrpcd` cannot
   find the sensor configuration:
   ```
   hexagonrpcd: Could not open /odm/etc/sensor/config: No such file or directory
   hexagonrpcd: Could not open testsig.so (rb): No such file or directory
   ```
   Those files come from the phone's Android partitions (`dsp-firmware`,
   `oneplus-ota-fetch` → `setup-sensors`). In the trial boot `dsp-firmware`
   cannot determine the slot (no `androidboot.slot_suffix`), so they are missing.
   Options: ship the config, or make `dsp-firmware` work in the trial boot.
2. `zstd` is not installed in trixie — only affects snapshot tooling; install it
   when snapshotting.
3. `greetd` aborted four times at boot before it started (SIGABRT, ~1 s apart),
   then ran fine. Worth a look before a permanent switch.
4. `systemd-suspend.service` failed once — someone/something tried to suspend.
5. Fingerprint: same state as forky (TEE stack up, `/dev/goodix_fp` present,
   fprintd not started; the D-Bus/polkit work is still to do).

## Audio

Sink *内置音频 Speaker playback* and source *Stereo Microphones* are present,
`pw-play bell.oga` / `complete.oga` play without error. Volume keys and the
touch screen work.

## Snapshot

| item | value |
|---|---|
| file | `trixie-plasma-mobile-20261213.tar.zst` |
| location | `D:\oneplus8pro-snapshots\Plasma-Trixie-2026-12-13\` |
| size | 2,156,597,267 B (2.0 GiB) |
| sha256 | `261955d5a5185204381d58cbd2ce6f0f2443c4589e3ebf93fcf2668bf82f29a4` |
| verification | `sha256sum -c` OK on the PC copy |

Contains the live Wi-Fi credentials — do not publish as it stands.

## Where things are now

- `/new-root` = the trixie image (running, usable);
- `/new-root-forky` = the forky + plasma-desktop image verified earlier tonight;
- `/srv/build/repo` = the repository at the commit that produced both.
