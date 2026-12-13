#!/usr/bin/env bash
# Collect-all-failures One UI 9 (Android 17) audit & diagnostic runner for Galaxy S20 FE (r8q).
# Must be run AFTER `source buildenv.sh --debug r8q`, `download_fw`, `extract_fw`, and `create_work_dir`.

set -u

if [ -z "${SRC_DIR:-}" ] || [ -z "${WORK_DIR:-}" ] || [ -z "${FW_DIR:-}" ] || [ -z "${OUT_DIR:-}" ]; then
    echo "ERROR: Source UN1CA buildenv first: source buildenv.sh --debug r8q" >&2
    exit 1
fi

INCLUDE_MODS="${AUDIT_INCLUDE_MODS:-false}"
BUNDLE_DIR="$OUT_DIR/audit-bundle"
MOD_LOG_DIR="$BUNDLE_DIR/modules"
mkdir -p "$MOD_LOG_DIR"

SUMMARY="$BUNDLE_DIR/summary.txt"
FAILURES="$BUNDLE_DIR/failures.txt"
RESULTS="$BUNDLE_DIR/module_results.tsv"

: > "$SUMMARY"
: > "$FAILURES"
printf "status\tcategory\tmodule\tfail_count\n" > "$RESULTS"

SOURCE_FW_PATH="$(cut -d "/" -f 1 -s <<< "$SOURCE_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$SOURCE_FIRMWARE")"
TARGET_FW_PATH="$(cut -d "/" -f 1 -s <<< "$TARGET_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$TARGET_FIRMWARE")"
SRC_FW_DIR="$FW_DIR/$SOURCE_FW_PATH"
TGT_FW_DIR="$FW_DIR/$TARGET_FW_PATH"

log_sum() { echo "$*" | tee -a "$SUMMARY"; }

log_sum "========================================================================"
log_sum " UN1CA One UI 9 (Android 17) -> Galaxy S20 FE (r8q) Full Audit Report"
log_sum "========================================================================"
log_sum "Timestamp: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
log_sum "Source FW: $SOURCE_FIRMWARE ($SRC_FW_DIR)"
log_sum "Target FW: $TARGET_FIRMWARE ($TGT_FW_DIR)"
log_sum ""

# ------------------------------------------------------------------------------
# 1. Firmware Metadata & Key Config Snapshots
# ------------------------------------------------------------------------------
log_sum "[1/6] Extracted Firmware Versions"
if [ -f "$SRC_FW_DIR/system/system/build.prop" ]; then
    cp -f "$SRC_FW_DIR/system/system/build.prop" "$BUNDLE_DIR/source_system_build.prop"
    for k in ro.build.version.release ro.build.version.sdk ro.build.version.oneui ro.build.version.incremental ro.product.system.model ro.product.system.device ro.build.PDA; do
        val="$(grep -m1 "^${k}=" "$SRC_FW_DIR/system/system/build.prop" | cut -d= -f2- || true)"
        [ -n "$val" ] && log_sum "  source $k = $val"
    done
else
    log_sum "  [FATAL] Missing $SRC_FW_DIR/system/system/build.prop"
    exit 1
fi

[ -f "$SRC_FW_DIR/system/system/etc/floating_feature.xml" ] && \
    cp -f "$SRC_FW_DIR/system/system/etc/floating_feature.xml" "$BUNDLE_DIR/source_floating_feature.xml"
[ -f "$TGT_FW_DIR/system/system/etc/floating_feature.xml" ] && \
    cp -f "$TGT_FW_DIR/system/system/etc/floating_feature.xml" "$BUNDLE_DIR/target_floating_feature.xml"

TGT_SEPOLICY="$(head -n 1 "$TGT_FW_DIR/vendor/etc/selinux/plat_sepolicy_vers.txt" 2>/dev/null || echo unknown)"
log_sum "  target vendor plat_sepolicy_vers = $TGT_SEPOLICY"
log_sum ""

