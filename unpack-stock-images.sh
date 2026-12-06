#!/bin/bash
#
# Unpack the stock OP5911 vendor-side images into a dump tree that
# populate-blobs.sh understands.
#
# Usage:
#   ./unpack-stock-images.sh /path/to/op5911-stock/images [dump_dir]
#
# Expected inputs:
#   vendor.img  odm.img  vendor_dlkm.img  odm_dlkm.img
#
set -euo pipefail

IMAGES=${1:?usage: $0 <images_dir> [dump_dir]}
DUMP=${2:-${PWD}/stock-dump}
TOP=${ANDROID_BUILD_TOP:-$(pwd)}

FSCK_EROFS="${TOP}/out/host/linux-x86/bin/fsck.erofs"
if [ ! -x "${FSCK_EROFS}" ]; then
    FSCK_EROFS="$(command -v fsck.erofs || true)"
fi
if [ -z "${FSCK_EROFS}" ]; then
    echo "fsck.erofs not found; build it with: m fsck.erofs" >&2
    exit 1
fi

for img in vendor odm; do
    [ -f "${IMAGES}/${img}.img" ] || { echo "missing ${IMAGES}/${img}.img" >&2; exit 1; }
    rm -rf "${DUMP}/${img}"
    mkdir -p "${DUMP}/${img}"
    echo "== extracting ${img}.img"
    "${FSCK_EROFS}" --extract="${DUMP}/${img}" "${IMAGES}/${img}.img"
done

if ! command -v debugfs >/dev/null 2>&1; then
    echo "debugfs not found (install e2fsprogs)" >&2
    exit 1
fi

for img in vendor_dlkm odm_dlkm; do
    [ -f "${IMAGES}/${img}.img" ] || { echo "missing ${IMAGES}/${img}.img" >&2; exit 1; }
    rm -rf "${DUMP}/${img}"
    mkdir -p "${DUMP}/${img}"
    echo "== extracting ${img}.img"
    debugfs -R "rdump / ${DUMP}/${img}" "${IMAGES}/${img}.img" >/dev/null 2>&1
done

echo "== done: ${DUMP}"
echo "Now run: vendor/oneplus/op5911/populate-blobs.sh ${DUMP}"
