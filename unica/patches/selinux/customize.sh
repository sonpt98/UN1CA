# UN1CA SELinux entries removal list
# - Append new type entries to the ENTRIES list
# - Add the EXACT type entry, DO NOT just add a common pattern (eg. "fabriccrypto", "fabriccrypto_exec" and NOT just "fabriccrypto")
# - DO NOT add the API version at the end of the entry (eg. "fabriccrypto" and NOT "fabriccrypto_30_0")
# - DO NOT add any parenthesis or statements (eg. "fabriccrypto" and NOT "expanttypeattribute ... (fabriccrypto)")
# - DO NOT add unnecessary types or remove the existing ones unless they aren't necessary anymore for all devices

# One UI 8.0 additions
ENTRIES+="
heatmap_default
heatmap_default_exec
"

DUPLICATES+="
init.svc.vendor.wvkprov_server_hal
"

# One UI 7.0 additions
ENTRIES+="
attiqi_app
attiqi_app_data_file
ker_app
kpp_app
kpp_data_file
"

# One UI 6.1.1 additions
ENTRIES+="
hal_dsms_default
hal_dsms_default_exec
proc_compaction_proactiveness
sbauth
sbauth_exec
"

# One UI 5.1.1 additions
ENTRIES+="
audiomirroring
audiomirroring_exec
audiomirroring_service
fabriccrypto
fabriccrypto_exec
fabriccrypto_data_file
hal_dsms_service
uwb_regulation_skip_prop
"

# [
GET_SYSTEM_EXT()
{
    if $TARGET_OS_BUILD_SYSTEM_EXT_PARTITION; then
        echo "system_ext"
    else
        echo "system/system/system_ext"
    fi
}

CIL_NAME="$(head -n 1 "$WORK_DIR/vendor/etc/selinux/plat_sepolicy_vers.txt")"
PATCHED=false

# Backport missing vendor API mapping (e.g. Android 17 dropped 30.0.cil for API 30 vendors)
if [ ! -f "$WORK_DIR/system/system/etc/selinux/mapping/$CIL_NAME.cil" ]; then
    PATCHED=true
    LOG "- SELinux mapping $CIL_NAME.cil missing in source firmware. Synthesizing backport"

    TARGET_FIRMWARE_PATH="$(cut -d "/" -f 1 -s <<< "$TARGET_FIRMWARE")_$(cut -d "/" -f 2 -s <<< "$TARGET_FIRMWARE")"
    SYSEXT_REL="$(GET_SYSTEM_EXT)"

    python3 - "$WORK_DIR" "$FW_DIR/$TARGET_FIRMWARE_PATH" "$SYSEXT_REL" "$CIL_NAME" << 'PYEOF'
import glob
import os
import re
import sys

work_dir, tgt_fw_dir, sysext_rel, cil_name = sys.argv[1:5]
ver_suffix = "_" + cil_name.replace(".", "_")

plat_map_dir = os.path.join(work_dir, "system/system/etc/selinux/mapping")
sysext_map_dir = os.path.join(work_dir, sysext_rel, "etc/selinux/mapping")
product_map_dir = os.path.join(work_dir, "product/etc/selinux/mapping")

# Find oldest numeric mapping shipped by source (e.g. 31.0.cil on Android 17)
candidates = []
for p in glob.glob(os.path.join(plat_map_dir, "*.cil")):
    bn = os.path.basename(p)
    if ".compat." in bn:
        continue
    m = re.match(r"^(\d+(?:\.\d+)?)\.cil$", bn)
    if m:
        candidates.append((float(m.group(1)), m.group(1)))
if not candidates:
    raise SystemExit(f"ERROR: No base mapping CIL found in {plat_map_dir}")
candidates.sort()
base_ver = candidates[0][1]
base_suffix = "_" + base_ver.replace(".", "_")
print(f"  - Base source mapping: {base_ver} -> target: {cil_name}")

# 1. Collect all versioned *_<ver> typeattributes declared by target vendor
vendor_pub_cil = os.path.join(work_dir, "vendor/etc/selinux/plat_pub_versioned.cil")
vendor_ver_attrs = set()
known_symbols = set()

def scan_decls(path):
    if not os.path.isfile(path):
        return
    with open(path, "r", errors="replace") as f:
        for line in f:
            s = line.strip()
            m = re.match(r"\((?:type|typeattribute)\s+([^\s()]+)\)", s)
            if m:
                known_symbols.add(m.group(1))
            if path == vendor_pub_cil:
                m2 = re.match(r"\(typeattribute\s+([^\s()]+)\)", s)
                if m2 and m2.group(1).endswith(ver_suffix) and not m2.group(1).startswith("base_typeattr_"):
                    vendor_ver_attrs.add(m2.group(1))

