#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Kali NetHunter Unified Module Installer for OnePlus 8 (instantnoodle) — LineageOS 24.0 (Android 17)
# Fully compatible with: Official KernelSU v3+, SukiSU Nova v3+, BakaSU, KernelSU-Next v3+, APatch, Magisk

SKIPUNZIP=1

NHSYS="/data/local/nhsystem"
FW_DATA="$NHSYS/firmware"
CHROOT_DIR="$NHSYS/kali-arm64"

ui_print "########################################################"
ui_print "##  Kali NetHunter — OnePlus 8 (NonGKI 4.19 / OP8)    ##"
ui_print "##  BakaSU | FinaSU | SukiSU | KSU | APatch | Magisk  ##"
ui_print "########################################################"

# ---- 1. Architecture & Device Check ----
ARCH_ABI=$(getprop ro.product.cpu.abi 2>/dev/null)
case "$ARCH_ABI" in
    arm64*|aarch64*) ;;
    *)
        abort "! Unsupported CPU ABI: ${ARCH_ABI:-unknown} (arm64-v8a required)"
        ;;
esac

DEVICE=$(getprop ro.product.device 2>/dev/null)
SDK=$(getprop ro.build.version.sdk 2>/dev/null)
KVER=$(uname -r 2>/dev/null)
ui_print "- Device : ${DEVICE:-unknown} (SDK ${SDK:-?})"
ui_print "- Kernel : ${KVER:-unknown}"

case "$DEVICE" in
    instantnoodle|instantnoodlep|instantnoodlev|OnePlus8|OnePlus8Pro|OnePlus8T|kebab|kebabt|kona)
        ui_print "- Verified OnePlus SM8250 platform"
        ;;
    *)
        ui_print "! Warning: Device '$DEVICE' is not OnePlus 8/SM8250; proceeding with generic arm64 setup"
        ;;
esac

# ---- 2. Detect Root Solution & KernelSU Metamodule ----
ROOT_TYPE="Unknown"
HAS_METAMODULE=0
if [ "${KSU:-false}" = "true" ] || [ -n "${KSU_VER:-}" ] || [ -x /data/adb/ksud ]; then
    ROOT_TYPE="KernelSU (${KSU_VER:-unknown} / ${KSU_VER_CODE:-?})"
    if pm path com.sukisu.nova >/dev/null 2>&1 || pm path com.shirkneko.sukisu >/dev/null 2>&1; then
        ROOT_TYPE="SukiSU Nova (${KSU_VER:-unknown})"
    elif pm path io.github.baka_su.bakasu >/dev/null 2>&1; then
        ROOT_TYPE="BakaSU (${KSU_VER:-unknown})"
    elif pm path com.lyravoid.finasu >/dev/null 2>&1 || pm path io.github.lyravoid.finasu >/dev/null 2>&1; then
        ROOT_TYPE="FinaSU (${KSU_VER:-unknown})"
    elif pm path com.rifsxd.ksunext >/dev/null 2>&1; then
        ROOT_TYPE="KernelSU-Next (${KSU_VER:-unknown})"
    fi
    if [ -L /data/adb/metamodule ] || [ -d /data/adb/metamodule ]; then
        HAS_METAMODULE=1
    fi
elif [ "${APATCH:-false}" = "true" ]; then
    ROOT_TYPE="APatch (${APATCH_VER:-unknown})"
elif [ -n "${MAGISK_VER_CODE:-}" ]; then
    ROOT_TYPE="Magisk (${MAGISK_VER:-unknown})"
fi
ui_print "- Root   : $ROOT_TYPE"

if [ "${KSU:-false}" = "true" ] || [ -n "${KSU_VER:-}" ]; then
    if [ "$HAS_METAMODULE" -eq 1 ]; then
        ui_print "- Metamodule detected: baking /system overlay at install time"
    else
        ui_print "! Notice: No KernelSU Metamodule detected (/data/adb/metamodule)."
        ui_print "  Install meta-overlayfs or mountify for /system overlay mounting."
        ui_print "  Firmware fallback (/data/local/nhsystem/firmware) will still work."
    fi
fi

# ---- 3. Extract Module Payload (excluding huge optional kalifs tarball) ----
ui_print "- Extracting module payload..."
unzip -o "$ZIPFILE" -x 'META-INF/*' 'customize.sh' 'kalifs-*' 'kali-nethunter-rootfs-*' 'data/app/*' -d "$MODPATH" >&2 \
    || abort "! Failed to extract module payload"

