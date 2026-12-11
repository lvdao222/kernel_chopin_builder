#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Wire the selected KernelSU-family manager into the kernel tree.
#
# Usage: prepare-ksu.sh {bakasu|sukisu|finasu}
set -euo pipefail

manager=${1:-}
[[ -n "$manager" ]] ||
    { printf 'usage: prepare-ksu.sh bakasu|sukisu|finasu\n' >&2; exit 2; }

cd "$(dirname "$0")/.."

case "$manager" in
    bakasu)
        sh scripts/prepare-bakasu.sh
        ;;
    sukisu)
        bash scripts/prepare-sukisu.sh \
            "${SUKISU_REF:-5a3ec4145059ed2c4f22c70a16a28a616e104c33}"
        ;;
    finasu)
        bash scripts/prepare-finasu.sh "${FINASU_REF:-v2.0.2}"
        ;;
    *)
        printf 'Unsupported KSU manager: %s\n' "$manager" >&2
        exit 2
        ;;
esac

[[ -f drivers/kernelsu/Kconfig ]] ||
    { printf 'KSU: drivers/kernelsu/Kconfig missing after %s setup\n' "$manager" >&2; exit 1; }
grep -q 'kernelsu' drivers/Makefile ||
    { printf 'KSU: drivers/Makefile is not wired\n' >&2; exit 1; }
grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig ||
    { printf 'KSU: drivers/Kconfig is not wired\n' >&2; exit 1; }

printf 'KSU manager %s ready: %s\n' "$manager" \
    "$(git -C drivers/kernelsu rev-parse --short HEAD 2>/dev/null || echo unknown)"
