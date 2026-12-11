#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Apply SukiSU-Nova options on top of the merged kernel configuration.
set -euo pipefail

config=$1
susfs=$2
shift 2

case "$susfs" in
    true|false) ;;
    *) printf 'SUSFS must be true or false\n' >&2; exit 2 ;;
esac

options=(-e KSU -e KALLSYMS -e KALLSYMS_ALL -e KPROBES
         -e SECURITY -e SECURITY_NETWORK -e SECURITY_SELINUX)
required=(CONFIG_KSU=y CONFIG_KALLSYMS=y CONFIG_KALLSYMS_ALL=y CONFIG_KPROBES=y
          CONFIG_SECURITY_SELINUX=y)

if [[ "$susfs" == true ]]; then
    options+=(-e KSU_SUSFS -e KSU_SUSFS_INLINE_HOOK)
    required+=(CONFIG_KSU_SUSFS=y CONFIG_KSU_SUSFS_INLINE_HOOK=y)
else
    options+=(-d KSU_SUSFS -d KSU_SUSFS_INLINE_HOOK -e KSU_TAMPER_SYSCALL_TABLE)
    required+=(CONFIG_KSU_TAMPER_SYSCALL_TABLE=y)
fi

# SukiSU's built-in KPM needs Linux 5.10+ and is compiled out below that.
options+=(-d KPM)

scripts/config --file "$config" "${options[@]}"
"$@" olddefconfig

for setting in "${required[@]}"; do
    if ! grep -Fxq -- "$setting" "$config"; then
        printf 'Missing SukiSU configuration: %s\n' "$setting" >&2
        exit 1
    fi
done