# ------------------------------------------------------------------------------
# 2. SELinux Mapping & Property Contexts Compatibility
# ------------------------------------------------------------------------------
log_sum "[2/6] SELinux Policy Diff (mapping/${TGT_SEPOLICY}.cil vs target vendor)"
SYS_EXT_DIR="$SRC_FW_DIR/system_ext"
[ ! -d "$SYS_EXT_DIR" ] && SYS_EXT_DIR="$SRC_FW_DIR/system/system/system_ext"

MAPPING_CIL="$SYS_EXT_DIR/etc/selinux/mapping/${TGT_SEPOLICY}.cil"
VENDOR_CIL="$TGT_FW_DIR/vendor/etc/selinux/plat_pub_versioned.cil"

if [ ! -f "$MAPPING_CIL" ]; then
    log_sum "  [CRITICAL] Missing $MAPPING_CIL !"
    ls -1 "$SYS_EXT_DIR/etc/selinux/mapping/" 2>/dev/null | sed 's/^/    /' | tee -a "$SUMMARY" || true
else
    log_sum "  [OK] Found $MAPPING_CIL"
    MISSING_SELINUX="$BUNDLE_DIR/selinux_missing_types.txt"
    comm -23 \
        <({ grep -oE '\(expandtypeattribute \([a-zA-Z0-9_]+_[0-9]+_[0-9]+\)' "$MAPPING_CIL" || true; } \
            | sed -E 's/.*\(([a-zA-Z0-9_]+)_[0-9]+_[0-9]+\)/\1/' | sort -u) \
        <({ grep -oE '\(type [a-zA-Z0-9_]+\)' "$VENDOR_CIL" || true; } \
            | awk '{print $2}' | tr -d ')' | sort -u) > "$MISSING_SELINUX"

    NEW_COUNT=0
    while IFS= read -r t; do
        [ -n "$t" ] || continue
        if ! grep -qw "$t" "$SRC_DIR/unica/patches/selinux/customize.sh"; then
            log_sum "  [NEW MISSING SELINUX TYPE] $t"
            NEW_COUNT=$((NEW_COUNT + 1))
        fi
    done < "$MISSING_SELINUX"
    log_sum "  Total new SELinux types to add to unica/patches/selinux/customize.sh: $NEW_COUNT"

    # Duplicate property contexts check
    SRC_PROP_CTX="$SYS_EXT_DIR/etc/selinux/system_ext_property_contexts"
    TGT_PROP_CTX="$TGT_FW_DIR/vendor/etc/selinux/vendor_property_contexts"
    if [ -f "$SRC_PROP_CTX" ] && [ -f "$TGT_PROP_CTX" ]; then
        DUP_CTX="$BUNDLE_DIR/selinux_dup_property_contexts.txt"
        comm -12 \
            <({ grep -vE '^\s*(#|$)' "$SRC_PROP_CTX" || true; } | awk '{print $1}' | sort -u) \
            <({ grep -vE '^\s*(#|$)' "$TGT_PROP_CTX" || true; } | awk '{print $1}' | sort -u) > "$DUP_CTX"
        if [ -s "$DUP_CTX" ]; then
            log_sum "  Duplicate property_contexts between system_ext and vendor:"
            sed 's/^/    /' "$DUP_CTX" | tee -a "$SUMMARY"
        fi
    fi
fi
log_sum ""

# ------------------------------------------------------------------------------
# 3. System Binary HEX_PATCH Verification
# ------------------------------------------------------------------------------
log_sum "[3/6] System Binary HEX_PATCH Checks"
check_hex() {
    local label="$1"
    local file="$2"
    local pattern="$3"
    if [ ! -f "$file" ]; then
        log_sum "  [MISSING FILE] $label -> ${file//$SRC_FW_DIR/}"
        return
    fi
    if xxd -p -c 0 "$file" | grep -qi "$pattern"; then
        log_sum "  [MATCH]        $label"
    else
        log_sum "  [NEEDS REBASE] $label -> ${file//$SRC_FW_DIR/}"
    fi
}

check_hex "r8q/camera libsecimaging_pdk" \
    "$SRC_FW_DIR/system/system/lib64/libsecimaging_pdk.camera.samsung.so" \
    "000000006400000046000000000000000b00000001000000070000000000000000000000"
check_hex "r8q/voip audioserver" \
    "$SRC_FW_DIR/system/system/bin/audioserver" \
    "08f0a752880300b90d000014"
