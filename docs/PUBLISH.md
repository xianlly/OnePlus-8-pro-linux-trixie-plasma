# Publishing this repository

## 1. Create the GitHub repository

```sh
cd /path/to/oneplus8pro-trixie
git remote add origin https://github.com/xianlly/OnePlus-8-pro-linux-trixie-plasma.git
git push -u origin main
```

The repo is 99 files, no binaries, no blobs — it pushes instantly.

## 2. Publish the rootfs snapshot as a release asset

**GitHub caps a single release asset at 2 GiB.** The snapshot is
3,478,611,310 B (≈3.24 GiB), so split it into two parts first:

```sh
./tools/snapshot-split.sh forky-sleep-fp.tar.zst out/
```

Upload `forky-sleep-fp.tar.zst.part-00` and `.part-01` to a release tagged
e.g. `v2026.12.13`, paste the printed checksums into the release notes, and tell
users to run:

```sh
./tools/snapshot-join.sh <download-dir> 2a94d13fc65cd54bf59440434a4936e3ed499caf6eb982d38221410994e3e184
```

That verifies the reassembled file against the SHA256 of the whole tarball.

Alternative hosts without the 2 GiB limit: archive.org, a self-hosted mirror, or
any object store. Whatever you use, publish the same SHA256.

## 3. What not to upload

- The OnePlus OTA sensor tree (`/usr/share/qcom/...`, 716 files)
- Firmware (`slpi.mbn`, `adsp.mbn`, `cdsp.mbn`)
- The Goodix TA (`gfp9608.mbn`)
- Boot images derived from the vendor kernel, unless you are sure of the licence
- Your Wi-Fi PSK, device serial, IMEI — `meta/README.md` lists what was sanitised

`.gitignore` already excludes `*.tar.zst`, `*.img`, `*.simg`, `*.mbn`, `*.bin`.

## 4. Release checklist

- [ ] `apply/90-verify.sh` passes on a freshly applied system
- [ ] `docs/STATUS.md` matches reality (update the date when you re-verify)
- [ ] snapshot SHA256 in `docs/RESTORE.md`, the release notes and the tag match
- [ ] no serial / PSK / MAC in `git log -p`
- [ ] `docs/CREDITS.md` still names the Mobian and Nura authors correctly
