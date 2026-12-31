#!/usr/bin/env bash
# ==============================================================================
# check-config.sh
# Verify the effective Linux 4.19 Kali NetHunter config after olddefconfig.
#
# Usage:
#   bash check-config.sh <out/.config>
# ==============================================================================
set -euo pipefail

CONFIG="${1:?expected a .config path}"
if [ ! -s "$CONFIG" ]; then
  echo "::error::Missing or empty kernel config: $CONFIG" >&2
  exit 1
fi

FAILED=0
REQUIRED_KEYS=(
  CONFIG_QCA_CLD_WLAN
  CONFIG_CFG80211
  CONFIG_MAC80211
  CONFIG_RTW88
  CONFIG_RTW88_USB
  CONFIG_RTW88_8812AU
  CONFIG_RTW88_8814AU
  CONFIG_RTW88_8821AU
  CONFIG_RTW88_8821CU
  CONFIG_RTW88_8822BU
  CONFIG_RTW88_8822CU
  CONFIG_RTW88_8723DU
  CONFIG_ATH9K_HTC
  CONFIG_ATH6KL_USB
  CONFIG_CARL9170
  CONFIG_MT7601U
  CONFIG_MT76x2U
  CONFIG_RT2800USB
  CONFIG_RTL8187
  CONFIG_RTL8XXXU
  CONFIG_ZD1211RW
  CONFIG_BT_HCIBTUSB
  CONFIG_BT_RFCOMM
  CONFIG_BT_BNEP
  CONFIG_BT_HIDP
  CONFIG_BT_HCIVHCI
  CONFIG_USB_CONFIGFS_F_HID
  CONFIG_USB_CONFIGFS_RNDIS
  CONFIG_USB_CONFIGFS_MASS_STORAGE
  CONFIG_USB_CONFIGFS_ACM
  CONFIG_CAN
  CONFIG_CAN_RAW
  CONFIG_CAN_SLCAN
  CONFIG_CAN_GS_USB
  CONFIG_CAN_PEAK_USB
  CONFIG_hlcan
  CONFIG_MEDIA_SDR_SUPPORT
  CONFIG_USB_HACKRF
  CONFIG_USB_AIRSPY
  CONFIG_DVB_USB_RTL28XXU
  CONFIG_NFS_FS
  CONFIG_CIFS
  CONFIG_OVERLAY_FS
  CONFIG_IKCONFIG_PROC
)

for key in "${REQUIRED_KEYS[@]}"; do
  if ! grep -qxF "${key}=y" "$CONFIG"; then
    echo "::error::NetHunter config check failed: ${key}=y is missing in ${CONFIG}" >&2
    FAILED=1
  fi
done

if grep -qxF "CONFIG_MAC80211_HWSIM=y" "$CONFIG"; then
  echo "::error::NetHunter config check failed: CONFIG_MAC80211_HWSIM=y MUST NOT be built-in (hijacks wlan0/wlan1 before qcacld-3.0 probes)" >&2
  FAILED=1
fi

if grep -qxF "CONFIG_CFI_CLANG=y" "$CONFIG" && ! grep -qxF "CONFIG_CFI_PERMISSIVE=y" "$CONFIG"; then
  echo "::error::NetHunter config check failed: CONFIG_CFI_CLANG=y is enabled without CONFIG_CFI_PERMISSIVE=y (strict CFI panic risk with legacy NetHunter drivers)" >&2
  FAILED=1
fi

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

echo "[+] All ${#REQUIRED_KEYS[@]} required Kali NetHunter Kconfig options (and HWSIM/CFI safety guards) are verified in ${CONFIG}."
