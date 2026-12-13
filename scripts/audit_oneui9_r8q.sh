#!/usr/bin/env bash
# Collect-all-failures One UI 9 (Android 17) audit & diagnostic runner for Galaxy S20 FE (r8q).
# Must be run AFTER `source buildenv.sh --debug r8q`, `download_fw`, `extract_fw`, and `create_work_dir`.
# NOTE: Do NOT use `set -u` because UN1CA's scripts/utils/log_utils.sh expects unset optional vars like $BOLD.

if [ -z "${SRC_DIR:-}" ] || [ -z "${WORK_DIR:-}" ] || [ -z "${FW_DIR:-}" ] || [ -z "${OUT_DIR:-}" ]; then
    echo "ERROR: Source UN1CA buildenv first: source buildenv.sh --debug r8q" >&2
    exit 1
fi

INCLUDE_MODS="${AUDIT_INCLUDE_MODS:-false}"
BUNDLE_DIR="$OUT_DIR/audit-bundle"
MOD_LOG_DIR="$BUNDLE_DIR/modules"
FAIL_SMALI_DIR="$BUNDLE_DIR/failing_smali"
DISASM_DIR="$BUNDLE_DIR/binary_disasm"
SELINUX_DIR="$BUNDLE_DIR/selinux_test"
mkdir -p "$MOD_LOG_DIR" "$FAIL_SMALI_DIR" "$DISASM_DIR" "$SELINUX_DIR"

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
log_sum "[1/7] Extracted Firmware Versions"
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
# 2. SELinux Mapping & secilc 30.0 Backport Compilation Test
# ------------------------------------------------------------------------------
log_sum "[2/7] SELinux Policy Layout & secilc 30.0 Compilation Test"
SYS_EXT_DIR="$SRC_FW_DIR/system_ext"
[ ! -d "$SYS_EXT_DIR" ] && SYS_EXT_DIR="$SRC_FW_DIR/system/system/system_ext"

{
    echo "=== source system/etc/selinux/mapping ==="
    ls -la "$SRC_FW_DIR/system/system/etc/selinux/mapping/" 2>/dev/null || true
    echo "=== source system_ext/etc/selinux/mapping ==="
    ls -la "$SYS_EXT_DIR/etc/selinux/mapping/" 2>/dev/null || true
    echo "=== source product/etc/selinux/mapping ==="
    ls -la "$SRC_FW_DIR/product/etc/selinux/mapping/" 2>/dev/null || true
    echo "=== target vendor/etc/selinux ==="
    ls -la "$TGT_FW_DIR/vendor/etc/selinux/" 2>/dev/null || true
    echo "=== target system/etc/selinux/mapping ==="
    ls -la "$TGT_FW_DIR/system/system/etc/selinux/mapping/" 2>/dev/null || true
} > "$SELINUX_DIR/selinux_files.txt"

# Copy key CIL files so we can build exact 30.0.cil backport locally if needed
for pair in \
    "$SRC_FW_DIR/system/system/etc/selinux/mapping/31.0.cil:src_plat_31.0.cil" \
    "$SRC_FW_DIR/system/system/etc/selinux/mapping/31.0.compat.cil:src_plat_31.0.compat.cil" \
    "$SYS_EXT_DIR/etc/selinux/mapping/31.0.cil:src_sysext_31.0.cil" \
    "$SYS_EXT_DIR/etc/selinux/mapping/31.0.compat.cil:src_sysext_31.0.compat.cil" \
    "$TGT_FW_DIR/system/system/etc/selinux/mapping/30.0.cil:tgt_plat_30.0.cil" \
    "$TGT_FW_DIR/system/system/etc/selinux/mapping/30.0.compat.cil:tgt_plat_30.0.compat.cil" \
    "$TGT_FW_DIR/vendor/etc/selinux/plat_pub_versioned.cil:tgt_vendor_plat_pub_versioned.cil"; do
    src_p="${pair%%:*}"
    dst_n="${pair##*:}"
    [ -f "$src_p" ] && cp -f "$src_p" "$SELINUX_DIR/$dst_n"
done

