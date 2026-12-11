#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Apply FinaSU options on top of the merged kernel configuration.
set -euo pipefail

config=$1
susfs=$2
shift 2

case "$susfs" in
    true|false) ;;
    *) printf 'SUSFS must be true or false\n' >&2; exit 2 ;;
esac

options=(-e KSU -e KALLSYMS -e KALLSYMS_ALL -e DEBUG_KERNEL -e KPROBES -e EXT4_FS
         -e SECURITY -e SECURITY_NETWORK -e SECURITY_SELINUX
         -e KSU_HOOK_TRACEPOINT -d KSU_HOOK_SUSFS_INLINE)
required=(CONFIG_KSU=y CONFIG_KALLSYMS_ALL=y CONFIG_DEBUG_KERNEL=y CONFIG_KPROBES=y
          CONFIG_EXT4_FS=y CONFIG_SECURITY_SELINUX=y CONFIG_KSU_HOOK_TRACEPOINT=y)

if [[ "$susfs" == true ]]; then
    options+=(-e KSU_SUSFS -e THREAD_INFO_IN_TASK)
    required+=(CONFIG_KSU_SUSFS=y CONFIG_THREAD_INFO_IN_TASK=y)
else
    options+=(-d KSU_SUSFS)
fi

scripts/config --file "$config" "${options[@]}"
"$@" olddefconfig

for setting in "${required[@]}"; do
    if ! grep -Fxq -- "$setting" "$config"; then
        printf 'Missing FinaSU configuration: %s\n' "$setting" >&2
        exit 1
    fi
done
