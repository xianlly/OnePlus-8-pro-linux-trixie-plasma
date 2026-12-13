# Answers to the audit questions (Q1-Q9)

Written by the session that built the original rootfs. Where the honest answer
is "I do not know", it says so instead of guessing.

## Q1 — exact debootstrap command

Now committed as `build/10-bootstrap.sh`, and it is byte-for-byte what produced
the log:

```
debootstrap --arch=arm64 --variant=minbase \
  --components=main,contrib,non-free-firmware \
  --include=ca-certificates,locales,tzdata,systemd,systemd-sysv,dbus,apt-utils,gnupg,kmod,udev \
  forky /srv/build/root $MIRROR
```

No `--no-check-gpg`. Mirror came from `/srv/build/mirror.env`
(`https://mirrors.ustc.edu.cn/debian/`), pinned to IPv4 through `/etc/hosts`
because the mobile network's IPv6 path stalls downloads indefinitely.

## Q2 — origin of the musl binaries (most important)

**I do not know, and I never built them.** They were already on the device when
this work started. Facts I can vouch for:

- mtime is identical for all four (`2026-12-13 02:10`), i.e. the same batch as
  the Nura harvest; `/var/tmp/port-harvest` contains only files+meta, no sources.
- `dpkg -S` finds no owner for any of them; `hexagonrpcd` has a dpkg entry whose
  version string says `local build <local@localhost>`.
- `/srv/hexagonrpcd_0.5.0_arm64.deb` is **736 bytes and owns no files**: it is a
  placeholder, not the source of the binary (audit D10 confirmed my suspicion).
- They are musl-linked; the `musl` package is not installed, so the loader at
  `/lib/ld-musl-aarch64.so.1` also came from the same harvest.

**Recommendation** (what I would do): commit the four binaries plus
`ld-musl-aarch64.so.1`, `libhexagonrpc.so.0.5` into `files/usr/...` and
`files/lib/...`. Together they are ~270 KB, they have no package to fetch them
from, and a repo that cannot reproduce a working fingerprint stack is not
reproducible. `build/assets.manifest` already records their hashes so the build
fails loudly when they are missing.

## Q3 — `/usr/local/nura` (1.3 GB)

Not decided; this is the biggest open cost. The three options and my view:

| option | cost | my view |
|---|---|---|
| carry the tree whole | +1.3 GB per rootfs, and the new root would land near 6 GB | works today, no engineering, but unbounded |
| trim to the ldd closure | need to compute `ldd` for `fprintd`, `qsee-supplicant`, `qsee-app-loader`, `goodix-fp-overlay` and keep only those libs | **best short-term**: probably a few hundred MB instead of 1.3 GB |
| rebuild libfprint + `goodixoplus` against Debian's Qt 6.11 | real work, but removes the tree entirely | best long-term; Nura ships the driver source (`fingerprint/libfprint-goodixoplus/`) |

Until one is chosen, **any new rootfs has a broken fingerprint stack** — this is
the single blocker I would resolve before building again.

## Q4 — what `goodix-fp-overlay` is for

It is a **half-finished piece for the Plasma lock screen**, not something in use:

- it requires `Qt_6.12` while the system has 6.11.2, so it only resolves through
  `LD_LIBRARY_PATH=/usr/local/nura/lib`;
- nothing references it: no systemd unit, no PAM entry, no KWin script;
- Phosh unlock works without it, through `fprintd`'s D-Bus API.

Its intended wiring (from the Nura patches 0097/0099/0100 in the local Nura
repo) is: KWin layer-shell overlay + PAM `fingerprint-auth`. That is exactly the
piece "Plasma fingerprint maturity" needs, and it is not done.

## Q5 — firmware budget

Current `/lib/firmware` = 843,541,340 B. Yes, carry it whole; the disk is 217 GB.
If trimming is wanted, these are safe to drop on this device and nowhere else
used: `ath10k`, `ath12k`, `ar3k`, `ar5523.bin`, `wil6210`, `mwifiex`,
`brcm`, `intel`, `iwlwifi*`. **Do not drop**: `ath11k` (65 MB, the actual Wi-Fi),
`postmarketos` (120 MB), `qcom`, `regulatory.db*`.

## Q6 — which trial image is current

I cannot certify the later ones. Attribution:

| image | author | state |
|---|---|---|
| `rescue3.img` | this session | **verified**: it recovered the device once |
| `trial-plasma.img` | this session | chroot-style, **never booted** |
| `trial-plasma-chroot*.img`, `trial-plasma-switchroot*.img` | the next session | not built or tested by me |

`chroot` keeps systemd as a chrooted PID 1 (works, but systemd complains and
some units misbehave); `switch_root` makes systemd a real PID 1 (correct, but a
bug in the init means a kernel panic with no console). Until one is booted
successfully, `rescue3.img` is the only image I would rely on.

## Q7 — keep the Mobian source and pin?

Keep both. `alsa-ucm-conf` and `libssc` from Mobian differ meaningfully for this
device. Verify after installing Plasma that the pin has not captured KDE
packages: `LC_ALL=C apt-cache policy plasma-workspace` should show the plain
Debian candidate, not a Mobian one.

## Q8 — was a full nspawn smoke run?

Yes, twice, and it is measured, not assumed:

- run 1: `ssh.service` failed with `Bind to port 22 ... Address already in use`
  because nspawn shares the host netns;
- run 2 with `--private-network`: `ssh`, `NetworkManager`, `wpa_supplicant` all
  active; remaining failures `greetd` (`unable to lock pages: EPERM` - container
  lacks CAP_IPC_LOCK), `hexagonrpcd-sdsp`, `iio-sensor-proxy`, `81voltd`,
  `systemd-remount-fs`.

The greetd explanation is inference; the rest is from the unit states.

## Q9 — is `plasma-rootfs-20261213.tar.zst` worth patching?

No. It predates **five** repairs, not four: ath11k firmware, wpasupplicant, SSH
host keys, the qsee binaries, and `~/.config` ownership. Rebuild with the
corrected stages instead of patching a tarball.
