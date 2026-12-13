#!/bin/sh
# Reassemble and verify the rootfs snapshot published as two parts.
#
# Usage:  ./tools/snapshot-join.sh <dir-with-parts> [expected-sha256]
set -eu

dir=${1:?usage: $0 <dir-with-parts> [expected-sha256]}
want=${2:-}
base=forky-sleep-fp.tar.zst

cd "$dir"
ls "$base".part-* >/dev/null 2>&1 || { echo "no $base.part-* in $dir" >&2; exit 1; }

cat "$base".part-* > "$base"

got=$(sha256sum "$base" | awk '{print $1}')
echo "sha256: $got"
if [ -n "$want" ]; then
    if [ "$got" = "$want" ]; then
        echo "OK — matches the expected checksum"
    else
        echo "MISMATCH — expected $want" >&2
        exit 1
    fi
else
    echo "expected (from the release notes): 2a94d13fc65cd54bf59440434a4936e3ed499caf6eb982d38221410994e3e184"
fi

echo
echo "next: follow docs/RESTORE.md, step 2"