check_hex "legacy surfaceflinger (IQtiComposer)" \
    "$SRC_FW_DIR/system/system/bin/surfaceflinger" \
    "9f8a00712b03005400068052"
check_hex "legacy libstagefright.so (32-bit v1)" \
    "$SRC_FW_DIR/system/system/lib/libstagefright.so" \
    "ceec002848d1724c0620"
check_hex "legacy libstagefright.so (32-bit v2)" \
    "$SRC_FW_DIR/system/system/lib/libstagefright.so" \
    "aaea002879d1264c0620"
check_hex "legacy libstagefright.so (64-bit v1)" \
    "$SRC_FW_DIR/system/system/lib64/libstagefright.so" \
    "70690594205100347a9a40f9"
check_hex "legacy libstagefright.so (64-bit v2)" \
    "$SRC_FW_DIR/system/system/lib64/libstagefright.so" \
    "864d0594604d00347a9a40f9"
check_hex "legacy vold (sdFAT time_offset)" \
    "$SRC_FW_DIR/system/system/bin/vold" \
    "2c74696d655f6f66667365743d2564"
log_sum ""

# ------------------------------------------------------------------------------
# 4. Super Partition Size & Prebuilt Blob Linker Audit
# ------------------------------------------------------------------------------
log_sum "[4/6] Super Partition Size & r9qxxx Blob Dependency Check"
SRC_SYS_BYTES="$(du -sb "$SRC_FW_DIR/system" "$SRC_FW_DIR/product" "$SYS_EXT_DIR" 2>/dev/null | awk '{s+=$1} END {print s+0}')"
TGT_VND_BYTES="$(du -sb "$TGT_FW_DIR/vendor" "$TGT_FW_DIR/odm" 2>/dev/null | awk '{s+=$1} END {print s+0}')"
log_sum "  Raw uncompressed total: $(((SRC_SYS_BYTES + TGT_VND_BYTES) / 1024 / 1024)) MB (r8q super group max: $((TARGET_QTI_DYNAMIC_PARTITIONS_SIZE / 1024 / 1024)) MB)"

if command -v readelf >/dev/null 2>&1; then
    BLOB_DEPS="$BUNDLE_DIR/r9qxxx_blob_deps.txt"
    : > "$BLOB_DEPS"
    for b in \
        "$SRC_DIR/prebuilts/samsung/r9qxxx/system/lib64/libdk_native_keymaster.so" \
        "$SRC_DIR/prebuilts/samsung/r9qxxx/system/lib64/lib_nativeJni.dk.samsung.so" \
        "$SRC_DIR/prebuilts/samsung/r9qxxx/system/lib64/libSceneDetector_v1.camera.samsung.so" \
        "$SRC_DIR/prebuilts/samsung/r9qxxx/system/bin/remotedisplay"; do
        [ -f "$b" ] || continue
        echo "=== $(basename "$b") ===" >> "$BLOB_DEPS"
        readelf -d "$b" 2>/dev/null | grep NEEDED | while IFS= read -r line; do
            lib="$(echo "$line" | sed -E 's/.*\[(.*)\].*/\1/')"
            if [ -f "$SRC_FW_DIR/system/system/lib64/$lib" ] || [ -f "$SRC_FW_DIR/system/system/lib/$lib" ] || \
               [ -f "$SYS_EXT_DIR/lib64/$lib" ] || [ -f "$SYS_EXT_DIR/lib/$lib" ] || \
               [ -f "$SRC_DIR/prebuilts/samsung/r9qxxx/system/lib64/$lib" ] || [ -f "$SRC_DIR/prebuilts/samsung/r9qxxx/system/lib/$lib" ]; then
                echo "  [OK]      $lib" >> "$BLOB_DEPS"
            else
                echo "  [MISSING] $lib" >> "$BLOB_DEPS"
                log_sum "  [BLOB DEP MISSING] $(basename "$b") needs $lib"
            fi
        done
    done
fi
log_sum ""

