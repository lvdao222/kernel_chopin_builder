#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
set -euo pipefail

if [[ $# != 3 ]]; then
    printf 'Usage: %s {chopin|ares} {stock|bakasu|sukisu|finasu} OUTPUT_DIR\n' "$0" >&2
    exit 2
fi

droidspaces=${DROIDSPACES:-false}
case "$droidspaces" in
    true|false) ;;
    *) printf 'DROIDSPACES must be true or false\n' >&2; exit 2 ;;
esac

nomount=${NOMOUNT:-false}
case "$nomount" in
    true|false) ;;
    *) printf 'NOMOUNT must be true or false\n' >&2; exit 2 ;;
esac

susfs=${SUSFS:-true}
case "$susfs" in
    true|false) ;;
    *) printf 'SUSFS must be true or false\n' >&2; exit 2 ;;
esac

device=$1
manager=$2
output=$(realpath -m "$3")
case "$device" in
    chopin|ares) ;;
    *) printf 'Unsupported device: %s\n' "$device" >&2; exit 2 ;;
esac
case "$manager" in
    stock|bakasu|sukisu|finasu) ;;
    *) printf 'Unsupported KSU manager: %s\n' "$manager" >&2; exit 2 ;;
esac
[[ "$manager" == stock ]] && susfs=false

cd "$(dirname "$0")/.."
# The source tree decides which devices exist. The chopin fork has no
# ares_defconfig, so fail early with a clear message instead of letting make
# pick an unrelated configuration.
if [[ ! -f "arch/arm64/configs/${device}_defconfig" ]]; then
    printf 'Source tree has no %s_defconfig; this source does not support %s\n' \
        "$device" "$device" >&2
    exit 2
fi
# Opt-in builds share the BakaSU checkout under .bakasu.
exec 9> .build.lock
flock 9

unset KBUILD_KSU
bakasu_commit=none
if [[ "$manager" != stock ]]; then
    bash scripts/prepare-ksu.sh "$manager"
    export KBUILD_KSU=1
    bakasu_commit=$(git -C drivers/kernelsu rev-parse HEAD)
fi

mkdir -p "$output"
kmake=(make O="$output" ARCH=arm64 CC=clang LD=ld.lld
       CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-android-
       CROSS_COMPILE_ARM32=arm-linux-androideabi- CROSS_COMPILE_COMPAT=arm-linux-androideabi-)
if [[ "$manager" == finasu ]]; then
    kmake+=(KSU_REQUIRE_PREINIT=1)
fi
if [[ -n "${KSU_EXPECTED_SIZE:-}" ]]; then
    kmake+=("KSU_EXPECTED_SIZE=$KSU_EXPECTED_SIZE")
fi
if [[ -n "${KSU_EXPECTED_HASH:-}" ]]; then
    kmake+=("KSU_EXPECTED_HASH=$KSU_EXPECTED_HASH")
fi
"${kmake[@]}" "${device}_defconfig"
# Merge every requested feature fragment in one pass.
fragments=()
if [[ "$droidspaces" == true ]]; then
    fragments+=(arch/arm64/configs/droidspaces.config)
fi
if [[ "$nomount" == true ]]; then
    fragments+=(arch/arm64/configs/nomount.config)
fi
if (( ${#fragments[@]} > 0 )); then
    scripts/kconfig/merge_config.sh -m -O "$output" "$output/.config" "${fragments[@]}"
    "${kmake[@]}" olddefconfig
fi

if [[ "$manager" == stock ]]; then
    # Sources that vendor BakaSU keep CONFIG_KSU=y in their defconfig, so a
    # stock build has to strip it before compiling.
    if grep -Eq '^CONFIG_KSU(_[A-Z0-9_]+)?=[ym]$' "$output/.config"; then
        scripts/config --file "$output/.config" -d KSU
        "${kmake[@]}" olddefconfig
    fi
    if grep -Eq '^CONFIG_KSU(_[A-Z0-9_]+)?=[ym]$' "$output/.config"; then
        printf 'Stock config unexpectedly enables BakaSU\n' >&2
        exit 1
    fi
else
    case "$manager" in
        bakasu)
            bakasu_mode=bakasu
            [[ "$susfs" == true ]] && bakasu_mode=susfs
            bash scripts/configure-bakasu.sh "$output/.config" "$bakasu_mode" "${kmake[@]}"
            ;;
        sukisu)
            bash scripts/configure-sukisu.sh "$output/.config" "$susfs" "${kmake[@]}"
            ;;
        finasu)
            bash scripts/configure-finasu.sh "$output/.config" "$susfs" "${kmake[@]}"
            ;;
    esac
fi

if [[ "$manager" == sukisu ]]; then
    printf 'note: SukiSU built-in KPM requires Linux 5.10+; CONFIG_KPM stays off on 4.14\n'
fi

for fragment in "${fragments[@]}"; do
    while IFS= read -r setting; do
        if ! grep -Fxq -- "$setting" "$output/.config"; then
            printf 'Missing configuration from %s: %s\n' "$fragment" "$setting" >&2
            exit 1
        fi
    done < <(grep '^CONFIG_' "$fragment")
done

jobs=${BUILD_JOBS:-$(nproc)}
if [[ "$manager" == finasu ]]; then
    "${kmake[@]}" headers_install
fi
# Generate SELinux and init headers before compiling the rest of the tree.
"${kmake[@]}" -j"$jobs" security/selinux/ init/
"${kmake[@]}" -j"$jobs" Image.gz-dtb
test -s "$output/arch/arm64/boot/Image.gz-dtb"
printf 'device=%s\nmanager=%s\nsusfs=%s\nkernel_commit=%s\nroot_commit=%s\ndroidspaces=%s\nnomount=%s\n' \
    "$device" "$manager" "$susfs" "$(git rev-parse HEAD)" "$bakasu_commit" "$droidspaces" "$nomount" \
    > "$output/build-info.txt"
