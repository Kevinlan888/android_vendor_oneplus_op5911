#!/bin/bash
#
# Populate vendor/oneplus/op5911/proprietary/ directly from a connected phone (adb)
# or from an unpacked firmware dump directory.
#
# Usage:
#   ./populate-blobs.sh                         # Pull from connected phone via adb (default)
#   ./populate-blobs.sh adb                     # Same as above
#   ./populate-blobs.sh <dump_fs_dir> [vr_dir]  # Copy from local unpacked dump
#

set -e

MY_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROP_DIR="${MY_DIR}/proprietary"
PF_FILE="${MY_DIR}/../../../device/oneplus/op5911/proprietary-files.txt"
MODE="${1:-adb}"
VR_DIR="${2:-}"

if [ ! -f "${PF_FILE}" ]; then
    echo "Error: proprietary-files.txt not found at ${PF_FILE}"
    exit 1
fi

read_pf_list() {
    while IFS= read -r line; do
        line="${line%%#*}"
        line="$(echo "${line}" | xargs)"
        [ -z "${line}" ] && continue
        echo "${line}"
    done < "${PF_FILE}"
}

populate_from_adb() {
    if ! command -v adb >/dev/null 2>&1; then
        echo "Error: adb not found in PATH"
        exit 1
    fi

    echo "==> Waiting for adb device..."
    adb wait-for-device

    # Prefer adb root; fall back to su if available; otherwise non-root adb
    SU_PREFIX=""
    if [ "$(adb shell id -u 2>/dev/null | tr -d '\r')" = "0" ]; then
        echo "==> Running with adb root"
    elif adb root >/dev/null 2>&1 && sleep 1 && [ "$(adb shell id -u 2>/dev/null | tr -d '\r')" = "0" ]; then
        echo "==> Enabled adb root"
    elif adb shell "su -c id -u" 2>/dev/null | tr -d '\r' | grep -qx "0"; then
        SU_PREFIX="su -c"
        echo "==> Using su root on device"
    else
        echo "==> Warning: No root on device; unreadable vendor/odm files may be skipped"
    fi

    mkdir -p "${PROP_DIR}"

    # Build temporary list of paths to pull in batches via tar (much faster than 7500+ adb pull calls)
    local tmp_list
    tmp_list="$(mktemp)"
    trap 'rm -f "${tmp_list}"' EXIT
    read_pf_list > "${tmp_list}"
    local total
    total="$(wc -l < "${tmp_list}")"
    echo "==> Pulling ${total} proprietary blobs from phone via adb tar stream..."

    # Stream vendor/ and odm/ files listed in proprietary-files.txt in chunks of 400
    local batch_size=400
    local idx=0
    local chunk_files=()
    while IFS= read -r rel; do
        chunk_files+=("${rel}")
        idx=$((idx + 1))
        if [ "${#chunk_files[@]}" -ge "${batch_size}" ]; then
            echo "  -> Pulling batch (${idx}/${total})..."
            if [ -n "${SU_PREFIX}" ]; then
                adb exec-out "su -c 'tar -chf - -C / ${chunk_files[*]} 2>/dev/null'" | tar -xf - -C "${PROP_DIR}" || true
            else
                adb exec-out "tar -chf - -C / ${chunk_files[*]} 2>/dev/null" | tar -xf - -C "${PROP_DIR}" || true
            fi
            chunk_files=()
        fi
    done < "${tmp_list}"

    if [ "${#chunk_files[@]}" -gt 0 ]; then
        echo "  -> Pulling final batch (${idx}/${total})..."
        if [ -n "${SU_PREFIX}" ]; then
            adb exec-out "su -c 'tar -chf - -C / ${chunk_files[*]} 2>/dev/null'" | tar -xf - -C "${PROP_DIR}" || true
        else
            adb exec-out "tar -chf - -C / ${chunk_files[*]} 2>/dev/null" | tar -xf - -C "${PROP_DIR}" || true
        fi
    fi

    # Fallback check: retry any missing files individually via adb pull
    local missing=0
    local retried=0
    while IFS= read -r rel; do
        if [ ! -f "${PROP_DIR}/${rel}" ]; then
            mkdir -p "$(dirname "${PROP_DIR}/${rel}")"
            if adb pull "/${rel}" "${PROP_DIR}/${rel}" >/dev/null 2>&1; then
                retried=$((retried + 1))
            else
                echo "  [missing] /${rel}"
                missing=$((missing + 1))
            fi
        fi
    done < "${tmp_list}"
    echo "==> Blobs pulled: $((total - missing))/${total} (retried: ${retried}, missing: ${missing})"

    # Pull DLKM kernel modules from device
    pull_km_adb() {
        local name="$1"
        local dev_dir="$2"
        local dst_dir="${PROP_DIR}/kernel_modules/${name}"
        mkdir -p "${dst_dir}"
        echo "==> Pulling kernel modules [${name}] from ${dev_dir}..."
        local cmd="if [ -d ${dev_dir} ]; then cd ${dev_dir} && tar -chf - \$(find . -type f \( -name '*.ko' -o -name 'modules.load' \)) 2>/dev/null; fi"
        if [ -n "${SU_PREFIX}" ]; then
            adb exec-out "su -c '${cmd}'" | tar -xf - -C "${dst_dir}" 2>/dev/null || true
        else
            adb exec-out "${cmd}" | tar -xf - -C "${dst_dir}" 2>/dev/null || true
        fi
        # Flatten any subdirectories inside dst_dir
        find "${dst_dir}" -mindepth 2 -type f \( -name '*.ko' -o -name 'modules.load' \) -exec mv -f {} "${dst_dir}/" \; 2>/dev/null || true
        echo "    -> $(find "${dst_dir}" -maxdepth 1 -name '*.ko' | wc -l) .ko files"
    }

    pull_km_adb "vendor_dlkm" "/vendor_dlkm/lib/modules"
    pull_km_adb "odm_dlkm" "/odm_dlkm/lib/modules"
    pull_km_adb "system_dlkm" "/system_dlkm/lib/modules"

    # Note on vendor_ramdisk modules (not mounted on live system; lives inside vendor_boot partition)
    local vr_dst="${PROP_DIR}/kernel_modules/vendor_ramdisk"
    if [ -n "${VR_DIR}" ] && [ -d "${VR_DIR}/lib/modules" ]; then
        mkdir -p "${vr_dst}"
        find "${VR_DIR}/lib/modules" -type f \( -name '*.ko' -o -name 'modules.load' \) -exec cp -a {} "${vr_dst}/" \;
        echo "==> Copied vendor_ramdisk modules from ${VR_DIR}"
    elif [ "$(find "${vr_dst}" -maxdepth 1 -name '*.ko' 2>/dev/null | wc -l)" -eq 0 ]; then
        echo ""
        echo "Note: vendor_ramdisk kernel modules live inside vendor_boot.img (not mounted on live Android)."
        echo "      If needed, unpack vendor_boot.img from the phone (/dev/block/by-name/vendor_boot_a|b) or OTA"
        echo "      and copy its lib/modules/*.ko + modules.load into:"
        echo "        ${vr_dst}/"
    fi
}

