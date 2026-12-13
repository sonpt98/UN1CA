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
    "08f0a752680200b911000014"
check_hex "legacy surfaceflinger (IQtiComposer)" \
    "$SRC_FW_DIR/system/system/bin/surfaceflinger" \
    "9f8a00712b03005400068052"
check_hex "legacy libstagefright.so (32-bit OneUI9)" \
    "$SRC_FW_DIR/system/system/lib/libstagefright.so" \
    "2cf156ed002847d102205390"
check_hex "legacy libstagefright.so (64-bit OneUI9)" \
    "$SRC_FW_DIR/system/system/lib64/libstagefright.so" \
    "f0f5059440470034e8af40b9"
check_hex "legacy vold (sdFAT time_offset)" \
    "$SRC_FW_DIR/system/system/bin/vold" \
    "2c74696d655f6f66667365743d2564"

# Dump targeted disassembly for the 3 binaries needing rebase (small text outputs!)
if command -v aarch64-linux-gnu-objdump >/dev/null 2>&1; then
    # 3a. audioserver: find VoIP volume force-to-1.0f (mov w?, #0x3f800000; str; b) + VoIP call xrefs
    if [ -f "$SRC_FW_DIR/system/system/bin/audioserver" ]; then
        python3 - "$SRC_FW_DIR/system/system/bin/audioserver" "$DISASM_DIR/audioserver.txt" <<'PYEOF' || true
import re, subprocess, sys
bin_path, out_path = sys.argv[1], sys.argv[2]
dis = subprocess.check_output(["aarch64-linux-gnu-objdump", "-dC", bin_path], text=True, errors="ignore").splitlines()
out = [f"=== audioserver total disasm lines: {len(dis)} ===\n"]

out.append("\n=== 1. ALL mov w?, #0x3f800000 followed within 6 insns by str & branch ===\n")
hits = 0
for i, l in enumerate(dis):
    if "#0x3f800000" in l or "fmov\ts" in l and "#1.00000000" in l:
        win_next = "\n".join(dis[i:min(len(dis), i+8)])
        if "\tstr\t" in win_next and re.search(r"\tb\t", win_next):
            hits += 1
            out.append(f"--- 1.0f+str+b hit {hits} at line {i+1} ---\n")
            out.append("\n".join(dis[max(0, i-25):min(len(dis), i+35)]) + "\n")

out.append(f"\n=== 2. ALL mov w?, #0x3f800000 (summary list) ===\n")
for i, l in enumerate(dis):
    if "#0x3f800000" in l:
        nxt = dis[i+1].strip() if i+1 < len(dis) else ""
        nxt2 = dis[i+2].strip() if i+2 < len(dis) else ""
        out.append(f"L{i+1}: {l.strip()}  ||  {nxt}  ||  {nxt2}\n")

out.append("\n=== 3. ALL bl calls to isInVoipOrCallFwdEnabled / setVoipAospEnabled / setVoiceVolume / isStreamVolumeMute ===\n")
for i, l in enumerate(dis):
    if "\tbl\t" in l and any(k in l for k in ["isInVoipOrCallFwdEnabled", "setVoipAospEnabled", "setVoiceVolume", "isStreamVolumeMute", "getVoiceTxVolume"]):
        out.append(f"--- VoIP/Vol BL at line {i+1}: {l.strip()} ---\n")
        out.append("\n".join(dis[max(0, i-15):min(len(dis), i+40)]) + "\n")

with open(out_path, "w") as f:
    f.writelines(out[:4000])
PYEOF
    fi

    # 3b. surfaceflinger: find exact xrefs to "ro.product.first_api_level" and "IQtiComposer"
    if [ -f "$SRC_FW_DIR/system/system/bin/surfaceflinger" ]; then
        python3 - "$SRC_FW_DIR/system/system/bin/surfaceflinger" "$DISASM_DIR/surfaceflinger.txt" <<'PYEOF' || true
