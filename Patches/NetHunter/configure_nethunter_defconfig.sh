#!/usr/bin/env bash
# ==============================================================================
# configure_nethunter_defconfig.sh
# Merge Patches/NetHunter/nethunter.config into a kernel .config or defconfig
# while preserving all existing branch-specific integrations (KSU, SUSFS,
# HybridMount/NoMount, ReKernel-X, DroidSpaces, Baseband Guard, ZRAM,
# HybridSwap, OPLUS_FEATURE_WIFI_ROUTERBOOST=m, CFI/LTO/SCS).
#
# Usage (run inside kernel root directory device_kernel/):
#   bash configure_nethunter_defconfig.sh <target_config_path>
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET_CFG="${1:?Usage: $0 <target_config_path>}"
NH_FRAG="${SCRIPT_DIR}/nethunter.config"

if [ ! -f "$TARGET_CFG" ]; then
  echo "[-] ERROR: target config not found: $TARGET_CFG" >&2
  exit 1
fi
if [ ! -f "$NH_FRAG" ]; then
  echo "[-] ERROR: nethunter.config not found: $NH_FRAG" >&2
  exit 1
fi

echo "[+] Merging Kali NetHunter Kconfig fragment into ${TARGET_CFG}..."

# Record critical branch-specific flags before merge so nothing can accidentally change them
HAD_ROUTERBOOST_M="false"
grep -qxF "CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=m" "$TARGET_CFG" && HAD_ROUTERBOOST_M="true"

# Apply each CONFIG_* entry cleanly (replacing any previous =y / =m / =n / # is not set)
while IFS= read -r line; do
  case "$line" in
    CONFIG_*=*)
      key="${line%%=*}"
      sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$TARGET_CFG"
      echo "$line" >> "$TARGET_CFG"
      ;;
    "# CONFIG_"*" is not set")
      key="${line#\# }"
      key="${key% is not set}"
      sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$TARGET_CFG"
      echo "# ${key} is not set" >> "$TARGET_CFG"
      ;;
  esac
done < "$NH_FRAG"

# Preserve OOS routerboost=m on luk if present
if [ "$HAD_ROUTERBOOST_M" = "true" ]; then
  sed -i '/^CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=/d; /^# CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST is not set$/d' "$TARGET_CFG"
  echo "CONFIG_OPLUS_FEATURE_WIFI_ROUTERBOOST=m" >> "$TARGET_CFG"
fi

# Note: CONFIG_USB_GSPCA may be implicitly enabled as =m by MEDIA_USB_SUPPORT defaults
# if unset; keep it explicitly disabled unless the base defconfig already turned it on,
# so we do not emit unexpected stray .ko modules under PACK_KMODULES=false.
if ! grep -q '^CONFIG_USB_GSPCA=[ym]$' "$TARGET_CFG"; then
  sed -i '/^CONFIG_USB_GSPCA=/d; /^# CONFIG_USB_GSPCA is not set$/d' "$TARGET_CFG"
  echo "# CONFIG_USB_GSPCA is not set" >> "$TARGET_CFG"
fi

echo "[+] Kali NetHunter Kconfig options applied to ${TARGET_CFG}."