# Prototype test: synthesize 30.0.cil from 31.0.cil (renaming _31_0 -> _30_0) + run secilc
if command -v secilc >/dev/null 2>&1; then
    CIL_TEST_DIR="$(mktemp -d)"
    sed 's/_31_0/_30_0/g' "$SRC_FW_DIR/system/system/etc/selinux/mapping/31.0.cil" > "$CIL_TEST_DIR/plat_30.0.cil" 2>/dev/null || true
    sed 's/_31_0/_30_0/g' "$SRC_FW_DIR/system/system/etc/selinux/mapping/31.0.compat.cil" > "$CIL_TEST_DIR/plat_30.0.compat.cil" 2>/dev/null || true
    sed 's/_31_0/_30_0/g' "$SYS_EXT_DIR/etc/selinux/mapping/31.0.cil" > "$CIL_TEST_DIR/sysext_30.0.cil" 2>/dev/null || true
    sed 's/_31_0/_30_0/g' "$SYS_EXT_DIR/etc/selinux/mapping/31.0.compat.cil" > "$CIL_TEST_DIR/sysext_30.0.compat.cil" 2>/dev/null || true

    SECILC_INPUTS=()
    for f in \
        "$SRC_FW_DIR/system/system/etc/selinux/plat_sepolicy.cil" \
        "$CIL_TEST_DIR/plat_30.0.cil" \
        "$CIL_TEST_DIR/plat_30.0.compat.cil" \
        "$SYS_EXT_DIR/etc/selinux/system_ext_sepolicy.cil" \
        "$CIL_TEST_DIR/sysext_30.0.cil" \
        "$CIL_TEST_DIR/sysext_30.0.compat.cil" \
        "$SRC_FW_DIR/product/etc/selinux/product_sepolicy.cil" \
        "$TGT_FW_DIR/vendor/etc/selinux/plat_pub_versioned.cil" \
        "$TGT_FW_DIR/vendor/etc/selinux/vendor_sepolicy.cil" \
        "$TGT_FW_DIR/odm/etc/selinux/odm_sepolicy.cil"; do
        [ -s "$f" ] && SECILC_INPUTS+=("$f")
    done

    if secilc -m -M true -G -N -c 30 "${SECILC_INPUTS[@]}" -o "$CIL_TEST_DIR/policy" -f /dev/null \
        > "$SELINUX_DIR/secilc_test.log" 2>&1; then
        log_sum "  [PASS] secilc compiled prototype 30.0 policy cleanly!"
    else
        log_sum "  [FAIL] secilc reported errors (see selinux_test/secilc_test.log):"
        head -n 30 "$SELINUX_DIR/secilc_test.log" | sed 's/^/    /' | tee -a "$SUMMARY"
    fi

    # Also list types in sysext_30.0.cil missing from vendor plat_pub_versioned.cil, and vice versa
    comm -23 \
        <({ grep -oE '\(expandtypeattribute \([a-zA-Z0-9_]+_30_0\)' "$CIL_TEST_DIR/sysext_30.0.cil" || true; } \
            | sed -E 's/.*\(([a-zA-Z0-9_]+)_30_0\)/\1/' | sort -u) \
        <({ grep -oE '\(type [a-zA-Z0-9_]+\)' "$TGT_FW_DIR/vendor/etc/selinux/plat_pub_versioned.cil" || true; } \
            | awk '{print $2}' | tr -d ')' | sort -u) > "$SELINUX_DIR/sysext_extra_vs_vendor.txt"

    comm -23 \
        <({ grep -oE '[a-zA-Z0-9_]+_30_0' "$TGT_FW_DIR/vendor/etc/selinux/vendor_sepolicy.cil" "$TGT_FW_DIR/vendor/etc/selinux/plat_pub_versioned.cil" 2>/dev/null || true; } \
            | sed 's/_30_0$//' | sort -u) \
        <({ grep -oE '\(typeattribute [a-zA-Z0-9_]+_30_0\)' "$CIL_TEST_DIR/plat_30.0.cil" "$CIL_TEST_DIR/sysext_30.0.cil" 2>/dev/null || true; } \
            | awk '{print $2}' | sed 's/_30_0)$//' | sort -u) > "$SELINUX_DIR/vendor_30_missing_from_31map.txt"

    log_sum "  vendor *_30_0 symbols missing from synthesized 31->30 map: $(wc -l < "$SELINUX_DIR/vendor_30_missing_from_31map.txt" | tr -d ' ')"
    head -n 40 "$SELINUX_DIR/vendor_30_missing_from_31map.txt" | sed 's/^/    /' | tee -a "$SUMMARY"

    rm -rf "$CIL_TEST_DIR"
else
    log_sum "  [WARN] secilc not installed"
fi
log_sum ""

