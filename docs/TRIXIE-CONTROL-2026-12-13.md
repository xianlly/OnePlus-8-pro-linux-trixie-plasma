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