# ---- 4. Handle /system/xbin vs /system/bin on LineageOS 24.0 ----
# Android 14-17 LineageOS may lack /system/xbin; ensure busybox_nh & hid-keyboard are reachable in BOTH or /system/bin.
TARGET_BIN="$MODPATH/system/bin"
TARGET_XBIN="$MODPATH/system/xbin"
mkdir -p "$TARGET_BIN"

if [ ! -d /system/xbin ]; then
    ui_print "- /system/xbin absent on ROM: migrating xbin tools to /system/bin"
    if [ -d "$TARGET_XBIN" ]; then
        cp -af "$TARGET_XBIN"/. "$TARGET_BIN/"
        rm -rf "$TARGET_XBIN"
    fi
    BB_DIR="$TARGET_BIN"
else
    BB_DIR="$TARGET_XBIN"
fi

# ---- 5. Bake BusyBox_NH & Relative Symlinks AT INSTALL TIME (Metamodule Safe) ----
BB_BIN=""
for f in "$BB_DIR"/busybox_nh-*; do
    [ -f "$f" ] && BB_BIN="$f"
done

if [ -z "$BB_BIN" ] && [ -x /data/adb/ksu/bin/busybox ]; then
    cp -f /data/adb/ksu/bin/busybox "$BB_DIR/busybox_nh-ksu"
    BB_BIN="$BB_DIR/busybox_nh-ksu"
fi

if [ -n "$BB_BIN" ]; then
    chmod 0755 "$BB_BIN"
    BB_BASE="$(basename "$BB_BIN")"
    ui_print "- Configuring NetHunter BusyBox: $BB_BASE"
    (
        cd "$BB_DIR" || exit 1
        ln -sf "$BB_BASE" busybox_nh
        # Create non-shadowing applets only if not already provided by /system/bin (protects Android toybox)
        if [ "$BB_DIR" = "$TARGET_XBIN" ]; then
            [ -e busybox ] || ln -sf busybox_nh busybox
        fi
    )
    # Also expose busybox_nh in /system/bin if installed in /system/xbin so PATH always resolves it
    if [ "$BB_DIR" = "$TARGET_XBIN" ] && [ ! -e "$TARGET_BIN/busybox_nh" ]; then
        ln -sf "../xbin/busybox_nh" "$TARGET_BIN/busybox_nh"
    fi
else
    ui_print "! Warning: busybox_nh binary not found"
fi

# Create relative bootkali* symlinks AT INSTALL TIME (toybox unzip does not preserve ZIP symlinks,
# and metamodules snapshot $MODPATH/system immediately after customize.sh returns)
if [ -f "$TARGET_BIN/bootkali-wrapper" ]; then
    chmod 0755 "$TARGET_BIN/bootkali-wrapper"
    (
        cd "$TARGET_BIN" || exit 1
        for cmd in bootkali bootkali_init bootkali_login bootkali_bash killkali; do
            ln -sf bootkali-wrapper "$cmd"
        done
    )
fi

# ---- 6. Stage External Wireless / BT / SDR Firmware ----
# Stage in BOTH module overlay (/system/etc/firmware + /system/vendor/firmware) AND /data/local/nhsystem/firmware
# so kernel firmware_loader finds firmware even without a KernelSU Metamodule on read-only EROFS /vendor!
ui_print "- Staging external Wi-Fi, Bluetooth & SDR firmware..."
mkdir -p "$FW_DATA" "$MODPATH/system/etc/firmware" "$MODPATH/system/vendor/firmware"
if [ -d "$MODPATH/firmware" ]; then
    cp -af "$MODPATH/firmware"/. "$FW_DATA/"
    cp -af "$MODPATH/firmware"/. "$MODPATH/system/etc/firmware/"
    cp -af "$MODPATH/firmware"/. "$MODPATH/system/vendor/firmware/"
    rm -rf "$MODPATH/firmware"
fi
chmod -R 0644 "$FW_DATA" 2>/dev/null || true
find "$FW_DATA" -type d -exec chmod 0755 {} + 2>/dev/null || true
chcon -R u:object_r:vendor_firmware_file:s0 "$FW_DATA" 2>/dev/null || true