# ------------------------------------------------------------------------------
# 3. System Binary HEX_PATCH Verification + ARM64/ARM32 Disassembly Hints
# ------------------------------------------------------------------------------
log_sum "[3/7] System Binary HEX_PATCH Checks & Disassembly Dumps"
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
check_hex "legacy libstagefright.so (64-bit v1)" \
    "$SRC_FW_DIR/system/system/lib64/libstagefright.so" \
    "70690594205100347a9a40f9"
check_hex "legacy vold (sdFAT time_offset)" \
    "$SRC_FW_DIR/system/system/bin/vold" \
    "2c74696d655f6f66667365743d2564"

# Dump targeted disassembly for the 3 binaries needing rebase (small text outputs!)
if command -v aarch64-linux-gnu-objdump >/dev/null 2>&1; then
    # 3a. audioserver: search for 0x3f80 (1.0f = 0x3f800000, movk/movz w?, #0x3f80, lsl #16 -> a752)
    if [ -f "$SRC_FW_DIR/system/system/bin/audioserver" ]; then
        {
            echo "=== audioserver symbols matching voip/volume/stream ==="
            aarch64-linux-gnu-nm -D -C "$SRC_FW_DIR/system/system/bin/audioserver" 2>/dev/null | grep -iE "voip|volume|audioflinger" | head -n 60 || true
            echo "=== audioserver instructions with 0x3f80 (a752) ==="
            aarch64-linux-gnu-objdump -d "$SRC_FW_DIR/system/system/bin/audioserver" 2>/dev/null \
                | grep -B 4 -A 8 -E "f0a752|3f80" | head -n 200 || true
        } > "$DISASM_DIR/audioserver.txt"
    fi

    # 3b. surfaceflinger: find ro.product.first_api_level / #0x22 (34) compare (cmp w?, #0x22 -> 9f8a0071 / 1f8a0071 etc.)
    if [ -f "$SRC_FW_DIR/system/system/bin/surfaceflinger" ]; then
        {
            echo "=== surfaceflinger strings ==="
            strings -t x "$SRC_FW_DIR/system/system/bin/surfaceflinger" | grep -iE "first_api_level|IQtiComposer|qti.*composer" || true
            echo "=== surfaceflinger cmp #0x22 (34) instructions ==="
            aarch64-linux-gnu-objdump -d "$SRC_FW_DIR/system/system/bin/surfaceflinger" 2>/dev/null \
                | grep -B 6 -A 10 -E "cmp\s+w[0-9]+,\s+#0x22" | head -n 250 || true
        } > "$DISASM_DIR/surfaceflinger.txt"
    fi

    # 3c. libstagefright.so (64-bit): find ACodec / HDR10 / OMXNodeInstance symbols & nearby code
    if [ -f "$SRC_FW_DIR/system/system/lib64/libstagefright.so" ]; then
        {
            echo "=== libstagefright 64-bit relevant dynamic symbols ==="
            aarch64-linux-gnu-nm -D -C "$SRC_FW_DIR/system/system/lib64/libstagefright.so" 2>/dev/null \
                | grep -iE "ACodec::setupVideoEncoder|configureCodec|HDR10|OMXNodeInstance" | head -n 80 || true
            echo "=== libstagefright 64-bit strings matching HDR10 / RECORDING_MODE / HEVC ==="
            strings -t x "$SRC_FW_DIR/system/system/lib64/libstagefright.so" | grep -iE "HDR10|RECORDING_MODE|7f420888|COLOR_Format" | head -n 80 || true
        } > "$DISASM_DIR/libstagefright_64.txt"
    fi
fi
log_sum ""

# ------------------------------------------------------------------------------
# 4. Super Partition Size Check
# ------------------------------------------------------------------------------
log_sum "[4/7] Super Partition Size Estimate"
SRC_SYS_BYTES="$(du -sb "$SRC_FW_DIR/system" "$SRC_FW_DIR/product" "$SYS_EXT_DIR" 2>/dev/null | awk '{s+=$1} END {print s+0}')"
TGT_VND_BYTES="$(du -sb "$TGT_FW_DIR/vendor" "$TGT_FW_DIR/odm" 2>/dev/null | awk '{s+=$1} END {print s+0}')"
log_sum "  Raw uncompressed total: $(((SRC_SYS_BYTES + TGT_VND_BYTES) / 1024 / 1024)) MB (r8q super group max: $((TARGET_QTI_DYNAMIC_PARTITIONS_SIZE / 1024 / 1024)) MB)"
log_sum ""