import re, subprocess, sys
bin_path, out_path = sys.argv[1], sys.argv[2]
strings_out = subprocess.check_output(["strings", "-t", "x", bin_path], text=True, errors="ignore")
targets = []
out = ["=== surfaceflinger target strings ===\n"]
for line in strings_out.splitlines():
    if any(k in line.lower() for k in ["first_api_level", "iqticomposer", "qti.composer"]):
        out.append(line + "\n")
        m = re.match(r"\s*([0-9a-fA-F]+)\s+(.*)", line)
        if m:
            targets.append((int(m.group(1), 16), m.group(2)))
# Check ELF load bias (vaddr - file offset for rodata)
ph = subprocess.check_output(["readelf", "-lW", bin_path], text=True, errors="ignore")
out.append("\n=== ELF LOAD segments ===\n" + ph + "\n")
dis = subprocess.check_output(["aarch64-linux-gnu-objdump", "-d", bin_path], text=True, errors="ignore").splitlines()
for addr, text in targets[:8]:
    page = addr & ~0xfff
    off = addr & 0xfff
    out.append(f"\n=== XREFS to 0x{addr:x} (page 0x{page:x}, off 0x{off:x}) {text!r} ===\n")
    page_pat = f" {page:x} "
    off_pat = f"#0x{off:x}"
    hits = 0
    for i, l in enumerate(dis):
        if "adrp" in l and page_pat in l:
            window = "\n".join(dis[i:min(len(dis), i+8)])
            if off_pat in window:
                hits += 1
                out.append(f"--- hit {hits} at line {i+1} ---\n")
                out.append("\n".join(dis[max(0, i-10):min(len(dis), i+55)]) + "\n")
                if hits >= 6:
                    break
with open(out_path, "w") as f:
    f.writelines(out)
PYEOF
    fi

    # 3c. libstagefright.so (64-bit & 32-bit): dump FULL ACodec::setupVideoEncoder & setupHEVCEncoderParameters
    if [ -f "$SRC_FW_DIR/system/system/lib64/libstagefright.so" ]; then
        python3 - "$SRC_FW_DIR/system/system/lib64/libstagefright.so" "$DISASM_DIR/libstagefright_64.txt" <<'PYEOF' || true
import re, subprocess, sys
bin_path, out_path = sys.argv[1], sys.argv[2]
nm = subprocess.check_output(["aarch64-linux-gnu-nm", "-Dn", bin_path], text=True, errors="ignore").splitlines()
syms = []
for l in nm:
    parts = l.split()
    if len(parts) >= 3 and re.match(r"^[0-9a-fA-F]+$", parts[0]) and parts[1] in ("T", "t", "W", "w"):
        syms.append((int(parts[0], 16), parts[2]))

out = ["=== libstagefright 64-bit ACodec::setupVideoEncoder full disasm ===\n"]
for idx, (addr, name) in enumerate(syms):
    if "ACodec17setupVideoEncoder" in name or "ACodec26setupHEVCEncoderParameters" in name:
        end_addr = syms[idx + 1][0] if idx + 1 < len(syms) else addr + 0x2000
        out.append(f"\n=== {name} [0x{addr:x} .. 0x{end_addr:x}] ===\n")
        d = subprocess.check_output([
            "aarch64-linux-gnu-objdump", "-d",
            f"--start-address=0x{addr:x}", f"--stop-address=0x{end_addr:x}", bin_path
        ], text=True, errors="ignore")
        out.append(d + "\n")

with open(out_path, "w") as f:
    f.writelines(out)
PYEOF
    fi
    if [ -f "$SRC_FW_DIR/system/system/lib/libstagefright.so" ]; then
        python3 - "$SRC_FW_DIR/system/system/lib/libstagefright.so" "$DISASM_DIR/libstagefright_32.txt" <<'PYEOF' || true
