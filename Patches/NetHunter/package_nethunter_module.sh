#!/usr/bin/env bash
# ==============================================================================
# package_nethunter_module.sh
# Package the Unified Kali NetHunter auxiliary KernelSU/BakaSU/FinaSU/SukiSU/
# Magisk/APatch module ZIP (with verified BusyBox_NH 1.38.0, hid-keyboard,
# screenres, and 183 external Wi-Fi/BT/SDR firmware files).
#
# Usage:
#   bash package_nethunter_module.sh <template_dir> <out_zip> [local_assets_dir]
# ==============================================================================
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  echo "Usage: $0 <template_dir> <out_zip> [local_assets_dir]" >&2
  exit 1
fi

TEMPLATE_DIR="$1"
OUT_ZIP="$2"
ASSETS_DIR="${3:-}"
TMP_CLONE=""

if [ ! -d "$TEMPLATE_DIR" ]; then
  echo "[-] ERROR: template directory not found: $TEMPLATE_DIR" >&2
  exit 1
fi

OUT_ZIP_ABS="$(realpath -m "$OUT_ZIP")"
mkdir -p "$(dirname "$OUT_ZIP_ABS")"

STAGE_DIR="$(mktemp -d)"
cleanup() {
  rm -rf "$STAGE_DIR"
  if [ -n "$TMP_CLONE" ] && [ -d "$TMP_CLONE" ]; then
    rm -rf "$TMP_CLONE"
  fi
}
trap cleanup EXIT

# Fetch official ARM64 NetHunter binaries & external Wi-Fi/BT/SDR firmware files
# directly from public official Kali GitLab (kali-nethunter-installer) via sparse checkout
# so NonGKI_Kernel_Build_OP8 stays lightweight and has ZERO dependency on any private repo.
if [ -z "$ASSETS_DIR" ]; then
  TMP_CLONE="$(mktemp -d)"
  echo "[i] Sparse-cloning official Kali NetHunter ARM64 binaries & firmware from GitLab..."
  git clone --depth=1 --filter=blob:none --sparse \
    https://gitlab.com/kalilinux/nethunter/build-scripts/kali-nethunter-installer.git \
    "$TMP_CLONE/kali-nh-installer"
  git -C "$TMP_CLONE/kali-nh-installer" sparse-checkout set \
    common/arch/arm64/tools \
    boot-patcher/arch/arm64/system/xbin \
    nethunter/arch/arm64/tools \
    boot-patcher/system/etc/firmware
  ASSETS_DIR="$TMP_CLONE/kali-nh-installer"
fi

# Support both official kali-nethunter-installer layout and pre-staged module/ layout
if [ -f "$ASSETS_DIR/common/arch/arm64/tools/busybox_nh-1.38.0" ]; then
  BUSYBOX_BIN="$ASSETS_DIR/common/arch/arm64/tools/busybox_nh-1.38.0"
  HID_BIN="$ASSETS_DIR/boot-patcher/arch/arm64/system/xbin/hid-keyboard"
  SCREENRES_BIN="$ASSETS_DIR/nethunter/arch/arm64/tools/screenres"
  FW_SRC_DIR="$ASSETS_DIR/boot-patcher/system/etc/firmware"
elif [ -f "$ASSETS_DIR/system/xbin/busybox_nh-1.38.0" ]; then
  BUSYBOX_BIN="$ASSETS_DIR/system/xbin/busybox_nh-1.38.0"
  HID_BIN="$ASSETS_DIR/system/xbin/hid-keyboard"
  SCREENRES_BIN="$ASSETS_DIR/system/bin/screenres"
  FW_SRC_DIR="$ASSETS_DIR/firmware"
else
  echo "[-] ERROR: invalid NetHunter assets directory: $ASSETS_DIR" >&2
  exit 1
fi

for req_bin in "$BUSYBOX_BIN" "$HID_BIN" "$SCREENRES_BIN"; do
  if [ ! -f "$req_bin" ]; then
    echo "[-] ERROR: missing required NetHunter ARM64 binary: $req_bin" >&2
    exit 1
  fi