# ------------------------------------------------------------------------------
# 5. Collect-All-Failures Module Pass (target/r8q/patches + unica/patches [+ unica/mods])
# ------------------------------------------------------------------------------
log_sum "[5/7] Collect-All-Failures Patch Audit (APKTool + Smali + Unified Diffs)"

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

save_failing_smali_from_patch() {
    local part="$1"
    local file="$2"
    local patch_file="$3"
    local apk_root="$APKTOOL_DIR/$part/${file//system\//}"
    [ -d "$apk_root" ] || return 0
    grep -E '^\+\+\+ b/' "$patch_file" | sed 's|^\+\+\+ b/||' | while IFS= read -r rel; do
        if [ -f "$apk_root/$rel" ]; then
            mkdir -p "$FAIL_SMALI_DIR/$part/${file//system\//}/$(dirname "$rel")"
            cp -f "$apk_root/$rel" "$FAIL_SMALI_DIR/$part/${file//system\//}/$rel"
        else
            # Try locating same basename in another smali_classes* dir
            local bn
            bn="$(basename "$rel")"
            find "$apk_root" -type f -name "$bn" 2>/dev/null | head -n 3 | while IFS= read -r found; do
                local rel_found="${found#$apk_root/}"
                mkdir -p "$FAIL_SMALI_DIR/$part/${file//system\//}/$(dirname "$rel_found")"
                cp -f "$found" "$FAIL_SMALI_DIR/$part/${file//system\//}/$rel_found"
            done
        fi
    done
}

save_failing_smali_file() {
    local part="$1"
    local file="$2"
    local smali_rel="$3"
    local apk_root="$APKTOOL_DIR/$part/${file//system\//}"
    [ -d "$apk_root" ] || return 0
    if [ -f "$apk_root/$smali_rel" ]; then
        mkdir -p "$FAIL_SMALI_DIR/$part/${file//system\//}/$(dirname "$smali_rel")"
        cp -f "$apk_root/$smali_rel" "$FAIL_SMALI_DIR/$part/${file//system\//}/$smali_rel"
    else
        local bn
        bn="$(basename "$smali_rel")"
        find "$apk_root" -type f -name "$bn" 2>/dev/null | head -n 3 | while IFS= read -r found; do
            local rel_found="${found#$apk_root/}"
            mkdir -p "$FAIL_SMALI_DIR/$part/${file//system\//}/$(dirname "$rel_found")"
            cp -f "$found" "$FAIL_SMALI_DIR/$part/${file//system\//}/$rel_found"
        done
    fi
}

ABORT() {
    echo "[AUDIT_FAIL][ABORT] $CURRENT_MOD_LABEL :: $*" >> "$FAILURES"
    LOGE "[AUDIT_ABORT] $*"
    CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    return 0
}

