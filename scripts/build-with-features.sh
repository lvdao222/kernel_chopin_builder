#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Build a device kernel once, with the requested feature fragments merged
# before the single compile pass.
#
# Usage: build-with-features.sh {chopin|ares} {stock|bakasu|sukisu|finasu} OUTPUT_DIR
#
# INTEGRATIONS: rekernel | kpatch | rekernel+kpatch | "" (none)
# SUSFS: true | false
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
integrations=${INTEGRATIONS:-}
localversion=${LOCALVERSION:-}
# scripts/setlocalversion appends $CONFIG_LOCALVERSION and the inherited
# $LOCALVERSION environment variable, so leaving it set duplicates the
# suffix (e.g. "weak" produces -weakweak). Drop it after reading.
unset LOCALVERSION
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
exec 9> .build.lock
flock 9

unset KBUILD_KSU
root_commit=none
if [[ "$manager" != stock ]]; then
    bash scripts/prepare-ksu.sh "$manager"
    export KBUILD_KSU=1
    root_commit=$(git -C drivers/kernelsu rev-parse HEAD)
fi

mkdir -p "$output"
kmake=(make O="$output" ARCH=arm64 CC=clang LD=ld.lld
       CLANG_TRIPLE=aarch64-linux-gnu- CROSS_COMPILE=aarch64-linux-android-
       CROSS_COMPILE_ARM32=arm-linux-androideabi- CROSS_COMPILE_COMPAT=arm-linux-androideabi-)
if [[ "$manager" == finasu ]]; then
    # FinaSU's preinit runner needs $(objtree)/usr/include and must not be
    # silently skipped.
    kmake+=(KSU_REQUIRE_PREINIT=1)
fi
if [[ -n "${KSU_EXPECTED_SIZE:-}" ]]; then
    kmake+=("KSU_EXPECTED_SIZE=$KSU_EXPECTED_SIZE")
fi
if [[ -n "${KSU_EXPECTED_HASH:-}" ]]; then
    kmake+=("KSU_EXPECTED_HASH=$KSU_EXPECTED_HASH")
fi
"${kmake[@]}" "${device}_defconfig"

# Collect every fragment first, then merge them in a single pass so the
# tree is compiled exactly once no matter how many features are enabled.
fragments=()
if [[ "$droidspaces" == true ]]; then
    fragments+=(arch/arm64/configs/droidspaces.config)
fi
if [[ "$nomount" == true ]]; then
    fragments+=(arch/arm64/configs/nomount.config)
fi
# integrations is a "+"-separated list, so translate it into a comma list
# before glob matching; "rekernel+kpatch" must match both patterns.
# Accept the re_kernel spelling too, so a typo in the workflow input cannot
# silently drop the Re:Kernel patch.
integrations=${integrations//re_kernel/rekernel}
integration_list=",${integrations//+/,},"
case "$integration_list" in
    *,rekernel,*) fragments+=(arch/arm64/configs/rekernel.config) ;;
esac
case "$integration_list" in
    *,kpatch,*) fragments+=(arch/arm64/configs/kpatch.config) ;;
esac

