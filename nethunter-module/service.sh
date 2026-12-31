#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Kali NetHunter OnePlus 8 (LineageOS 24.0) — late_start service hook

MODDIR="${0%/*}"
NHSYS="/data/local/nhsystem"
FW_DATA="$NHSYS/firmware"
FW_PARAM="/sys/module/firmware_class/parameters/path"

# Wait for Android boot_completed and package manager readiness (up to 120s)
i=0
while [ "$i" -lt 60 ]; do
    [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ] && pm path android >/dev/null 2>&1 && break
    sleep 2
    i=$((i + 1))
done

# Ensure chroot root directory and firmware search path exist
mkdir -p "$NHSYS" "$FW_DATA"
if [ -d "$NHSYS/kali-arm64" ] && [ ! -e "$NHSYS/kalifs" ]; then
    ln -sfn "$NHSYS/kali-arm64" "$NHSYS/kalifs"
fi

if [ -d "$FW_DATA" ]; then
    chcon -R u:object_r:vendor_firmware_file:s0 "$FW_DATA" 2>/dev/null || true
    if [ -w "$FW_PARAM" ]; then
        CUR_FW=$(cat "$FW_PARAM" 2>/dev/null)
        [ -z "$CUR_FW" ] && printf '%s' "$FW_DATA" > "$FW_PARAM" 2>/dev/null || true
    fi
fi

# Ensure HID gadget device nodes (if already bound) are accessible
for hid in /dev/hidg0 /dev/hidg1 /dev/hidg2 /dev/hidg3; do
    [ -c "$hid" ] && chmod 0666 "$hid" 2>/dev/null || true
done

# Grant Android 17 (LineageOS 24.0) runtime permissions & MANAGE_EXTERNAL_STORAGE once NetHunter is installed
if pm list packages 2>/dev/null | grep -q '^package:com.offsec.nethunter$'; then
    FLAG="$MODDIR/.a17-perms-applied"
    if [ ! -f "$FLAG" ]; then
        for perm in ACCESS_COARSE_LOCATION ACCESS_FINE_LOCATION ACCESS_BACKGROUND_LOCATION \
                    READ_EXTERNAL_STORAGE WRITE_EXTERNAL_STORAGE \
                    BLUETOOTH_CONNECT BLUETOOTH_SCAN POST_NOTIFICATIONS; do
            pm grant --user 0 com.offsec.nethunter "android.permission.$perm" >/dev/null 2>&1 || true
        done
        appops set --uid com.offsec.nethunter MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || \
            appops set com.offsec.nethunter MANAGE_EXTERNAL_STORAGE allow >/dev/null 2>&1 || true
        : > "$FLAG"
    fi
fi

exit 0
