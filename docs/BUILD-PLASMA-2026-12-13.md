# Clean Plasma rootfs: build and container smoke test (2026-12-13)

Status: **built and smoke-tested in a container. It has never been booted on the
hardware** — that is P3 and it is the only way to prove GPU, touch, audio,
sensors and fingerprint against real devices.

## Result

| metric | value |
|---|---|
| size | 4.4 GiB |
| packages | 1241 |
| files | 77,497 |
| stages | 10 → 62, all OK |
| `62-verify.sh` | `problems: 0`, closure clean |
| container smoke | **PASS** — only the failures documented in `build/README.md` |

Stage timings from the successful run (`/srv/build/logs/build-resume-20261213-104639.log`):

| stage | time |
|---|---|
| 10 bootstrap | 175 s |
| 15 base-config | 1 s |
| 20 kernel + firmware | 9 s |
| 30 hardware | 9 s (after packages were cached; 67 s cold) |
| 35 fingerprint | 0 s |
| 40 desktop (Plasma) | 445 s |
| 50 ime + locale | 63 s |
| 60 policy + ssh keys | 18 s |
| 61 enable units | 1 s |
| 62 verify | 1 s |

## Defects found while building, and what they cost

Each one would have shipped a broken image, and none was visible from the
repository alone.

1. **The firmware closure assertion could never pass.** It demanded every
   firmware file requested by *any* module. Measured: 71 distinct names, and 65
   are absent on the running device too (`rtl_bt`, `intel`, `renesas_usb_fw` …);
   `ath11k` asks for `ath11k/QCA6390/hw2.0/*`, a wildcard. Stage 20 now expands
   wildcards and asserts only "present on the host ⇒ present in the root":
   `requested 71, absent here too 65, MISSING in root 0`.
2. **`oneplus-instantnoodlep-support` was never installed** — only imitated by
   `files/`. Diffing the .deb against the overlay: 77 files missing, including
   the device ALSA UCM, the wireplumber speaker/camera profiles, the
   `hexagonrpcd-sdsp` writable-registry drop-in, the stable Wi-Fi MAC and
   `pil-squasher`. A rootfs built the old way had **no audio at all**. Stage 30
   now installs it and asserts nine of those paths.
3. **The support package cannot be installed without the 736-byte stub.** It
   `Depends: hexagonrpcd (>= 0.5.0)`; Debian only has 0.4.0-2. The "placeholder"
   deb that audit D10 recommended deleting is load-bearing: it supplies the dpkg
   version while the musl 0.5.0 binary supplies the file.
4. **dpkg asked a conffile question and died on EOF.** The support package ships
   `ak7375.conf` and the qsee drop-ins as conffiles, which `files/` had already
   written. Local packages are now installed with `--force-confnew`; `files/` is
   applied afterwards and wins.
5. **Everything the overlay copied was world-writable.** The repository is
   authored on Windows: tar through drvfs delivers 0777, and git recorded 100644
   even for scripts, so `usr/local/bin/*` would not have been executable after a
   Linux checkout. Fixed in two places: 47 paths are `100755` in the index, and
   stage 30 normalizes modes (config 644, executable trees 755) and leaves
   `/etc/ssh`, `/etc/shadow` and the NetworkManager credentials alone.
   Result: 0 world-writable files under `/etc`, systemd silent.
6. **The ExecStart closure check was a no-op for shell wrappers** (moved to stage
   62, which follows `exec` targets and honours each unit's `Environment=`).

## Container smoke test (P2)

`systemd-nspawn -D /srv/build/root --boot --machine=trial --private-network`

| check | result |
|---|---|
| `ssh`, `NetworkManager`, `wpa_supplicant`, `dbus` | **active** |
| fingerprint D-Bus activation | `Exec=/usr/local/bin/fprintd-daemon`, name owned, daemon present |
| Debian `fprintd` | not installed (correct — rule 8) |
| ALSA UCM for this phone | present (`OnePlus8Pro/HiFi.conf`, `conf.d/sm8250/…`) |
| sessions | `plasma.desktop`, `plasma-mobile.desktop` |
| `display-manager` | → `greetd.service`, `vt = 7` |

Nine units fail inside the container. Each was checked against the real device
(where they are active, or inactive one-shots that already succeeded) and
against the reason they fail here:

| unit | why it fails in a container |
|---|---|
| `greetd` | SIGABRT, no seat/DRM |
| `hexagonrpcd-sdsp` | `ConditionPathExists=/dev/fastrpc-sdsp` unmet |
| `iio-sensor-proxy` | no DSP, restart loop |
| `81voltd` | no modem/QRTR |
| `systemd-remount-fs` | no fstab remount in a container |
| `tpm-udev.path/.service` | no `/dev/tpm0` |
| `droid-juicer` | no Android partitions |
| `dsp-firmware` | no dsp partition to pull firmware from |
| `grow-rootfs` | `resize2fs` on the container root |
| `sdx55-rfsd` | no modem/QRTR |

`droid-juicer.service` carries `ExecStartPost=/usr/sbin/reboot`: on real hardware
the first boot may extract firmware from the Android partitions and reboot once.
That is the port's design, not a defect.

## Snapshot

| item | value |
|---|---|
| file | `plasma-clean-20261213.tar.zst` |
| location | `D:\oneplus8pro-snapshots\Plasma-Clean-2026-12-13\` and `/srv/build/` on the device |
| size | 1,753,380,803 B (1.7 GiB) |
| sha256 | `e5c92fcb871e2082b7afd837d2e8e2de75d61ba77cbc7b573e64d1997ef588b3` |
| uncompressed | 4,545,863,680 B, 116,931 entries |
| integrity | `zstd -t` OK; hash recomputed independently on the PC and identical |

Excluded (contents only, directories kept): `/proc`, `/sys`, `/run`, `/tmp`,
`/var/log/journal`, `/var/cache/apt/archives`. All rebuild on boot.

Restore: `zstd -dc plasma-clean-20261213.tar.zst | tar -C /mnt -xpf -` from a
rescue environment, never over a root you are currently running from.

## What is still unproven

- **Everything that needs the hardware**: kwin taking DRM, touch, audio,
  sensors/rotation, fingerprint enroll/unlock, calls/SMS, sleep.
- Whether `greetd` survives on a real seat (it aborts in the container).
- Whether the Plasma desktop session is genuinely interactive on this GPU.

## Known deltas from the Phosh system

| delta | reason |
|---|---|
| no `plymouth` | boot splash only; `droid-juicer`'s call to it is `-`-prefixed, so harmless |
| no `libpam-fprintd`, no `goodix-fp-overlay` | Plasma lock-screen fingerprint is P4: `layer-shell-qt-dev` does not exist in forky |
| Mobian repository absent | only `alsa-ucm-conf 1.2.16.1-1mobian2` is vendored, as a single verified deb; a global 700 pin was rejected because it can force downgrades in a Debian-based rootfs |
| session is `plasma.desktop` | `plasma-mobile`'s panel swallows taps after unlock (upstream) |
