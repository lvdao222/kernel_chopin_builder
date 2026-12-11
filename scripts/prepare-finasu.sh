#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Wire FinaSU into the kernel tree with the upstream setup script.
set -euo pipefail

ref=${1:-${FINASU_REF:-v2.0.2}}
repo=${FINASU_REPO:-https://github.com/LyraVoid/FinaSU.git}

cd "$(dirname "$0")/.."
[[ -d drivers ]] || { printf 'FinaSU: drivers/ not found, run at the kernel tree root\n' >&2; exit 1; }
dir=${FINASU_DIR:-$PWD/FinaSU}

if [[ ! -d "$dir/.git" ]]; then
    rm -rf "$dir"
    git init --quiet "$dir"
    git -C "$dir" remote add origin "$repo"
fi
git -C "$dir" fetch --depth=1 origin "$ref"
git -C "$dir" checkout --quiet --detach FETCH_HEAD

# FinaSU's setup uses `ln -sf`, which follows an existing symlink instead of
# replacing it. Drop the previous manager link first so drivers/kernelsu
# really points at this checkout.
if [[ -L drivers/kernelsu ]]; then
    rm -f drivers/kernelsu
fi

FINASU_DIR="$dir" FINASU_KEEP_SOURCE=1 bash "$dir/kernel/setup.sh" --dir "$dir"

printf 'FinaSU %s ready (%s)\n' "$ref" "$(git -C "$dir" rev-parse --short HEAD)"
