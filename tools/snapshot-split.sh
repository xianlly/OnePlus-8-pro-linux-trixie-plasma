#!/bin/sh
# Split the rootfs snapshot into GitHub-Release-sized parts.
#
# GitHub caps a single release asset at 2 GiB, and forky-sleep-fp.tar.zst is
# 3,478,611,310 B (~3.24 GiB), so it has to be published as two parts.
#
# Usage:  ./tools/snapshot-split.sh forky-sleep-fp.tar.zst [outdir]
set -eu

src=${1:?usage: $0 <snapshot.tar.zst> [outdir]}
out=${2:-.}
part_size=${PART_SIZE:-1700M}

base=$(basename "$src")
[ -f "$src" ] || { echo "no such file: $src" >&2; exit 1; }

mkdir -p "$out"
rm -f "$out/$base".part-*
split -b "$part_size" -d -a 2 "$src" "$out/$base.part-"

echo "created:"
ls -l "$out/$base".part-*
echo
echo "checksums (publish these next to the parts):"
( cd "$out" && sha256sum "$base".part-* )