import re, shutil, subprocess, sys
bin_path, out_path = sys.argv[1], sys.argv[2]
objdump = shutil.which("arm-linux-gnueabi-objdump") or shutil.which("arm-linux-gnueabihf-objdump")
nm_bin = shutil.which("arm-linux-gnueabi-nm") or shutil.which("nm")
nm = subprocess.check_output([nm_bin, "-Dn", bin_path], text=True, errors="ignore").splitlines()
syms = []
for l in nm:
    parts = l.split()
    if len(parts) >= 3 and re.match(r"^[0-9a-fA-F]+$", parts[0]) and parts[1] in ("T", "t", "W", "w"):
        syms.append((int(parts[0], 16) & ~1, parts[2]))

out = [f"=== libstagefright 32-bit (objdump={objdump}) ===\n"]
st = subprocess.check_output(["strings", "-t", "x", bin_path], text=True, errors="ignore")
for l in st.splitlines():
    if any(k in l for k in ["Do not enable feature for HDR10Plus recording", "Set to OMX_VIDEO_HEVCProfileMain10HDR10", "recording-mode"]):
        out.append(l + "\n")

if objdump:
    for idx, (addr, name) in enumerate(syms):
        if "ACodec17setupVideoEncoder" in name or "ACodec26setupHEVCEncoderParameters" in name:
            end_addr = syms[idx + 1][0] if idx + 1 < len(syms) else addr + 0x2000
            out.append(f"\n=== {name} [0x{addr:x} .. 0x{end_addr:x}] ===\n")
            d = subprocess.check_output([
                objdump, "-d", "-M", "force-thumb",
                f"--start-address=0x{addr:x}", f"--stop-address=0x{end_addr:x}", bin_path
            ], text=True, errors="ignore")
            out.append(d + "\n")

with open(out_path, "w") as f:
    f.writelines(out)
PYEOF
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

ORIG_ADD_TO_WORK_DIR="$(declare -f ADD_TO_WORK_DIR)"
eval "${ORIG_ADD_TO_WORK_DIR/ADD_TO_WORK_DIR/_REAL_ADD_TO_WORK_DIR}"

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
        # If libbluetooth_jni.so failed inside temporary APEX unpack, resolve TRUE GOT->PLT VaultKeeperManager calls!
        if [[ "$1" == *"libbluetooth_jni.so" ]] && [ -f "$1" ] && command -v aarch64-linux-gnu-objdump >/dev/null 2>&1; then
            python3 - "$1" "$DISASM_DIR/libbluetooth_jni.txt" <<'PYEOF' || true
import re, subprocess, sys
bin_path, out_path = sys.argv[1], sys.argv[2]
out = ["=== 1. readelf -rW VaultKeeperManager GOT entries ===\n"]
rel = subprocess.check_output(["readelf", "-rW", bin_path], text=True, errors="ignore")
vk_gots = {}
for l in rel.splitlines():
    if "VaultKeeperManager" in l:
        out.append(l + "\n")
        parts = l.split()
        if parts:
            vk_gots[int(parts[0], 16)] = parts[-1]

out.append("\n=== 2. Exact .plt stubs matching VaultKeeperManager GOT ===\n")
plt_dis = subprocess.check_output(["aarch64-linux-gnu-objdump", "-d", "-j", ".plt", bin_path], text=True, errors="ignore").splitlines()
vk_plts = {}
for i, l in enumerate(plt_dis):
    m = re.search(r"^\s*([0-9a-fA-F]+):\s+[0-9a-fA-F]+\s+adrp\s+x16,\s+([0-9a-fA-F]+)", l)
    if m and i + 1 < len(plt_dis):
        stub_addr = int(m.group(1), 16)
        # Check if previous insn at stub_addr-4 is bti c (LLD BTI PLT)
        if i > 0 and "bti" in plt_dis[i-1]:
            mb = re.match(r"^\s*([0-9a-fA-F]+):", plt_dis[i-1])
            if mb:
                stub_addr = int(mb.group(1), 16)
        page = int(m.group(2), 16)
        m2 = re.search(r"ldr\s+x17,\s+\[x16(?:,\s+#(0x[0-9a-fA-F]+|\d+))?\]", plt_dis[i+1])
        if m2:
            off = int(m2.group(1), 0) if m2.group(1) else 0
            got = page + off
            if got in vk_gots:
                adrp_addr = int(m.group(1), 16)
                vk_plts[stub_addr] = vk_gots[got]
                vk_plts[adrp_addr] = vk_gots[got]
                out.append(f"PLT 0x{stub_addr:x} (adrp 0x{adrp_addr:x}) -> GOT 0x{got:x} ({vk_gots[got]})\n")