populate_from_dump() {
    local fs_dir="$1"
    echo "==> Copying proprietary blobs from local dump: ${fs_dir}"
    local count=0
    local missing=0
    while IFS= read -r rel; do
        local src="${fs_dir}/${rel}"
        local dst="${PROP_DIR}/${rel}"
        if [ -f "${src}" ]; then
            mkdir -p "$(dirname "${dst}")"
            cp -a "${src}" "${dst}"
            count=$((count + 1))
        else
            echo "  [missing] ${src}"
            missing=$((missing + 1))
        fi
    done < <(read_pf_list)
    echo "==> Blobs copied: ${count}, missing: ${missing}"

    copy_km_local() {
        local name="$1"
        local src_dir="$2"
        local dst_dir="${PROP_DIR}/kernel_modules/${name}"
        if [ -d "${src_dir}" ]; then
            mkdir -p "${dst_dir}"
            find "${src_dir}" -type f \( -name '*.ko' -o -name 'modules.load' \) -exec cp -a {} "${dst_dir}/" \;
            echo "==> Kernel modules [${name}]: $(find "${dst_dir}" -maxdepth 1 -name '*.ko' | wc -l) .ko"
        else
            echo "  [skip] kernel modules dir not found: ${src_dir}"
        fi
    }

    copy_km_local "vendor_dlkm" "${fs_dir}/vendor_dlkm/lib/modules"
    copy_km_local "odm_dlkm" "${fs_dir}/odm_dlkm/lib/modules"
    copy_km_local "system_dlkm" "${fs_dir}/system_dlkm/lib/modules"
    if [ -n "${VR_DIR}" ]; then
        copy_km_local "vendor_ramdisk" "${VR_DIR}/lib/modules"
    fi
}