# ---- 7. Optional Kali Chroot Extraction (if bundled in ZIP or placed in /sdcard/Download) ----
KALIFS_ENTRY=$(unzip -Z1 "$ZIPFILE" 2>/dev/null | grep -E '^(kalifs-|kali-nethunter-rootfs-).*\.tar\.xz$' | head -n 1 || true)
if [ -n "$KALIFS_ENTRY" ]; then
    ui_print "- Found bundled Kali rootfs: $KALIFS_ENTRY"
    mkdir -p "$NHSYS"
    if [ -d "$CHROOT_DIR" ]; then
        ui_print "  * Existing chroot at $CHROOT_DIR detected — preserving it"
    else
        ui_print "  * Extracting Kali rootfs to $NHSYS (this may take several minutes)..."
        if unzip -p "$ZIPFILE" "$KALIFS_ENTRY" | tar -xJf - -C "$NHSYS"; then
            # Normalize extracted directory name to kali-arm64
            for d in "$NHSYS"/kali-*; do
                if [ -d "$d" ] && [ "$d" != "$CHROOT_DIR" ] && [ ! -d "$CHROOT_DIR" ]; then
                    mv "$d" "$CHROOT_DIR"
                    break
                fi
            done
            ln -sfn "$CHROOT_DIR" "$NHSYS/kalifs"
            ui_print "  * Kali chroot extracted successfully"
        else
            ui_print "! Warning: Rootfs extraction failed; you can import it later inside NetHunter App"
        fi
    fi
else
    mkdir -p "$NHSYS"
    ui_print "- No bundled kalifs tarball (slim module mode). Import Kali arm64 rootfs in NetHunter App -> Kali Chroot Manager."
fi

# ---- 8. Install Bundled NetHunter APKs (if present in ZIP) ----
APK_LIST=$(unzip -Z1 "$ZIPFILE" 2>/dev/null | grep '^data/app/.*\.apk$' || true)
if [ -n "$APK_LIST" ] && pm path android >/dev/null 2>&1; then
    ui_print "- Installing bundled NetHunter APKs..."
    APK_TMP="$TMPDIR/nh_apks"
    mkdir -p "$APK_TMP"
    unzip -qo "$ZIPFILE" 'data/app/*.apk' -d "$APK_TMP" 2>/dev/null || true
    for apk in "$APK_TMP"/data/app/*.apk; do
        [ -f "$apk" ] || continue
        apk_name="$(basename "$apk")"
        ui_print "  * Installing $apk_name"
        pm install -r -g "$apk" >/dev/null 2>&1 || pm install -r "$apk" >/dev/null 2>&1 || \
            ui_print "  ! Could not auto-install $apk_name (disable Play Protect or install manually)"
    done
    rm -rf "$APK_TMP"
fi

# ---- 9. Grant Android 17 (LineageOS 24.0) Runtime & All-Files Permissions ----
if pm list packages 2>/dev/null | grep -q '^package:com.offsec.nethunter$'; then
    ui_print "- Granting Android 17 permissions for NetHunter..."
    for perm in ACCESS_COARSE_LOCATION ACCESS_FINE_LOCATION ACCESS_BACKGROUND_LOCATION \
                READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE \
                BLUETOOTH_CONNECT BLUETOOTH_SCAN POST_NOTIFICATIONS; do
        pm grant --user 0 com.offsec.nethunter "android.permission.$perm" >/dev/null 2>&1 || true
    done
    appops set --uid com.offsec.nethunter MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || \
        appops set com.offsec.nethunter MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
fi

# ---- 10. Permissions & SELinux Contexts ----
ui_print "- Setting permissions and SELinux contexts..."
set_perm_recursive "$MODPATH" 0 0 0755 0644
[ -d "$MODPATH/system/bin" ] && set_perm_recursive "$MODPATH/system/bin" 0 2000 0755 0755
[ -d "$MODPATH/system/xbin" ] && set_perm_recursive "$MODPATH/system/xbin" 0 2000 0755 0755
[ -d "$MODPATH/system/etc/firmware" ] && set_perm_recursive "$MODPATH/system/etc/firmware" 0 0 0755 0644 u:object_r:vendor_firmware_file:s0
[ -d "$MODPATH/system/vendor/firmware" ] && set_perm_recursive "$MODPATH/system/vendor/firmware" 0 0 0755 0644 u:object_r:vendor_firmware_file:s0
for s in post-fs-data.sh service.sh action.sh uninstall.sh; do
    [ -f "$MODPATH/$s" ] && set_perm "$MODPATH/$s" 0 0 0755
done

ui_print " "
ui_print "********************************************************"
ui_print "* Installation Complete! Please REBOOT your OnePlus 8. *"
ui_print "*------------------------------------------------------*"
ui_print "* KernelSU / SukiSU Nova / BakaSU / KSUN Checklist:    *"
ui_print "* 1. Grant Root to NetHunter & NetHunter Terminal.     *"
ui_print "* 2. Disable 'Umount Modules' for NetHunter apps.      *"
ui_print "* 3. Run 'nh-ksu-check' (or Manager Action button)     *"
ui_print "*    after reboot to verify all kernel & module hooks. *"
ui_print "********************************************************"