for cil_path in [
    os.path.join(work_dir, "system/system/etc/selinux/plat_sepolicy.cil"),
    os.path.join(work_dir, sysext_rel, "etc/selinux/system_ext_sepolicy.cil"),
    os.path.join(work_dir, "product/etc/selinux/product_sepolicy.cil"),
    vendor_pub_cil,
    os.path.join(work_dir, "vendor/etc/selinux/vendor_sepolicy.cil"),
    os.path.join(work_dir, "odm/etc/selinux/odm_sepolicy.cil"),
]:
    scan_decls(cil_path)

print(f"  - Vendor versioned attributes ({ver_suffix}): {len(vendor_ver_attrs)}, known symbols: {len(known_symbols)}")

CIL_OPS = {"and", "or", "not", "xor", "all"}

def parse_mapping_sets(path, suffix):
    sets = {}
    if not path or not os.path.isfile(path):
        return sets
    pat = re.compile(r"^\(typeattributeset\s+([^\s()]+)\s+(.+)\)$")
    with open(path, "r", errors="replace") as f:
        for line in f:
            s = line.strip()
            m = pat.match(s)
            if not m:
                continue
            attr, rhs = m.group(1), m.group(2)
            if suffix and attr.endswith(suffix):
                base = attr[:-len(suffix)]
                sets[base] = rhs.replace(suffix, ver_suffix)
    return sets

def find_tgt_map(rel_candidates):
    for rel in rel_candidates:
        p = os.path.join(tgt_fw_dir, rel)
        if os.path.isfile(p):
            return p
    return None

partitions = [
    (
        "system",
        plat_map_dir,
        os.path.join(plat_map_dir, f"{base_ver}.cil"),
        find_tgt_map([f"system/system/etc/selinux/mapping/{cil_name}.cil"]),
    ),
    (
        "system_ext",
        sysext_map_dir,
        os.path.join(sysext_map_dir, f"{base_ver}.cil"),
        find_tgt_map([
            f"system_ext/etc/selinux/mapping/{cil_name}.cil",
            f"system/system/system_ext/etc/selinux/mapping/{cil_name}.cil",
        ]),
    ),
    (
        "product",
        product_map_dir,
        os.path.join(product_map_dir, f"{base_ver}.cil"),
        find_tgt_map([f"product/etc/selinux/mapping/{cil_name}.cil"]),
    ),
]

mapped_attrs = set()
emitted_types = set()
part_outputs = {}

for name, out_dir, src_base_cil, tgt_cil in partitions:
    src_sets = parse_mapping_sets(src_base_cil, base_suffix)
    tgt_sets = parse_mapping_sets(tgt_cil, ver_suffix)

    merged = {}
    # Prefer source's newer mapping first, then target's API-30 mapping for API-30-only attrs
    for base, rhs in src_sets.items():
        attr = base + ver_suffix
        if attr in vendor_ver_attrs and attr not in mapped_attrs:
            merged[attr] = rhs
    for base, rhs in tgt_sets.items():
        attr = base + ver_suffix
        if attr in vendor_ver_attrs and attr not in mapped_attrs and attr not in merged:
            merged[attr] = rhs

    part_types = []
    part_rules = []
    for attr in sorted(merged):
        rhs = merged[attr]
        tokens = re.findall(r"[A-Za-z0-9_.-]+", rhs)
        for tok in tokens:
            if tok in CIL_OPS or tok in known_symbols or tok in emitted_types:
                continue
            emitted_types.add(tok)
            part_types.append(f"(type {tok})")
        part_rules.append(f"(expandtypeattribute ({attr}) true)")
        part_rules.append(f"(typeattributeset {attr} {rhs})")
        mapped_attrs.add(attr)

    part_outputs[name] = (out_dir, part_types, part_rules)

# Safety net: map any remaining vendor *_30_0 attribute that wasn't in plat/sysext/product maps
remaining = sorted(vendor_ver_attrs - mapped_attrs)
if remaining:
    print(f"  - Adding {len(remaining)} fallback mappings into system_ext/{cil_name}.cil")
    _, sysext_types, sysext_rules = part_outputs["system_ext"]
    for attr in remaining:
        base = attr[:-len(ver_suffix)]
        if base not in known_symbols and base not in emitted_types:
            emitted_types.add(base)
            sysext_types.append(f"(type {base})")
        sysext_rules.append(f"(expandtypeattribute ({attr}) true)")
        sysext_rules.append(f"(typeattributeset {attr} ({base}))")
        mapped_attrs.add(attr)

