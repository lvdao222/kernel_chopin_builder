#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Integrate NoMount into this kernel tree with the upstream setup script.
#
# NoMount is a VFS path-redirection framework. On non-GKI kernels it is built
# into the tree as fs/nomount instead of being loaded as the prebuilt GKI LKM.
# https://github.com/maxsteeel/nomount/blob/master/kernel/README.md
#
# Usage: prepare-nomount.sh [ref]
# NOMOUNT_REF provides the ref when no argument is given.
set -euo pipefail

ref=${1:-${NOMOUNT_REF:-v2.3.1}}
repo_url=https://raw.githubusercontent.com/maxsteeel/nomount

cd "$(dirname "$0")/.."
[[ -d fs ]] || { printf 'NoMount: fs/ not found, run at the kernel tree root\n' >&2; exit 1; }

# Use the documented "Automatic Built-in Integration" path: the upstream
# setup script creates fs/nomount and wires fs/Makefile and fs/Kconfig.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
curl --fail --location --retry 3 --output "$tmp/setup.sh" \
    "$repo_url/$ref/kernel/setup.sh"
bash "$tmp/setup.sh" "$ref"

[[ -f fs/nomount/Kconfig ]] || { printf 'NoMount: fs/nomount/Kconfig missing\n' >&2; exit 1; }
grep -q 'CONFIG_NOMOUNT' fs/Makefile || { printf 'NoMount: fs/Makefile not wired\n' >&2; exit 1; }
grep -q 'fs/nomount/Kconfig' fs/Kconfig || { printf 'NoMount: fs/Kconfig not wired\n' >&2; exit 1; }

printf 'NoMount %s integrated (fs/nomount -> %s)\n' "$ref" "$(readlink -f fs/nomount)"