out.append("\n=== 3. ALL .text calls to TRUE VaultKeeperManager PLT entries ===\n")
dis = subprocess.check_output(["aarch64-linux-gnu-objdump", "-d", "-j", ".text", bin_path], text=True, errors="ignore").splitlines()
plt_hex = {f"{a:x}": name for a, name in vk_plts.items()}
vk_funcs = []
for i, l in enumerate(dis):
    if "\tbl\t" in l or "\tb\t" in l:
        m = re.search(r"\b(?:bl|b)\s+([0-9a-fA-F]+)\b", l)
        if m and m.group(1) in plt_hex:
            sym = plt_hex[m.group(1)]
            out.append(f"\n--- TRUE VK CALL ({sym}) at line {i+1}: {l.strip()} ---\n")
            out.append("\n".join(dis[max(0, i-120):min(len(dis), i+60)]) + "\n")
            # Walk back to function start (paciasp / bti c) so we can also find callers of this wrapper!
            for j in range(i, max(0, i-400), -1):
                if "\tpaciasp" in dis[j]:
                    mf = re.match(r"^\s*([0-9a-fA-F]+):", dis[j])
                    if mf:
                        vk_funcs.append(mf.group(1))
                    break

vk_func_set = set(vk_funcs)
out.append(f"\n=== 3b. Callers of VK wrapper functions {sorted(vk_func_set)} ===\n")
for i, l in enumerate(dis):
    if "\tbl\t" in l or "\tb\t" in l:
        m = re.search(r"\b(?:bl|b)\s+([0-9a-fA-F]+)\b", l)
        if m and m.group(1) in vk_func_set:
            out.append(f"\n--- CALLER of 0x{m.group(1)} at line {i+1}: {l.strip()} ---\n")
            out.append("\n".join(dis[max(0, i-60):min(len(dis), i+40)]) + "\n")

out.append("\n=== 4. VaultKeeper / bt_config strings in rodata ===\n")
st = subprocess.check_output(["strings", "-t", "x", bin_path], text=True, errors="ignore")
for l in st.splitlines():
    if any(k in l.lower() for k in ["vaultkeeper", "vault_keeper", "vk_", "use_vk", "is_vk", "bt_vk", "security.vault", "bt_config.conf"]):
        out.append(l + "\n")

with open(out_path, "w") as f:
    f.writelines(out[:9000])
PYEOF
        fi
        CURRENT_MOD_FAILS=$((CURRENT_MOD_FAILS + 1))
    fi
    return 0
}