for name, (out_dir, p_types, p_rules) in part_outputs.items():
    if not os.path.isdir(out_dir):
        continue
    out_cil = os.path.join(out_dir, f"{cil_name}.cil")
    lines = sorted(p_types) + p_rules
    if not lines:
        lines = [";; This file can't be empty"]
    with open(out_cil, "w") as f:
        f.write("\n".join(lines) + "\n")
    print(f"  - Wrote {out_cil} ({len(p_types)} compat types, {len(p_rules)//2} mappings)")

# Synthesize system compat.cil (merge source 31.0.compat.cil + target 30.0.compat.cil safely)
plat_compat_out = os.path.join(plat_map_dir, f"{cil_name}.compat.cil")
src_plat_compat = os.path.join(plat_map_dir, f"{base_ver}.compat.cil")
tgt_plat_compat = find_tgt_map([f"system/system/etc/selinux/mapping/{cil_name}.compat.cil"])

compat_lines = [f";; Synthesized {cil_name}.compat.cil for API {cil_name} vendor compatibility"]
if os.path.isfile(src_plat_compat):
    with open(src_plat_compat, "r", errors="replace") as f:
        for line in f:
            s = line.strip()
            if not s or s.startswith(";"):
                continue
            m = re.match(r"^\(type\s+([^\s()]+)\)$", s)
            if m and (m.group(1) in known_symbols or m.group(1) in emitted_types):
                continue
            if m:
                emitted_types.add(m.group(1))
            compat_lines.append(s.replace(base_suffix, ver_suffix))

if tgt_plat_compat and os.path.isfile(tgt_plat_compat):
    with open(tgt_plat_compat, "r", errors="replace") as f:
        tgt_compat_body = [l.strip() for l in f if l.strip() and not l.strip().startswith(";")]
    # Ensure mlsvendorcompat attribute exists if referenced by target 30.0.compat.cil
    if any("mlsvendorcompat" in l for l in tgt_compat_body) and "mlsvendorcompat" not in known_symbols:
        compat_lines.append("(typeattribute mlsvendorcompat)")
        known_symbols.add("mlsvendorcompat")
    for s in tgt_compat_body:
        m = re.match(r"^\((?:type|typeattribute)\s+([^\s()]+)\)$", s)
        if m and (m.group(1) in known_symbols or m.group(1) in emitted_types):
            continue
        if m:
            known_symbols.add(m.group(1))
        compat_lines.append(s)

with open(plat_compat_out, "w") as f:
    f.write("\n".join(compat_lines) + "\n")
print(f"  - Wrote {plat_compat_out} ({len(compat_lines)} lines)")

# Synthesize system_ext compat.cil
if os.path.isdir(sysext_map_dir):
    sysext_compat_out = os.path.join(sysext_map_dir, f"{cil_name}.compat.cil")
    src_sysext_compat = os.path.join(sysext_map_dir, f"{base_ver}.compat.cil")
    if os.path.isfile(src_sysext_compat):
        with open(src_sysext_compat, "r", errors="replace") as f:
            data = f.read().replace(base_suffix, ver_suffix)
    else:
        data = ";; This file can't be empty\n"
    with open(sysext_compat_out, "w") as f:
        f.write(data)
    print(f"  - Wrote {sysext_compat_out}")
