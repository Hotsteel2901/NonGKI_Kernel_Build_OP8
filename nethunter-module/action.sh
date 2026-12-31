#!/system/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Kali NetHunter OnePlus 8 (LineageOS 24.0) — Root Manager Action Hook
# Invoked directly from KernelSU / SukiSU Nova / BakaSU / KernelSU-Next / Magisk Manager UI.
# Default action: run full hardware/kernel/KSU diagnostics.
# Set NH_UNINSTALL_APPS=1 (or pass --uninstall-apps) to cleanly uninstall bundled NetHunter APKs
# while Android's package manager is running (before removing the module).

MODDIR="${0%/*}"

if [ "${1:-}" = "--uninstall-apps" ] || [ "${NH_UNINSTALL_APPS:-0}" = "1" ]; then
    if ! pm path android >/dev/null 2>&1; then
        echo "! Android package manager is not ready" >&2
        exit 1
    fi
    rc=0
    for app in com.offsec.nethunter \
               com.offsec.nethunter.kex \
               com.offsec.nhterm \
               com.offsec.nethunter.store \
               com.offsec.nethunter.store.privileged; do
        if pm path "$app" >/dev/null 2>&1; then
            echo "- Uninstalling $app"
            pm uninstall --user 0 "$app" >/dev/null 2>&1 || rc=1
        fi
    done
    [ "$rc" -eq 0 ] && echo "[OK] NetHunter apps removed. You may now remove the module and reboot."
    exit "$rc"
fi

if [ -x "$MODDIR/system/bin/nh-ksu-check" ]; then
    exec "$MODDIR/system/bin/nh-ksu-check"
elif command -v nh-ksu-check >/dev/null 2>&1; then
    exec nh-ksu-check
else
    echo "nh-ksu-check not found; kernel=$(uname -r)"
fi