ADD_TO_WORK_DIR() {
    if ! _REAL_ADD_TO_WORK_DIR "$@"; then
        echo "[AUDIT_FAIL][ADD_TO_WORK_DIR] $CURRENT_MOD_LABEL :: $1 $2 $3" >> "$FAILURES"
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
    grep -rnE "SM8350|SM8450|SM8550|TABoostController|siop_dm1q|dvfs_policy_default|PerformanceFeature|PerformanceProperties" \
        "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk/" \
        | head -n 150 >> "$SPF_DUMP" || true
fi

# ------------------------------------------------------------------------------
# 6b. Post-Patch Verification: SELinux secilc 30.0, ABI Linker Check, Extra Smali, FUS Check
# ------------------------------------------------------------------------------
log_sum ""
log_sum "[6b/7] Post-Patch SELinux secilc, ABI Check, Extra Smali & FUS Probe"

# (A) Post-patch SELinux compilation check on real $WORK_DIR CILs
WORK_SYS_EXT="$WORK_DIR/system_ext"
[ ! -d "$WORK_SYS_EXT" ] && WORK_SYS_EXT="$WORK_DIR/system/system/system_ext"

if command -v secilc >/dev/null 2>&1; then
    POST_CIL_TMP="$(mktemp -d)"
    # Strip Android 17 (nlmsg ...) xperm & netlink_xperm policycap ONLY from temp copies so Ubuntu 24.04 secilc 3.5 can validate policyvers 30
    grep -vE "\(nlmsg |\(policycap netlink_xperm\)" "$WORK_DIR/system/system/etc/selinux/plat_sepolicy.cil" > "$POST_CIL_TMP/plat_sepolicy.cil" 2>/dev/null || true
    grep -vE "\(nlmsg |\(policycap netlink_xperm\)" "$WORK_SYS_EXT/etc/selinux/system_ext_sepolicy.cil" > "$POST_CIL_TMP/system_ext_sepolicy.cil" 2>/dev/null || true
    grep -vE "\(nlmsg |\(policycap netlink_xperm\)" "$WORK_DIR/product/etc/selinux/product_sepolicy.cil" > "$POST_CIL_TMP/product_sepolicy.cil" 2>/dev/null || true
    POST_INPUTS=()
    for f in \
        "$POST_CIL_TMP/plat_sepolicy.cil" \
        "$WORK_DIR/system/system/etc/selinux/mapping/30.0.cil" \
        "$WORK_DIR/system/system/etc/selinux/mapping/30.0.compat.cil" \
        "$POST_CIL_TMP/system_ext_sepolicy.cil" \
        "$WORK_SYS_EXT/etc/selinux/mapping/30.0.cil" \
        "$WORK_SYS_EXT/etc/selinux/mapping/30.0.compat.cil" \
        "$POST_CIL_TMP/product_sepolicy.cil" \
        "$WORK_DIR/product/etc/selinux/mapping/30.0.cil" \
        "$WORK_DIR/product/etc/selinux/mapping/30.0.compat.cil" \
        "$WORK_DIR/vendor/etc/selinux/plat_pub_versioned.cil" \
        "$WORK_DIR/vendor/etc/selinux/vendor_sepolicy.cil" \
        "$WORK_DIR/odm/etc/selinux/odm_sepolicy.cil"; do
        [ -s "$f" ] && POST_INPUTS+=("$f")
    done
    if secilc -m -M true -G -N -c 30 "${POST_INPUTS[@]}" -o "$POST_CIL_TMP/policy" -f /dev/null \
        > "$SELINUX_DIR/secilc_post_patch.log" 2>&1; then
        log_sum "  [PASS] Post-patch SELinux secilc -c 30 compiled cleanly (0 errors)!"
    else
        log_sum "  [FAIL] Post-patch SELinux secilc -c 30 failed (see selinux_test/secilc_post_patch.log):"
        {
            echo "=== POST_INPUTS ==="
            printf "  %s\n" "${POST_INPUTS[@]}"
            echo "=== product_sepolicy.cil head ==="
            head -n 30 "$WORK_DIR/product/etc/selinux/product_sepolicy.cil" 2>/dev/null || true
        } >> "$SELINUX_DIR/secilc_post_patch.log"
        head -n 30 "$SELINUX_DIR/secilc_post_patch.log" | sed 's/^/    /' | tee -a "$SUMMARY"
        echo "[AUDIT_FAIL][SELINUX_SECILC] post-patch secilc -c 30 failed" >> "$FAILURES"
    fi
    rm -rf "$POST_CIL_TMP"
fi

# (B) Dynamic linker ABI check (DT_NEEDED) + BiometricSetting.apk check
python3 - "$WORK_DIR" "$BUNDLE_DIR/abi_check.txt" <<'PYEOF' || true
import os, re, subprocess, sys, zipfile
work_dir, out_path = sys.argv[1], sys.argv[2]
lib_dirs_64 = [
    "system/system/lib64", "system/system/lib64/bootstrap", "system/system/lib64/vndk-30",
    "system_ext/lib64", "system/system/system_ext/lib64", "product/lib64",
    "vendor/lib64", "vendor/lib64/hw", "odm/lib64",
]
avail64 = set()
for d in lib_dirs_64:
    p = os.path.join(work_dir, d)
    if os.path.isdir(p):
        for fn in os.listdir(p):
            if fn.endswith(".so"):
                avail64.add(fn)
# Also count runtime APEX libs (art, conscrypt, i18n, statsd, neuralnetworks, etc.) as known runtime libs
apex_known = {
    "libc.so", "libm.so", "libdl.so", "libdl_android.so", "liblog.so", "libz.so",
    "libart.so", "libartbase.so", "libsigchain.so", "libnativehelper.so", "libnativebridge.so", "libnativeloader.so",
    "libicu.so", "libicuuc.so", "libicui18n.so", "libandroidicu.so", "libcrypto.so", "libssl.so",
    "libstatspull.so", "libstatssocket.so", "libneuralnetworks.so", "libvndksupport.so",
    "libPlatformProperties.so", "libclang_rt.ubsan_minimal-aarch64-android.so",
}
avail64 |= apex_known

out = ["=== Core System Binary DT_NEEDED ABI Check (64-bit) ===\n"]
check_bins = [
    "system/system/bin/surfaceflinger",
    "system/system/bin/app_process64",
    "system/system/bin/audioserver",
    "system/system/bin/cameraserver",
    "system/system/bin/mediaserver",
    "system/system/bin/vold",
    "system/system/bin/hwservicemanager",
    "system/system/bin/servicemanager",
    "system/system/lib64/libandroid_runtime.so",
    "system/system/lib64/libgui.so",
    "system/system/lib64/libui.so",
    "system/system/lib64/libhwui.so",
    "system/system/lib64/libstagefright.so",
]
missing_total = 0
for rel in check_bins:
    p = os.path.join(work_dir, rel)
    if not os.path.isfile(p):
        out.append(f"[MISSING BIN] {rel}\n")
        continue
    try:
        rd = subprocess.check_output(["readelf", "-dW", p], text=True, errors="ignore")
    except Exception as e:
        out.append(f"[ERR] {rel}: {e}\n")
        continue
    needed = re.findall(r"\(NEEDED\)\s+Shared library: \[([^\]]+)\]", rd)
    miss = [lib for lib in needed if lib not in avail64]
    if miss:
        missing_total += len(miss)
        out.append(f"[MISSING DEPS] {rel}: {miss}\n")
    else:
        out.append(f"[OK] {rel} ({len(needed)} deps)\n")

out.append("\n=== BiometricSetting.apk Inspection ===\n")
bio_apk = os.path.join(work_dir, "system/system/priv-app/BiometricSetting/BiometricSetting.apk")
if os.path.isfile(bio_apk):
    with zipfile.ZipFile(bio_apk) as z:
        so_files = [n for n in z.namelist() if n.endswith(".so")]
        out.append(f"Size: {os.path.getsize(bio_apk)} bytes, native .so files: {so_files}\n")
else:
    out.append("BiometricSetting.apk not found\n")

with open(out_path, "w") as f:
    f.writelines(out)
print(f"ABI check missing_total={missing_total}")
PYEOF
grep -E "^\[MISSING" "$BUNDLE_DIR/abi_check.txt" 2>/dev/null | head -n 20 | sed 's/^/  /' | tee -a "$SUMMARY" || true

# (C) Capture extra smali for the remaining items (miscs, face_v3, SDHMS/dvfs, MotionPhoto)
EXTRA_SMALI="$BUNDLE_DIR/extra_smali"
mkdir -p "$EXTRA_SMALI/miscs" "$EXTRA_SMALI/face_v3" "$EXTRA_SMALI/SDHMS" "$EXTRA_SMALI/MotionPhoto"

if [ -d "$APKTOOL_DIR/system/framework/services.jar" ]; then
    # miscs: RescueParty & vendor mismatch warning
    find "$APKTOOL_DIR/system/framework/services.jar" -type f -name "*RescueParty*.smali" | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/framework/services.jar/}"
        mkdir -p "$EXTRA_SMALI/miscs/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/miscs/$rel"
    done
    grep -rlF "Build fingerprint is not consistent" "$APKTOOL_DIR/system/framework/services.jar" 2>/dev/null | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/framework/services.jar/}"
        mkdir -p "$EXTRA_SMALI/miscs/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/miscs/$rel"
    done
    # Also capture ActivityManagerService$$ExternalSyntheticLambda* referencing showErrorDialog / vendor mismatch
    grep -rlF "android.os.Build" "$APKTOOL_DIR/system/framework/services.jar/smali/com/android/server/am/" 2>/dev/null | head -n 10 | while IFS= read -r f; do
        if grep -qE "isBuildConsistent|1040|vendor|fingerprint" "$f" 2>/dev/null; then
            rel="${f#$APKTOOL_DIR/system/framework/services.jar/}"
            mkdir -p "$EXTRA_SMALI/miscs/$(dirname "$rel")"
            cp -f "$f" "$EXTRA_SMALI/miscs/$rel"
        fi
    done

    # face_v3: check for any remaining references to biometrics/face/V3_0
    grep -rl "biometrics/face/V3_0" "$APKTOOL_DIR/system/framework/services.jar" 2>/dev/null | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/framework/services.jar/}"
        mkdir -p "$EXTRA_SMALI/face_v3/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/face_v3/$rel"
    done
