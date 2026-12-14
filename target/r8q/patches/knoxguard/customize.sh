DELETE_FROM_WORK_DIR "system" "system/etc/permissions/privapp-permissions-com.samsung.android.kgclient.xml"
DELETE_FROM_WORK_DIR "system" "system/etc/permissions/signature-permissions-com.samsung.android.kgclient.xml"
DELETE_FROM_WORK_DIR "system" "system/etc/sysconfig/preinstalled-packages-com.samsung.android.kgclient.xml"
DELETE_FROM_WORK_DIR "system" "system/priv-app/KnoxGuard"

APPLY_PATCH "system" "system/framework/services.jar" "$MODPATH/0001-Disable-KnoxGuard.patch"