done
if [ ! -d "$FW_SRC_DIR" ]; then
  echo "[-] ERROR: missing firmware directory: $FW_SRC_DIR" >&2
  exit 1
fi

cp -a "${TEMPLATE_DIR}/." "$STAGE_DIR/"
rm -f "$STAGE_DIR/README.md"

mkdir -p "$STAGE_DIR/system/bin" "$STAGE_DIR/system/xbin" "$STAGE_DIR/firmware"
cp -f "$BUSYBOX_BIN" "$STAGE_DIR/system/xbin/busybox_nh-1.38.0"
cp -f "$HID_BIN" "$STAGE_DIR/system/xbin/hid-keyboard"
cp -f "$SCREENRES_BIN" "$STAGE_DIR/system/bin/screenres"
cp -aL "$FW_SRC_DIR/." "$STAGE_DIR/firmware/"

# Guard against broken 10-byte text stub rt3070.bin in upstream kali-nethunter-installer
if [ -f "$STAGE_DIR/firmware/rt2870.bin" ] && [ "$(stat -c%s "$STAGE_DIR/firmware/rt3070.bin" 2>/dev/null || echo 0)" -lt 100 ]; then
  cp -f "$STAGE_DIR/firmware/rt2870.bin" "$STAGE_DIR/firmware/rt3070.bin"
fi

chmod 755 "$STAGE_DIR"/*.sh \
  "$STAGE_DIR/META-INF/com/google/android/update-binary" \
  "$STAGE_DIR/system/bin/"* \
  "$STAGE_DIR/system/xbin/"*

# Validate POSIX sh syntax of every shell script in the module before zipping
for shfile in \
  "$STAGE_DIR/customize.sh" \
  "$STAGE_DIR/post-fs-data.sh" \
  "$STAGE_DIR/service.sh" \
  "$STAGE_DIR/action.sh" \
  "$STAGE_DIR/uninstall.sh" \
  "$STAGE_DIR/system/bin/bootkali-wrapper" \
  "$STAGE_DIR/system/bin/nh-wlan-mon" \
  "$STAGE_DIR/system/bin/nh-usb-gadget" \
  "$STAGE_DIR/system/bin/nh-bt-arsenal" \
  "$STAGE_DIR/system/bin/nh-ksu-check"; do
  sh -n "$shfile"
done

# Ensure zero symlinks inside ZIP (Android toybox unzip corrupts ZIP symlinks;
# customize.sh creates relative symlinks at install time for Metamodule compatibility)
if [ -n "$(find "$STAGE_DIR" -type l)" ]; then
  echo "[-] ERROR: symlinks found in module stage directory!" >&2
  find "$STAGE_DIR" -type l >&2
  exit 1
fi

rm -f "$OUT_ZIP_ABS"
( cd "$STAGE_DIR" && zip -r9 -q "$OUT_ZIP_ABS" . )

FW_COUNT="$(find "$STAGE_DIR/firmware" -type f | wc -l)"
echo "[+] Packaged NetHunter Unified Module: $OUT_ZIP_ABS ($(du -h "$OUT_ZIP_ABS" | awk '{print $1}'), ${FW_COUNT} firmware files)"

LISTING="$(unzip -l "$OUT_ZIP_ABS")"
for req in \
  "module.prop" \
  "sepolicy.rule" \
  "customize.sh" \
  "post-fs-data.sh" \
  "service.sh" \
  "action.sh" \
  "uninstall.sh" \
  "system/bin/bootkali-wrapper" \
  "system/bin/nh-wlan-mon" \
  "system/bin/nh-usb-gadget" \
  "system/bin/nh-bt-arsenal" \
  "system/bin/nh-ksu-check" \
  "system/bin/screenres" \
  "system/xbin/busybox_nh-1.38.0" \
  "system/xbin/hid-keyboard" \
  "META-INF/com/google/android/update-binary"; do
  if ! printf '%s\n' "$LISTING" | grep -qE "[[:space:]]${req}$"; then
    echo "[-] ERROR: packaged zip is missing required entry: ${req}" >&2
    exit 1
  fi
done
echo "[+] NetHunter module ZIP integrity audit passed (0 symlinks, all required files present)."
