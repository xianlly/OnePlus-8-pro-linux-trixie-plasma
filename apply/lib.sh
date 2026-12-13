#!/bin/sh
# Shared helpers for the apply/ scripts. Source it, do not run it.
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
FILES="$REPO_ROOT/files"

say()  { printf '\n==> %s\n' "$*"; }
warn() { printf '!!  %s\n' "$*" >&2; }
die()  { printf 'XX  %s\n' "$*" >&2; exit 1; }

need_root() {
    [ "$(id -u)" = 0 ] || die "run as root (sudo $0)"
}

# install_tree <srcdir> <destdir>
# Copies a harvested tree over the live filesystem, creating parent dirs.
install_tree() {
    src=$1; dst=$2
    [ -d "$src" ] || return 0
    ( cd "$src" && find . -type f -o -type l ) | while IFS= read -r rel; do
        rel=${rel#./}
        mkdir -p "$dst/$(dirname "$rel")"
        cp -a "$src/$rel" "$dst/$rel"
    done
}

# is_enabled <unit>
is_enabled() { systemctl is-enabled --quiet "$1" 2>/dev/null; }

have_cmd() { command -v "$1" >/dev/null 2>&1; }

qcom_tree_files() { find /usr/share/qcom -type f 2>/dev/null | wc -l; }