PYEOF

    # Register newly synthesized mapping files in fs_config / file_context
    GET_SELINUX_LABEL()
    {
        local PART="$1"
        local FALLBACK="u:object_r:system_file:s0"
        local FC="$WORK_DIR/configs/file_context-$PART"
        if [ -f "$FC" ]; then
            local FOUND
            FOUND="$(grep -m 1 "etc/selinux/mapping/31\.0\.cil " "$FC" | awk '{print $2}')"
            [ -n "$FOUND" ] && echo "$FOUND" && return 0
        fi
        echo "$FALLBACK"
    }

    PLAT_SELABEL="$(GET_SELINUX_LABEL "system")"
    SET_METADATA "system" "system/etc/selinux/mapping/$CIL_NAME.cil" 0 0 644 "$PLAT_SELABEL"
    SET_METADATA "system" "system/etc/selinux/mapping/$CIL_NAME.compat.cil" 0 0 644 "$PLAT_SELABEL"

    if $TARGET_OS_BUILD_SYSTEM_EXT_PARTITION; then
        SYSEXT_SELABEL="$(GET_SELINUX_LABEL "system_ext")"
        [ -f "$WORK_DIR/system_ext/etc/selinux/mapping/$CIL_NAME.cil" ] && \
            SET_METADATA "system_ext" "etc/selinux/mapping/$CIL_NAME.cil" 0 0 644 "$SYSEXT_SELABEL"
        [ -f "$WORK_DIR/system_ext/etc/selinux/mapping/$CIL_NAME.compat.cil" ] && \
            SET_METADATA "system_ext" "etc/selinux/mapping/$CIL_NAME.compat.cil" 0 0 644 "$SYSEXT_SELABEL"
    else
        [ -f "$WORK_DIR/system/system/system_ext/etc/selinux/mapping/$CIL_NAME.cil" ] && \
            SET_METADATA "system" "system/system_ext/etc/selinux/mapping/$CIL_NAME.cil" 0 0 644 "$PLAT_SELABEL"
        [ -f "$WORK_DIR/system/system/system_ext/etc/selinux/mapping/$CIL_NAME.compat.cil" ] && \
            SET_METADATA "system" "system/system_ext/etc/selinux/mapping/$CIL_NAME.compat.cil" 0 0 644 "$PLAT_SELABEL"
    fi

    if [ -f "$WORK_DIR/product/etc/selinux/mapping/$CIL_NAME.cil" ]; then
        PROD_SELABEL="$(GET_SELINUX_LABEL "product")"
        SET_METADATA "product" "etc/selinux/mapping/$CIL_NAME.cil" 0 0 644 "$PROD_SELABEL"
    fi

    unset TARGET_FIRMWARE_PATH SYSEXT_REL PLAT_SELABEL SYSEXT_SELABEL PROD_SELABEL
    unset -f GET_SELINUX_LABEL
fi

VENDOR_API_LIST="$(find "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/mapping" -type f -printf "%f\n" | \
                    sed '/.compat./d' | sed 's/.cil//' | sed 's/\./_/' | sort)"
# ]

for e in $ENTRIES; do
    if grep -q -F "($e)" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/mapping/$CIL_NAME.cil" || \
         grep -q -F "${e}_${CIL_NAME//./_}" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/mapping/$CIL_NAME.cil"; then
        # the problematic entry is currently present in system_ext, check if we need to remove it
        if ! grep -q -F "(type $e)" "$WORK_DIR/vendor/etc/selinux/plat_pub_versioned.cil"; then
            PATCHED=true
            # the problematic entry is not supported by the target device
            LOG "- \"$e\" SELinux entry not supported. Removing"
            sed -i "/($e)/d" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/mapping/$CIL_NAME.cil"
            for a in $VENDOR_API_LIST; do
                sed -i "/${e}_${a}/d" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/mapping/$CIL_NAME.cil"
            done
            if grep -q "genfscon.*$e" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/system_ext_sepolicy.cil"; then
                sed -i "/genfscon.*$e/d" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/system_ext_sepolicy.cil"
            fi
            if grep -q "genfscon.*$e" "$WORK_DIR/system/system/etc/selinux/plat_sepolicy.cil"; then
                sed -i "/genfscon.*$e/d" "$WORK_DIR/system/system/etc/selinux/plat_sepolicy.cil"
            fi
        fi
    fi
done

for e in $DUPLICATES; do
    if grep -q "^$e.*" "$WORK_DIR/$(GET_SYSTEM_EXT)/etc/selinux/system_ext_property_contexts"; then
        # the problematic entry is currently present in system_ext, check if we need to remove it
        if grep -q "^$e.*" "$WORK_DIR/vendor/etc/selinux/vendor_property_contexts"; then
            PATCHED=true
            # the problematic entry is found in target vendor
            LOG "- \"$e\" SELinux duplicate entry found. Removing"
            sed -i "s/^$e/#SEC_DUPLICATE: $e/g" "$WORK_DIR/vendor/etc/selinux/vendor_property_contexts"
        fi
    fi
done

if ! $PATCHED; then
    LOG "\033[0;33m! Nothing to do\033[0m"
fi

unset ENTRIES DUPLICATES CIL_NAME PATCHED VENDOR_API_LIST
unset -f GET_SYSTEM_EXT