fi

if [ -d "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk" ]; then
    grep -rlE "dvfs_policy_default|siop_dm1q|TABoostControllerSM8350|TABoostControllerSM8450|TABoostControllerSM8550|PerformanceFeature|PerformanceProperties" \
        "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk" 2>/dev/null \
        | head -n 30 | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk/}"
        mkdir -p "$EXTRA_SMALI/SDHMS/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/SDHMS/$rel"
    done
    grep -rlF "Ln5/i0;->q:Z" \
        "$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk" 2>/dev/null \
        | head -n 20 | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/priv-app/SamsungDeviceHealthManagerService/SamsungDeviceHealthManagerService.apk/}"
        mkdir -p "$EXTRA_SMALI/SDHMS_q/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/SDHMS_q/$rel"
    done
fi

if [ -d "$APKTOOL_DIR/system/app/MotionPhoto/MotionPhoto.apk" ]; then
    grep -rl "7f420888" "$APKTOOL_DIR/system/app/MotionPhoto/MotionPhoto.apk" 2>/dev/null | head -n 15 | while IFS= read -r f; do
        rel="${f#$APKTOOL_DIR/system/app/MotionPhoto/MotionPhoto.apk/}"
        mkdir -p "$EXTRA_SMALI/MotionPhoto/$(dirname "$rel")"
        cp -f "$f" "$EXTRA_SMALI/MotionPhoto/$rel"
    done
fi

# (D) Probe Samsung FUS for optical-FOD Snapdragon One UI 9 candidates (optional native SDK 37 BiometricSetting/surfaceflinger)
{
    echo "=== Samsung FUS Optical-FOD Snapdragon Probe ==="
    for mc in "SM-A366B/EUX" "SM-S711U1/XAA" "SM-S7110/TGY"; do
        m="${mc%/*}"; c="${mc#*/}"
        ver="$(curl -fsSL --max-time 10 "https://fota-cloud-dn.ospserver.net/firmware/${c}/${m}/version.xml" 2>/dev/null | grep -oE '<latest[^>]*>[^<]+</latest>' | head -n 1 || echo "unavailable")"
        echo "  $mc -> $ver"
    done
} | tee "$BUNDLE_DIR/fus_probe.txt" | sed 's/^/  /' >> "$SUMMARY" || true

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
