# Add Polarr libs
ADD_TO_WORK_DIR "a73xqxx" "system" "system/etc/public.libraries-polarr.txt" 0 0 644 "u:object_r:system_file:s0"
ADD_TO_WORK_DIR "a73xqxx" "system" "system/lib64/libBestComposition.polarr.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "a73xqxx" "system" "system/lib64/libFeature.polarr.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "a73xqxx" "system" "system/lib64/libPolarrSnap.polarr.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "a73xqxx" "system" "system/lib64/libTracking.polarr.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "a73xqxx" "system" "system/lib64/libYuv.polarr.so" 0 0 644 "u:object_r:system_lib_file:s0"

# Add camera libs
ADD_TO_WORK_DIR "r9qxxx" "system" "system/lib64/libSceneDetector_v1.camera.samsung.so" 0 0 644 "u:object_r:system_lib_file:s0"
EVAL "echo \"libSceneDetector_v1.camera.samsung.so\" >> \"$WORK_DIR/system/system/etc/public.libraries-camera.samsung.txt\""
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libSwIsp_core.camera.samsung.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libhigh_dynamic_range.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libhigh_res.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"
EVAL "echo \"libhigh_res.arcsoft.so\" >> \"$WORK_DIR/system/system/etc/public.libraries-arcsoft.txt\""
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libhumantracking.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libhumantracking_util.camera.samsung.so" 0 0 644 "u:object_r:system_lib_file:s0"
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/liblow_light_hdr.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"
HEX_PATCH "$WORK_DIR/system/system/lib64/libsecimaging_pdk.camera.samsung.so" \
    "000000006400000046000000000000000b00000001000000070000000000000000000000" \
    "000000006400000046000000000000000b00000001000000050000000000000000000000"
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libsuperresolution.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"
EVAL "echo \"libsuperresolution.arcsoft.so\" >> \"$WORK_DIR/system/system/etc/public.libraries-arcsoft.txt\""
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libsuperresolution_wrapper_v2.camera.samsung.so" 0 0 644 "u:object_r:system_lib_file:s0"
EVAL "echo \"libsuperresolution_wrapper_v2.camera.samsung.so\" >> \"$WORK_DIR/system/system/etc/public.libraries-camera.samsung.txt\""
ADD_TO_WORK_DIR "$TARGET_FIRMWARE" "system" "system/lib64/libveengine.arcsoft.so" 0 0 644 "u:object_r:system_lib_file:s0"

LOG "- Patching /vendor/ueventd.rc"
EVAL "cat \"$MODPATH/ueventd.rc.diff\" >> \"$WORK_DIR/vendor/ueventd.rc\""
# Android 17 (One UI 9.0) ueventd only imports /vendor/etc/ueventd.rc (legacy /vendor/ueventd.rc is ignored)
EVAL "cp -f \"$WORK_DIR/vendor/ueventd.rc\" \"$WORK_DIR/vendor/etc/ueventd.rc\""
SET_METADATA "vendor" "etc/ueventd.rc" 0 0 644 "u:object_r:vendor_configs_file:s0"
# Android 17 removed /dev/ion from plat_file_contexts; restore ion_device label for SELinux Enforcing
if ! grep -q '^/dev/ion[[:space:]]' "$WORK_DIR/vendor/etc/selinux/vendor_file_contexts"; then
    EVAL "printf '\n/dev/ion\t\tu:object_r:ion_device:s0\n' >> \"$WORK_DIR/vendor/etc/selinux/vendor_file_contexts\""
fi
# Android 17 bionic/scudo calls mremap(..., MREMAP_MAYMOVE) which old Android 13 seccomp policy blocks with SIGSYS,
# hanging mediaserver and SecSetupWizard video playback
if [ -f "$WORK_DIR/vendor/etc/seccomp_policy/samsung.software.media.c2-base-policy" ]; then
    EVAL "sed -i 's/^mremap: arg3 == 3$/mremap: 1\nfsetxattr: 1\nsetsockopt: 1\nsendmsg: 1\ngetppid: 1\nrecvfrom: 1\nuname: 1/' \"$WORK_DIR/vendor/etc/seccomp_policy/samsung.software.media.c2-base-policy\""
fi

# Force disable ScenarioManager::IsSupported3rdPartyYuvCapture()
# Before: [bne #0xdabb8]
# After: [b #0xdabb8]
HEX_PATCH "$WORK_DIR/vendor/lib/unihal_main@2.1.so" "01280dd1" "01280de0"

# Before: [b.ne 0x5099f4]
# After: [b 0x5099f4]
HEX_PATCH "$WORK_DIR/vendor/lib64/unihal_main@2.1.so" "a101005468e640b9" "0d00001468e640b9"

# Force disable Snaplite in Shot suggestions
# Before: [blt #0x1f890]
# After: [b #0x1f890]
HEX_PATCH "$WORK_DIR/vendor/lib/libshotsuggestion_engines.so" "0ddb" "0de0"

# Before: [b.lt 0x40dedc]
# After: [b 0x40dedc]
HEX_PATCH "$WORK_DIR/vendor/lib64/libshotsuggestion_engines.so" "eb010054" "0f000014"

# One UI 9.0 (90000): mass-flavor SamsungCamera (v16.0.00.74 from r9qxxx) OneUiVersion enum only goes up to V8_0 (80000).
# Fall back to V8_0 instead of throwing IllegalArgumentException("get : argument is invalid - 90000").
if [ -f "$WORK_DIR/system/system/priv-app/SamsungCamera/SamsungCamera.apk" ]; then
    LOG "- Patching SamsungCamera OneUiVersion fallback for One UI 9.0 (90000)"
    DECODE_APK "system" "system/priv-app/SamsungCamera/SamsungCamera.apk"
    SMALI_FILE="$(grep -rl 'get : argument is invalid - ' "$APKTOOL_DIR/system/priv-app/SamsungCamera/SamsungCamera.apk" 2>/dev/null | head -n 1)"
    if [ -n "$SMALI_FILE" ]; then
        ENUM_CLASS="$(head -n 1 "$SMALI_FILE" | awk '{print $NF}')"
        EVAL "python3 -c '
import pathlib, re
p = pathlib.Path(\"$SMALI_FILE\")
s = p.read_text()
cls = \"$ENUM_CLASS\"
pat = r\"new-instance v0, Ljava/lang/IllegalArgumentException;.*?throw v0\"
rep = f\"sget-object v0, {cls}->V8_0:{cls}\\n    return-object v0\"
ns, n = re.subn(pat, rep, s, count=1, flags=re.S)
assert n == 1, f\"OneUiVersion throw pattern not found in {p}\"
p.write_text(ns)
'"
    fi
fi
