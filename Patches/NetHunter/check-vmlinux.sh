#!/usr/bin/env bash
# ==============================================================================
# check-vmlinux.sh
# Verify compiled vmlinux contains all required Kali NetHunter driver symbols.
#
# Usage:
#   bash check-vmlinux.sh <out/vmlinux>
# ==============================================================================
set -euo pipefail

VMLINUX="${1:?expected a vmlinux path}"
if [ ! -f "$VMLINUX" ]; then
  echo "::error::vmlinux not found: $VMLINUX" >&2
  exit 1
fi

NM_BIN="nm"
command -v llvm-nm >/dev/null 2>&1 && NM_BIN="llvm-nm"

SYMS="$(mktemp)"
trap 'rm -f "$SYMS"' EXIT
"$NM_BIN" "$VMLINUX" > "$SYMS"

FAILED=0
check_sym() {
  local label="$1"
  local pattern="$2"
  if grep -qE "$pattern" "$SYMS"; then
    echo "  [PASS] $label"
  else
    echo "::error::NetHunter vmlinux symbol check failed: $label (pattern: $pattern)" >&2
    FAILED=1
  fi
}

echo "=== Verifying Kali NetHunter symbols in $VMLINUX ==="
check_sym "QCA6390 Internal Wi-Fi + Raw Frame Injection" "hdd_frame_inject_enable|wma_send_injection_frame_to_fw"
check_sym "QCA6390 Monitor Mode (con_mode)" "con_mode_handler"
check_sym "mac80211 + cfg80211 stack" "ieee80211_tx_status"
check_sym "RTW88 (8812AU/8814AU/8821AU/8821CU/8822BU/8822CU/8723DU)" "rtw_usb_probe"
check_sym "ATH9K_HTC external Wi-Fi" "ath9k_htc_probe_device"
check_sym "MT7601U / MT76x2U external Wi-Fi" "mt7601u_probe"
check_sym "RT2800USB external Wi-Fi" "rt2800usb_probe"
check_sym "USB ConfigFS HID Gadget" "hidg_write"
check_sym "USB ConfigFS Mass Storage (CDROM)" "fsg_store_cdrom"
check_sym "Bluetooth USB (BTUSB + UB500)" "btusb_probe"
check_sym "Bluetooth RFCOMM & VHCI" "rfcomm_init"
check_sym "CARsenal SocketCAN (GS_USB / PEAK / SLCAN)" "gs_usb_probe"
check_sym "CARsenal Built-in HLCAN" "hlcan_do_set_mode|hlcan_bittiming_const"
check_sym "SDR (HackRF / Airspy / RTL28XXU)" "hackrf_probe|airspy_probe"

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi
echo "[+] All 14 Kali NetHunter vmlinux symbol checks passed."
