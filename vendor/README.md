# Vendor assets

## 1. What actually provides the QSEE / Goodix pieces

Earlier revisions of this file claimed the Mobian `oneplus-instantnoodlep-support`
package ships `qsee-supplicant` and `qsee-app-loader`. **That is wrong** (audit
D5): that package only ships four configuration/drop-in files
(`qsee-supplicant.service.d/*`, `qsee-app-loader@.service.d/*`).

The executables themselves are **musl-linked binaries that no Debian package
owns**:

| path | size | notes |
|---|---|---|
| `/usr/sbin/qsee-supplicant` | 67392 | interpreter `/lib/ld-musl-aarch64.so.1` |
| `/usr/sbin/qsee-app-loader` | 67312 | same |
| `/usr/sbin/goodix-fp-overlay` | 67976 | needs `Qt_6.12`; only resolvable with `LD_LIBRARY_PATH=/usr/local/nura/lib` |
| `/usr/bin/hexagonrpcd` | 68416 | musl; dpkg lists a local build |

Their **origin is unknown**: they appeared on 2026-12-13 02:10 in the same batch
as the Nura harvest and there is no source tree or build script on the device.
Exact hashes are in `build/assets.manifest`.

The `gfp9608` TA is a separate file: `/usr/lib/firmware/gfp9608.mbn` (6.8M).

## 2. Firmware

Copy `/lib/firmware` **as a whole** (843M). Hand-picking directories is what
missed `ath11k` (65M, top level) and produced a device without Wi-Fi.
`/usr/share/qcom` (2.1M) carries the sensor registry tree and is also required.

## 3. `/usr/local/lib/musl` (13M, 22 files)

Currently **unreferenced** (audit D11): no `ld-musl` path file, no unit, no
`LD_LIBRARY_PATH` mentions it. Treat it as a leftover of an earlier approach
unless someone re-wires it.

## 4. `/usr/local/nura` (1.3G, 1259 files)

The musl Qt 6.12 + KF6 runtime that `fprintd.service` and the two qsee drop-ins
point at via `LD_LIBRARY_PATH`. No build stage copies it yet; the three options
(carry it whole / trim to the ldd closure / rebuild fprintd against Debian Qt)
are discussed in `docs/AUDIT-ANSWER-Q1-Q9.md` Q3. Until one is chosen, a new
rootfs will have a broken fingerprint stack.
