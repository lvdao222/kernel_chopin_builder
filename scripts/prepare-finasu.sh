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

# FinaSU's built-in integration expects the Linux 5.7+ SELinux policy API
# (struct selinux_policy, selinux_state.policy_mutex/status_page). This 4.14
# vendor tree still uses the older selinux_ss layout, so refuse early instead
# of producing a kernel whose manager cannot work.
if ! grep -q 'struct selinux_policy' security/selinux/include/security.h 2>/dev/null; then
    printf 'FinaSU %s requires the Linux 5.7+ SELinux policy API; this kernel does not provide it.\n' "$ref" >&2
    printf 'Use manager=stock|bakasu|sukisu on 4.14, or port FinaSU SELinux support first.\n' >&2
    exit 1
fi

# FinaSU targets newer kernels. This 4.14 tree lacks two types/macros the
# driver assumes the kernel provides, so add them only when missing.
if ! grep -q 'syscall_fn_t' arch/arm64/include/asm/syscall.h 2>/dev/null; then
    hook="$dir/kernel/hook/syscall_hook.h"
    if ! grep -q 'defined(__aarch64__)' "$hook"; then
        sed -i '/#include <asm\/syscall.h>/a\
#if defined(__aarch64__)\ntypedef long (*syscall_fn_t)(const struct pt_regs *);\n#endif' "$hook"
    fi
fi
if ! grep -q 'define MODULE_IMPORT_NS' "$dir/kernel/core/init.c"; then
    sed -i '1i #ifndef MODULE_IMPORT_NS\n#define MODULE_IMPORT_NS(ns)\n#endif\n' \
        "$dir/kernel/core/init.c"
fi

# FinaSU's setup uses `ln -sf`, which follows an existing symlink instead of
# replacing it. Drop the previous manager link first so drivers/kernelsu
# really points at this checkout.
if [[ -L drivers/kernelsu ]]; then
    rm -f drivers/kernelsu
fi

FINASU_DIR="$dir" FINASU_KEEP_SOURCE=1 bash "$dir/kernel/setup.sh" --dir "$dir"

printf 'FinaSU %s ready (%s)\n' "$ref" "$(git -C "$dir" rev-parse --short HEAD)"
