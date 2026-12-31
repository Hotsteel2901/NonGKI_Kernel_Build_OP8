#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Kali NetHunter OnePlus 8 (LineageOS 24.0) — post-fs-data hook
# Runs early in boot before late_start services.

MODDIR="${0%/*}"
FW_DATA="/data/local/nhsystem/firmware"
FW_PARAM="/sys/module/firmware_class/parameters/path"

# 1. Configure kernel firmware_class.path with a SINGLE valid directory path.
#    (Linux 4.19 fw_path_para is a single directory string, NOT comma-separated!)
if [ -d "$FW_DATA" ]; then
    chcon -R u:object_r:vendor_firmware_file:s0 "$FW_DATA" 2>/dev/null || true
    if [ -w "$FW_PARAM" ]; then
        CUR_FW=$(cat "$FW_PARAM" 2>/dev/null)
        [ -z "$CUR_FW" ] && printf '%s' "$FW_DATA" > "$FW_PARAM" 2>/dev/null || true
    fi
fi

# 2. For non-metamodule environments (plain Magisk / legacy KSU), ensure relative busybox_nh symlink exists
if [ ! -L /data/adb/metamodule ] && [ ! -d /data/adb/metamodule ]; then
    for d in "$MODDIR/system/xbin" "$MODDIR/system/bin"; do
        [ -d "$d" ] || continue
        BB=""
        for f in "$d"/busybox_nh-*; do
            [ -f "$f" ] && BB="$f"
        done
        if [ -n "$BB" ]; then
            chmod 0755 "$BB" 2>/dev/null || true
            (cd "$d" && ln -sf "$(basename "$BB")" busybox_nh) 2>/dev/null || true
            chcon u:object_r:system_file:s0 "$BB" "$d/busybox_nh" 2>/dev/null || true
        fi
    done
fi

exit 0