# ------------------------------------------------------------------------------
# 5. Collect-All-Failures Module Pass (target/r8q/patches + unica/patches [+ unica/mods])
# ------------------------------------------------------------------------------
log_sum "[5/6] Collect-All-Failures Patch Audit (APKTool + Smali + Unified Diffs)"

# Load UN1CA utils so we can run modules with non-fatal error recording
# shellcheck disable=SC1091
source "$SRC_DIR/scripts/utils/module_utils.sh" || exit 1

CURRENT_MOD_FAILS=0
CURRENT_MOD_LABEL=""

ORIG_APPLY_PATCH="$(declare -f APPLY_PATCH)"
eval "${ORIG_APPLY_PATCH/APPLY_PATCH/_REAL_APPLY_PATCH}"

ORIG_SMALI_PATCH="$(declare -f SMALI_PATCH)"
eval "${ORIG_SMALI_PATCH/SMALI_PATCH/_REAL_SMALI_PATCH}"

ORIG_HEX_PATCH="$(declare -f HEX_PATCH)"
eval "${ORIG_HEX_PATCH/HEX_PATCH/_REAL_HEX_PATCH}"

ABORT() {
    echo "[AUDIT_FAIL][ABORT] $CURRENT_MOD_LABEL :: $*" | tee -a "$FAILURES"
    CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    return 0
}

