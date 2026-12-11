#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Resolve KSU_EXPECTED_SIZE/HASH for the selected manager.
#
# Usage: resolve-manager-signature.sh {sukisu|finasu} <ref>
# Prints shell assignments for $GITHUB_ENV.
set -euo pipefail

manager=${1:-}
[[ -n "$manager" ]] ||
    { printf 'usage: resolve-manager-signature.sh sukisu|finasu REF\n' >&2; exit 2; }
ref=${2:-}

if [[ -n "${MANAGER_SIGN_SIZE:-}" || -n "${MANAGER_SIGN_HASH:-}" ]]; then
    [[ -n "${MANAGER_SIGN_SIZE:-}" && -n "${MANAGER_SIGN_HASH:-}" ]] ||
        { printf 'manager_sign_size and manager_sign_hash must be set together\n' >&2; exit 2; }
    printf 'KSU_EXPECTED_SIZE=%s\n' "$MANAGER_SIGN_SIZE"
    printf 'KSU_EXPECTED_HASH=%s\n' "$MANAGER_SIGN_HASH"
    exit 0
fi

# SukiSU-Nova's driver defaults already match its official manager APK, so
# only FinaSU needs the release certificate extracted below.
[[ "$manager" == finasu ]] || exit 0
[[ -n "$ref" ]] || { printf 'FinaSU ref is required to resolve its manager signature\n' >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

auth=()
[[ -n "${GH_TOKEN:-}" ]] && auth=(-H "Authorization: Bearer $GH_TOKEN")
curl --fail --silent --show-error --location "${auth[@]}" \
    -H 'User-Agent: kernel-chopin-builder' \
    -o "$tmp/release.json" \
    "https://api.github.com/repos/LyraVoid/FinaSU/releases/tags/$ref" ||
    { printf 'No FinaSU release found for %s; set manager_sign_size/hash explicitly\n' "$ref" >&2; exit 1; }

asset_url=$(python3 - "$tmp/release.json" <<'PY'
import json
import sys

release = json.load(open(sys.argv[1]))
for asset in release.get("assets", []):
    name = asset.get("name", "")
    if name.endswith("-release.apk"):
        print(asset["browser_download_url"])
        break
PY
)
[[ -n "$asset_url" ]] ||
    { printf 'FinaSU release %s has no manager APK asset\n' "$ref" >&2; exit 1; }

curl --fail --silent --show-error --location -o "$tmp/manager.apk" "$asset_url"

python3 - "$tmp/manager.apk" <<'PY'
import hashlib
import struct
import sys


def lp(buf, off):
    size = struct.unpack("<I", buf[off:off + 4])[0]
    return buf[off + 4:off + 4 + size], off + 4 + size


data = open(sys.argv[1], "rb").read()
eocd = data.rfind(b"PK\x05\x06")
if eocd < 0:
    sys.exit("APK: end of central directory not found")
_, _, _, _, _, cd_size, cd_off, _ = struct.unpack("<IHHHHIIH", data[eocd:eocd + 22])
footer = data[cd_off - 24:cd_off]
block_size = struct.unpack("<Q", footer[:8])[0]
if footer[8:] != b"APK Sig Block 42":
    sys.exit("APK: signing block not found")

block = data[cd_off - (block_size + 8):cd_off]
pos = 8
v2 = None
while pos + 12 <= len(block) - 24:
    length = struct.unpack("<Q", block[pos:pos + 8])[0]
    pair_id = struct.unpack("<I", block[pos + 8:pos + 12])[0]
    value = block[pos + 12:pos + 8 + length]
    if pair_id == 0x7109871A:
        v2 = value
        break
    pos += 8 + length
if v2 is None:
    sys.exit("APK: v2 signature block not found")

signers, _ = lp(v2, 0)
signer, _ = lp(signers, 0)
signed_data, _ = lp(signer, 0)
_, off = lp(signed_data, 0)
certs, _ = lp(signed_data, off)
cert, _ = lp(certs, 0)

print("KSU_EXPECTED_SIZE=0x%x" % len(cert))
print("KSU_EXPECTED_HASH=%s" % hashlib.sha256(cert).hexdigest())
PY