post_populate_fixups() {
    local fs_dir="${1:-}"
    local dev_dir="${MY_DIR}/../../../device/oneplus/op5911"

    # 1. Extra stock files referenced by device.mk but not in proprietary-files.txt
    if [ -n "${fs_dir}" ] && [ -d "${fs_dir}" ]; then
        if [ -d "${fs_dir}/odm/etc/vintf" ]; then
            mkdir -p "${PROP_DIR}/odm/etc/vintf"
            cp -a "${fs_dir}/odm/etc/vintf/"* "${PROP_DIR}/odm/etc/vintf/"
        fi
        if [ -d "${fs_dir}/vendor/etc/vintf/manifest" ]; then
            mkdir -p "${PROP_DIR}/vendor/etc/vintf/manifest"
            cp -a "${fs_dir}/vendor/etc/vintf/manifest/"*.xml "${PROP_DIR}/vendor/etc/vintf/manifest/"
        fi
        for f in vendor/etc/fstab.emmc vendor/etc/fstab.enableswap; do
            if [ -f "${fs_dir}/${f}" ]; then
                mkdir -p "$(dirname "${PROP_DIR}/${f}")"
                cp -a "${fs_dir}/${f}" "${PROP_DIR}/${f}"
            fi
        done
    fi

    # 2. Overlay device vendor-patch files (audio policy, task_profiles, fingerprint, powerscntbl, etc.)
    if [ -d "${dev_dir}/vendor-patch/files" ]; then
        mkdir -p "${PROP_DIR}/vendor"
        cp -a "${dev_dir}/vendor-patch/files/"* "${PROP_DIR}/vendor/"
    fi

    # 3. Fix stock init .rc and XML files for Android 17 host_init_verifier / xmllint
    python3 - "${PROP_DIR}" << 'PYEOF'
import pathlib, re, sys

root = pathlib.Path(sys.argv[1])

# occe_create.rc: comment out C-style /* ... */ header
p = root / "odm/etc/init/occe_create.rc"
if p.exists():
    out, in_c = [], False
    for l in p.read_text().splitlines(True):
        if l.lstrip().startswith("/*"):
            in_c = True
        if in_c:
            out.append("# " + l if not l.lstrip().startswith("#") else l)
            if "*/" in l:
                in_c = False
        else:
            out.append(l)
    p.write_text("".join(out))

# subsys_daemon.rc: drop non-existent Qualcomm GID vendor_qti_diag
p = root / "odm/etc/init/subsys_daemon.rc"
if p.exists():
    p.write_text(p.read_text().replace(" vendor_qti_diag", ""))

# Comment out unknown vendor.mediatek.* / vendor.oplus.* HIDL interface lines
hidl_rcs = [
    "odm/etc/init/vendor-oplus-hardware-transmessage@1.0-service.rc",
    "odm/etc/init/virtualcameraprovider.rc",
    "vendor/etc/init/atcid.rc",
    "vendor/etc/init/dmc_core.rc",
    "vendor/etc/init/em_hidl_user.rc",
    "vendor/etc/init/loghidlvendorservice.rc",
    "vendor/etc/init/md_monitor.rc",
    "vendor/etc/init/vendor.mediatek.hardware.aee@1.1-service.rc",
    "vendor/etc/init/vendor.mediatek.hardware.keymaster_attestation@1.1-service.rc",
    "vendor/etc/init/vendor.mediatek.hardware.mmagent@1.1-service.rc",
    "vendor/etc/init/vendor.mediatek.hardware.mms@1.6-service.rc",
    "vendor/etc/init/hw/meta_init.rc",
]
for rel in hidl_rcs:
    p = root / rel
    if p.exists():
        keep_running = rel.endswith(("mmagent@1.1-service.rc", "mms@1.6-service.rc"))
        out = []
        for l in p.read_text().splitlines(True):
            if re.match(r"^\s*interface\s+vendor\.(mediatek|oplus)\.", l):
                out.append("# " + l)
            elif keep_running and l.strip() in ("oneshot", "disabled"):
                out.append("# " + l)
            else:
                out.append(l)
        p.write_text("".join(out))

# factory_init.project.rc: comment out stray mkdir after import
p = root / "vendor/etc/init/hw/factory_init.project.rc"
if p.exists():
    p.write_text(re.sub(
        r"^(mkdir /data/misc/sensors 0664 system system)$",
        r"# \1", p.read_text(), flags=re.M
    ))

# factory_init.rc: comment out deprecated/invalid keywords and C-style comments
p = root / "vendor/etc/init/hw/factory_init.rc"
if p.exists():
    out = []
    for l in p.read_text().splitlines(True):
        s = l.strip()
        if s in ("update_linker_config", "load_system_props") or s.startswith("/*#") or s.startswith("powerctl "):
            out.append("# " + l)
        else:
            out.append(l)
    p.write_text("".join(out))

# meta_init.rc: comment out deprecated/invalid keywords and fix $ro.serialno
p = root / "vendor/etc/init/hw/meta_init.rc"
if p.exists():
    out = []
    for l in p.read_text().splitlines(True):
        s = l.strip()
        if s == "load_system_props" or s.startswith("/*#") or s.startswith("//#") or s.startswith('write  /dev/kmsg "init_agintest.rc'):
            out.append("# " + l)
        else:
            out.append(l.replace("$ro.serialno", "${ro.serialno}"))
    p.write_text("".join(out))

# vendor-oplus-hardware-cryptoeng.xml: merge duplicate <permissions> root elements
p = root / "odm/etc/permissions/vendor-oplus-hardware-cryptoeng.xml"
if p.exists():
    p.write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n\n'
        '<permissions>\n'
        '    <library name="vendor-oplus-hardware-cryptoeng-V1.0"\n'
        '          file="/system/system_ext/framework/vendor.oplus.hardware.cryptoeng-V1.0-java.jar"/>\n'
        '    <library name="vendor-oplus-hardware-cryptoeng"\n'
        '          file="/system/system_ext/framework/vendor.oplus.hardware.cryptoeng-V1-java.jar"/>\n'
        '</permissions>\n'
    )
PYEOF
    echo "==> Applied Android 17 blob/init/xml fixups"
}

if [ "${MODE}" = "adb" ]; then
    populate_from_adb
    post_populate_fixups ""
else
    populate_from_dump "${MODE}"
    post_populate_fixups "${MODE}"
fi

echo "==> Done populating ${PROP_DIR}"