APPLY_PATCH() {
    if ! _REAL_APPLY_PATCH "$@"; then
        echo "[AUDIT_FAIL][APPLY_PATCH] $CURRENT_MOD_LABEL :: $1 $2 ${3//$SRC_DIR\//}" >> "$FAILURES"
        save_failing_smali_from_patch "$1" "$2" "$3" || true
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

SMALI_PATCH() {
    if ! _REAL_SMALI_PATCH "$@"; then
        echo "[AUDIT_FAIL][SMALI_PATCH] $CURRENT_MOD_LABEL :: $1 $2 $3 [$4] ${5:-}" >> "$FAILURES"
        save_failing_smali_file "$1" "$2" "$3" || true
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

HEX_PATCH() {
    if ! _REAL_HEX_PATCH "$@"; then
        echo "[AUDIT_FAIL][HEX_PATCH] $CURRENT_MOD_LABEL :: ${1//$WORK_DIR/} $2" >> "$FAILURES"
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

        CURRENT_MOD_LABEL="${category}/${mod_id}"
        local mod_log="$MOD_LOG_DIR/${category//\//_}__${mod_id}.log"

        echo ">>> Auditing $CURRENT_MOD_LABEL ..."
        local mod_rc=0
        (
            set +e
            if ! grep -q "^SKIPUNZIP=1$" "$modpath/customize.sh" 2>/dev/null; then
                [ -d "$modpath/odm" ] && ADD_TO_WORK_DIR "$modpath" "odm" "." 0 0 755 "u:object_r:vendor_file:s0"
                [ -d "$modpath/product" ] && ADD_TO_WORK_DIR "$modpath" "product" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/system" ] && ADD_TO_WORK_DIR "$modpath" "system" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/system_ext" ] && ADD_TO_WORK_DIR "$modpath" "system_ext" "." 0 0 755 "u:object_r:system_file:s0"
                [ -d "$modpath/vendor" ] && ADD_TO_WORK_DIR "$modpath" "vendor" "." 0 2000 755 "u:object_r:vendor_file:s0"
            fi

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
        ) > "$mod_log" 2>&1 || mod_rc=$?

        local mod_fails
        mod_fails="$(grep -cF " $CURRENT_MOD_LABEL ::" "$FAILURES" 2>/dev/null || true)"
        if [ "$mod_rc" -ne 0 ] && [ "${mod_fails:-0}" -eq 0 ]; then
            echo "[AUDIT_FAIL][SUBSHELL_EXIT_$mod_rc] $CURRENT_MOD_LABEL :: exited with $mod_rc" >> "$FAILURES"
            mod_fails=1
        fi

        local status="PASS"
        if [ "${mod_fails:-0}" -gt 0 ]; then
            status="FAIL"
        fi
        printf "%s\t%s\t%s\t%d\n" "$status" "$category" "$mod_id" "${mod_fails:-0}" >> "$RESULTS"
        log_sum "  [$status] $CURRENT_MOD_LABEL (failures: ${mod_fails:-0})"
    done < <(find "$root" -mindepth 1 -maxdepth 1 -type d | LC_ALL=C sort)
}

audit_module_dir "target/r8q/patches" "$SRC_DIR/target/$TARGET_CODENAME/patches"
audit_module_dir "unica/patches" "$SRC_DIR/unica/patches"
if [ "$INCLUDE_MODS" = "true" ]; then
    audit_module_dir "unica/mods" "$SRC_DIR/unica/mods"
fi

# ------------------------------------------------------------------------------
# 6. Extract One UI 9 Ground-Truth SPF Values (ssrm.jar, semwifi-service.jar, SDHMS)
# ------------------------------------------------------------------------------
log_sum ""
log_sum "[6/7] Extracting Ground-Truth One UI 9 SPF Values from Decoded JARs"
SPF_DUMP="$BUNDLE_DIR/oneui9_spf_dump.txt"
: > "$SPF_DUMP"

DECODE_APK "system" "system/framework/ssrm.jar" >/dev/null 2>&1 || true
if [ -f "$APKTOOL_DIR/system/framework/ssrm.jar/smali/com/android/server/ssrm/Feature.smali" ]; then
    echo "=== ssrm.jar Feature.smali ===" >> "$SPF_DUMP"
    grep -nE "DVFS_FILENAME|SSRM_FILENAME|siop_|dvfs_policy" \
        "$APKTOOL_DIR/system/framework/ssrm.jar/smali/com/android/server/ssrm/Feature.smali" >> "$SPF_DUMP" || true
fi

DECODE_APK "system" "system/framework/semwifi-service.jar" >/dev/null 2>&1 || true
if [ -d "$APKTOOL_DIR/system/framework/semwifi-service.jar" ]; then
    echo "=== semwifi-service.jar SPF flags ===" >> "$SPF_DUMP"
    grep -rnE "SPF_|isMBOSupported|isSupportMobileAp6G|CONFIG_CONNECTION_PERSONALIZATION|getNumOfWifiAnt" \
        "$APKTOOL_DIR/system/framework/semwifi-service.jar/smali/com/samsung/android/server/wifi/" \
        | head -n 120 >> "$SPF_DUMP" || true
fi

if [ -d "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk" ]; then
    echo "=== SamsungDeviceHealthManagerService SM8xxx / TABoostController hits ===" >> "$SPF_DUMP"
    grep -rnE "SM8350|SM8450|SM8550|TABoostController" \
        "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk/" \
        | head -n 100 >> "$SPF_DUMP" || true
fi

# ------------------------------------------------------------------------------
# 7. Final Summary
# ------------------------------------------------------------------------------
TOTAL_FAILS="$(wc -l < "$FAILURES" | tr -d ' ')"
log_sum ""
log_sum "[7/7] Audit Summary"
log_sum "  Total recorded patch/module failures: $TOTAL_FAILS"
log_sum "  Failing smali files captured: $(find "$FAIL_SMALI_DIR" -type f | wc -l | tr -d ' ')"
log_sum "  Bundle saved at: $BUNDLE_DIR"
log_sum "========================================================================"
exit 0
