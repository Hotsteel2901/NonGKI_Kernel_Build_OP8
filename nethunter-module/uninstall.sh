#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Kali NetHunter OnePlus 8 (LineageOS 24.0) — Safe Uninstall Hook
# Note: KernelSU / SukiSU Nova / BakaSU invoke uninstall.sh during boot BEFORE package manager
# is available, so this script performs safe chroot unmount & filesystem cleanup only.
# To uninstall bundled APKs too, run `action.sh --uninstall-apps` before removing the module.

NHSYS="/data/local/nhsystem"
FW_DATA="$NHSYS/firmware"
CHROOT="$NHSYS/kali-arm64"

[ "$NHSYS" = "/data/local/nhsystem" ] || exit 1
[ ! -L "$NHSYS" ] || exit 1

umount_sub() {
    target="$CHROOT/$1"
    [ ! -L "$target" ] || return 1
    if mountpoint -q "$target" 2>/dev/null; then
        umount -f "$target" 2>/dev/null || umount -l "$target" 2>/dev/null || return 1
    fi
    return 0
}

if [ -d "$CHROOT" ] && [ ! -L "$CHROOT" ]; then
    for sub in dev/pts dev/shm dev proc sys system sdcard; do
        umount_sub "$sub" || true
    done
    if mountpoint -q "$CHROOT" 2>/dev/null; then
        umount -f "$CHROOT" 2>/dev/null || umount -l "$CHROOT" 2>/dev/null || true
    fi
fi

# Remove module-owned firmware cache; preserve user's Kali chroot data unless empty
if [ -d "$FW_DATA" ] && [ ! -L "$FW_DATA" ]; then
    rm -rf -- "$FW_DATA"
fi
rmdir "$NHSYS" 2>/dev/null || true

exit 0
