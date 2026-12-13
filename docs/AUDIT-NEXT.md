# Audit handoff: what is still open after the fix commit

Follows `docs/AUDIT-ANSWER-Q1-Q9.md`. Everything below was true at commit time.

## Fixed in this commit

| id | fix |
|---|---|
| D1 | `build/10-bootstrap.sh` added with the exact debootstrap parameters |
| D2 | `20-kernel-firmware.sh` copies the whole `/lib/firmware` and *fails* on any `modinfo -F firmware` miss |
| D3 | `30-hardware.sh` installs network/desktop stacks with Recommends; `rfkill-less` removed |
| D4 | `build/assets.manifest` + an ExecStart/ldd closure check inside stage 30 |
| D5 | `vendor/README.md` §1 rewritten: the support package ships only drop-ins, not binaries |
| D7 | `60-policy.sh` runs `ssh-keygen -A`, writes the `/run/sshd` tmpfiles rule and verifies the host keys |
| D8 | `40-desktop.sh` uses `vt = 7` and the Plasma **desktop** session, and fixes `~/.config` ownership |
| D9 | `build/README.md` table now matches the real files; `21-*`/`31-*` removed |

## Still open — pick these up first

1. **D6 / Q3 — `/usr/local/nura` (1.3 GB).** No stage copies it, so fingerprint
   is broken in any new rootfs. Decide: carry whole / trim to ldd closure /
   rebuild against Debian Qt. My recommendation: trim first, rebuild later.
2. **Q4 — `goodix-fp-overlay` is dead code.** It needs `Qt_6.12` and nothing
   invokes it. Either wire it (KWin layer-shell + PAM) or delete it from the
   manifest so it stops implying working Plasma fingerprint support.
3. **D10 — `/srv/hexagonrpcd_0.5.0_arm64.deb` is a 736-byte placeholder** that
   owns no files. The real binary is the musl one in `assets.manifest`. The deb
   should be deleted from the archive to stop confusing future readers.
4. **D11 — `/usr/local/lib/musl` (13 MB) is unreferenced.** Confirm it is a
   leftover, then delete; do not list it as part of the runtime closure.
5. **D12 — `SHA256SUMS` does not cover the images built after 15:10**
   (`rescue3.img` = `4c6d264e…`, `trial-*`). Append, do not rewrite.
6. **Q6 — no trial image has ever been booted** except `rescue3.img`. Someone
   has to actually `fastboot boot` the chroot or switch_root variant and record
   the result; until then "trial image works" is unproven.
7. **Q5 — firmware exclusions** are only a suggestion in the answers file; if
   trimming, the exclusion list must be committed and the closure check must
   still pass with 0 misses.

## What the next session must not do

- Do not run `90-switch.sh` on a device reachable only over the network.
- Do not skip `systemd-nspawn --private-network` before a real boot.
- Do not hand-pick firmware directories.
- Do not treat `assets.manifest` "origin = unknown" entries as optional; they
  are the ones that silently break fingerprint and sensors.

---

## Resolution log — second audit session, 2026-12-13

Decisions and fixes made after the list above was written.

| item | resolution |
|---|---|
| **D6 / Q3** | **Decided: trim.** The daemon needs 21 files / 8,574,716 B, listed with hashes in `build/nura-fprintd.closure` and installed by the new `build/35-fingerprint.sh`. Proven sufficient on the device: with only those files, `LD_LIBRARY_PATH=<tree>/lib bin/fprintd --help` resolves every library and exits 0. The full tree is 1.27 GiB. |
| **Q4** | **`goodix-fp-overlay` is not shipped.** Needs `Qt_6.12` (system has 6.11.2), nothing invokes it, and its closure is 249 MiB of musl Mesa/LLVM (`libLLVM` 169.5 + `libgallium` 36.7). Rebuilding it against Debian Qt is impossible in forky: `layer-shell-qt-dev` is not available. Binary stays in the archive; `build/assets.manifest` records it as NOT shipped. |
| **N1** (new defect) | The `ExecStart` closure check in stage 30 was a no-op for shell wrappers — `ldd` on a script prints `not a dynamic executable`, so `grep 'not found'` passed even with the daemon absent. Moved to `build/62-verify.sh`, which runs last, follows `exec <path>` in wrappers, and honours each unit's `Environment=` so `LD_LIBRARY_PATH` is set for `ldd`. It now `die`s instead of warning. |
| **N2** (new defect) | Stage 30 no longer installs Debian `fprintd` / `libfprint-2-2`: their `net.reactivated.Fprint.service` (`Exec=/usr/libexec/fprintd`) overwrites the Nura one (`Exec=/usr/local/bin/fprintd-daemon`), so D-Bus would activate a daemon without the `goodixoplus` driver. |
| **N3** (new defect) | The Nura D-Bus activation file was missing from the repo. Added as `files/usr/share/dbus-1/system-services/net.reactivated.Fprint.service`, byte-identical to the device copy (sha256 `eb7addad…`, 89 B). |
| **D10** | Confirmed placeholder: its own description is "temporary dependency stub for Mobian image build" and `dpkg -L` lists only `/`. Documented in `build/assets.manifest`. |
| **D11** | Confirmed unreferenced leftover; not carried. |
| **D12** | `SHA256SUMS` now covers `rescue3.img` and the five `trial-*` images, and was re-verified with `sha256sum -c` (12/12 OK). `trial-plasma.img` and `trial-plasma-chroot-good.img` are byte-identical. |
| **Q6** | Still open by nature: no trial image has been booted. Unchanged. |

What is still missing from a "Plasma fingerprint unlock": `libpam-fprintd` (PAM
route) or a rebuilt overlay. Both are P4; the trimmed runtime gives the same
fprintd D-Bus capability Phosh uses today.