APPLY_PATCH() {
    if ! _REAL_APPLY_PATCH "$@"; then
        echo "[AUDIT_FAIL][APPLY_PATCH] $CURRENT_MOD_LABEL :: $1 $2 ${3//$SRC_DIR\//}" | tee -a "$FAILURES"
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

SMALI_PATCH() {
    if ! _REAL_SMALI_PATCH "$@"; then
        echo "[AUDIT_FAIL][SMALI_PATCH] $CURRENT_MOD_LABEL :: $1 $2 $3 [$4] ${5:-}" | tee -a "$FAILURES"
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

HEX_PATCH() {
    if ! _REAL_HEX_PATCH "$@"; then
        echo "[AUDIT_FAIL][HEX_PATCH] $CURRENT_MOD_LABEL :: ${1//$WORK_DIR/} $2" | tee -a "$FAILURES"
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

audit_module_dir() {
    local category="$1"
    local root="$2"
    [ -d "$root" ] || return 0

    while IFS= read -r mod_dir; do
        local mod_id
        mod_id="$(basename "$mod_dir")"
        local modpath="$mod_dir"
        [ -d "$modpath/$TARGET_OS_SINGLE_SYSTEM_IMAGE" ] && modpath="$modpath/$TARGET_OS_SINGLE_SYSTEM_IMAGE"
        [ -f "$modpath/module.prop" ] || continue
        [ -f "$modpath/disable" ] && continue

        CURRENT_MOD_FAILS=0
        CURRENT_MOD_LABEL="${category}/${mod_id}"
        local mod_log="$MOD_LOG_DIR/${category//\//_}__${mod_id}.log"

        echo ">>> Auditing $CURRENT_MOD_LABEL ..."
        {
            if ! grep -q "^SKIPUNZIP=1$" "$modpath/customize.sh" 2>/dev/null; then
                [ -d "$modpath/odm" ] && ADD_TO_WORK_DIR "$modpath" "odm" "." 0 0 755 "u:object_r:vendor_file:s0"
                [ -d "$modpath/product" ] && ADD_TO_WORK_DIR "$modpath" "product" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/system" ] && ADD_TO_WORK_DIR "$modpath" "system" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/system_ext" ] && ADD_TO_WORK_DIR "$modpath" "system_ext" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/vendor" ] && ADD_TO_WORK_DIR "$modpath" "vendor" "." 0 2000 755 "u:object_r:vendor_file:s0"
            fi

            # Apply *.prop files
            while IFS= read -r pf; do
                local part
                part="$(basename "$pf" .prop)"
                IS_VALID_PARTITION_NAME "$part" || continue
                while IFS= read -r l; do
                    [[ "$l" == "#"* ]] || [ -z "$l" ] && continue
                    if grep -q -F "=" <<< "$l"; then
                        local k v
                        k="$(cut -d "=" -f 1 -s <<< "$l")"
                        v="$(cut -d "=" -f 2- -s <<< "$l")"
                        if [ -z "$v" ]; then SET_PROP "$part" "$k" --delete; else SET_PROP "$part" "$k" "$v"; fi
                    fi
                done < "$pf"
            done < <(find "$modpath" -maxdepth 1 -type f -name "*.prop")

            if [ -f "$modpath/customize.sh" ]; then
                MODPATH="$modpath"
                # shellcheck disable=SC1090
                source "$modpath/customize.sh" || true
            fi

            if [ -d "$modpath/smali" ]; then
                while IFS= read -r target_apk; do
                    local part file_rel
                    part="$(cut -d "/" -f 1 -s <<< "$target_apk")"
                    file_rel="$target_apk"
                    [[ "$part" != "system" ]] && file_rel="$(cut -d "/" -f 2- -s <<< "$file_rel")"
                    while IFS= read -r p; do
                        APPLY_PATCH "$part" "$file_rel" "$p"
                    done < <(find "$modpath/smali/$target_apk" -type f -name "*.patch" | sort -n)
                done < <(find "$modpath/smali" -type d \( -name "*.apk" -o -name "*.jar" \) | sed "s|$modpath/smali/||")
            fi
        } > "$mod_log" 2>&1

        local status="PASS"
        if [ "$CURRENT_MOD_FAILS" -gt 0 ]; then
            status="FAIL"
        fi
        printf "%s\t%s\t%s\t%d\n" "$status" "$category" "$mod_id" "$CURRENT_MOD_FAILS" >> "$RESULTS"
        log_sum "  [$status] $CURRENT_MOD_LABEL (failures: $CURRENT_MOD_FAILS)"
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort)
}

audit_module_dir "target/r8q/patches" "$SRC_DIR/target/$TARGET_CODENAME/patches"
audit_module_dir "unica/patches" "$SRC_DIR/unica/patches"
if [ "$INCLUDE_MODS" = "true" ]; then
    audit_module_dir "unica/mods" "$SRC_DIR/unica/mods"
fi

# ------------------------------------------------------------------------------
# 6. Extract One UI 9 Ground-Truth SPF Values (ssrm.jar & semwifi-service.jar)
# ------------------------------------------------------------------------------
log_sum ""
log_sum "[6/6] Extracting Ground-Truth One UI 9 SPF Values from Decoded JARs"
SPF_DUMP="$BUNDLE_DIR/oneui9_spf_dump.txt"
: > "$SPF_DUMP"

if [ -f "$APKTOOL_DIR/system/framework/ssrm.jar/smali/com/android/server/ssrm/Feature.smali" ]; then
    echo "=== ssrm.jar Feature.smali ===" >> "$SPF_DUMP"
    grep -nE "DVFS_FILENAME|SSRM_FILENAME|siop_|dvfs_policy" \
        "$APKTOOL_DIR/system/framework/ssrm.jar/smali/com/android/server/ssrm/Feature.smali" >> "$SPF_DUMP" || true
fi

if [ -d "$APKTOOL_DIR/system/framework/semwifi-service.jar" ]; then
    echo "=== semwifi-service.jar SPF flags ===" >> "$SPF_DUMP"
    grep -rnE "SPF_|isMBOSupported|isSupportMobileAp6G|CONFIG_CONNECTION_PERSONALIZATION|getNumOfWifiAnt" \
        "$APKTOOL_DIR/system/framework/semwifi-service.jar/smali/com/samsung/android/server/wifi/" \
        | head -n 120 >> "$SPF_DUMP" || true
fi

if [ -d "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk" ]; then
    echo "=== SamsungDeviceHealthManagerService SM8xxx hits ===" >> "$SPF_DUMP"
    grep -rnE "SM8350|SM8450|SM8550|TABoostController" \
        "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk/" \
        | head -n 80 >> "$SPF_DUMP" || true
fi

TOTAL_FAILS="$(wc -l < "$FAILURES" | tr -d ' ')"
log_sum "========================================================================"
log_sum "Audit complete! Total recorded patch/module failures: $TOTAL_FAILS"
log_sum "Bundle saved at: $BUNDLE_DIR"
log_sum "========================================================================"
exit 0