if (( ${#fragments[@]} > 0 )); then
    for fragment in "${fragments[@]}"; do
        [[ -f "$fragment" ]] || { printf 'Missing fragment: %s\n' "$fragment" >&2; exit 1; }
    done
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
    case "$integration_list" in
        *,kpatch,*) ;;
        *) printf 'warning: sukisu without kpatch has no KPM backend on 4.14\n' >&2 ;;
    esac
fi

# Optional custom kernel name. Everything after the numeric version is
# replaced, so 4.14.357-openela-g<hash> becomes 4.14.357<localversion>.
if [[ -n "$localversion" ]]; then
    case "$localversion" in
        -*) lv=$localversion ;;
        *)  lv="-$localversion" ;;
    esac

    # Drop the vendored EXTRAVERSION (e.g. -openela) so it does not sit
    # between the version number and the custom suffix.
    if grep -qE '^EXTRAVERSION[[:space:]]*=' Makefile; then
        sed -i -E 's/^EXTRAVERSION[[:space:]]*=.*/EXTRAVERSION =/' Makefile
        printf 'cleared EXTRAVERSION in Makefile\n'
    fi

    # Stop scripts/setlocalversion from appending -g<sha>.
    scripts/config --file "$output/.config" -d LOCALVERSION_AUTO

    # scripts/config appends to the final line when .config has no trailing
    # newline, silently gluing the option onto the previous entry.
    if [[ -s "$output/.config" ]] && [[ -n "$(tail -c1 "$output/.config")" ]]; then
        printf '\n' >> "$output/.config"
    fi
    scripts/config --file "$output/.config" --set-str LOCALVERSION "$lv"
    "${kmake[@]}" olddefconfig

    if ! grep -Fxq "CONFIG_LOCALVERSION=\"$lv\"" "$output/.config"; then
        printf 'Failed to set CONFIG_LOCALVERSION to %s\n' "$lv" >&2
        exit 1
    fi
    if grep -Fxq 'CONFIG_LOCALVERSION_AUTO=y' "$output/.config"; then
        printf 'CONFIG_LOCALVERSION_AUTO is still enabled; suffix would grow a -g<sha>\n' >&2
        exit 1
    fi
    printf 'kernel name suffix: %s (EXTRAVERSION cleared, LOCALVERSION_AUTO off)\n' "$lv"
fi

# Every requested feature must survive olddefconfig/configure-bakasu, or the
# build would silently produce a kernel without it.
declare -a required=()
if [[ "$droidspaces" == true ]]; then
    while IFS= read -r setting; do
        required+=("$setting")
    done < <(grep '^CONFIG_' arch/arm64/configs/droidspaces.config)
fi
if [[ "$nomount" == true ]]; then
    while IFS= read -r setting; do
        required+=("$setting")
    done < <(grep '^CONFIG_' arch/arm64/configs/nomount.config)
fi
case "$integration_list" in
    *,rekernel,*) required+=(CONFIG_REKERNEL=y CONFIG_CGROUP_FREEZER=y CONFIG_FREEZER=y) ;;
esac
case "$integration_list" in
    *,kpatch,*) required+=(CONFIG_KALLSYMS=y CONFIG_KALLSYMS_ALL=y CONFIG_DEBUG_KERNEL=y) ;;
esac
for setting in "${required[@]}"; do
    if ! grep -Fxq -- "$setting" "$output/.config"; then
        printf 'Missing required kernel configuration: %s\n' "$setting" >&2
        exit 1
    fi
done

jobs=${BUILD_JOBS:-$(nproc)}
# Re:Kernel injects code from a newer kernel line, so the first run will hit
# warnings that this tree treats as errors. Allow opting out of -Werror.
if [[ "${WERROR:-true}" != true ]]; then
    export KCFLAGS="${KCFLAGS:-} -Wno-error"
    printf 'Werror relaxed via KCFLAGS=%s\n' "$KCFLAGS"
fi
if [[ "$manager" == finasu ]]; then
    "${kmake[@]}" headers_install
fi
# Generate SELinux and init headers before compiling the rest of the tree.
"${kmake[@]}" -j"$jobs" security/selinux/ init/
"${kmake[@]}" -j"$jobs" Image.gz-dtb
test -s "$output/arch/arm64/boot/Image.gz-dtb"

kernel_release=$(cat "$output/include/config/kernel.release" 2>/dev/null || echo unknown)
{
    printf 'device=%s\nmanager=%s\nsusfs=%s\nintegrations=%s\nkernel_commit=%s\nroot_commit=%s\ndroidspaces=%s\nnomount=%s\nkernel_release=%s\nlocalversion=%s\n' \
        "$device" "$manager" "$susfs" "$integrations" "$(git rev-parse HEAD)" "$root_commit" "$droidspaces" \
        "$nomount" "$kernel_release" "$localversion"
    grep -E '^CONFIG_(REKERNEL|KALLSYMS|KALLSYMS_ALL|DEBUG_KERNEL|IKCONFIG|FREEZER|CGROUP_FREEZER|KSU|KSU_SUSFS|KSU_SUSFS_INLINE_HOOK|KSU_HOOK_TRACEPOINT|KSU_TAMPER_SYSCALL_TABLE|KPM|THREAD_INFO_IN_TASK|NOMOUNT|KEYS|LOCALVERSION)=' \
        "$output/.config" | sort
} > "$output/build-info.txt"
