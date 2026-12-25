#!/usr/bin/env bash
# ==============================================================================
# package_zram_module.sh
# Package the NonGKI ZRAM auxiliary KernelSU/Magisk/APatch module zip.
#
# Usage:
#   bash package_zram_module.sh <template_dir> <out_zip> <algo> <size_bytes>
# ==============================================================================
set -euo pipefail

if [ "$#" -ne 4 ]; then
  echo "Usage: $0 <template_dir> <out_zip> <algo> <size_bytes>" >&2
  exit 1
fi

TEMPLATE_DIR="$1"
OUT_ZIP="$2"
ALGO="$3"
SIZE_BYTES="$4"

if [ ! -d "$TEMPLATE_DIR" ]; then
  echo "[-] ERROR: template directory not found: $TEMPLATE_DIR" >&2
  exit 1
fi

case "$ALGO" in
  lz4|lz4hc|lz4k|lz4kd|lz4k_oplus|842|zstd|deflate|lzo)
    ;;
  *)
    echo "[-] ERROR: unsupported ZRAM algorithm: '$ALGO'" >&2
    exit 1
    ;;
esac

if ! [[ "$SIZE_BYTES" =~ ^[0-9]+$ ]] || [ "$SIZE_BYTES" -le 0 ]; then
  echo "[-] ERROR: ZRAM size must be a positive integer (bytes), got: '$SIZE_BYTES'" >&2
  exit 1
fi

OUT_ZIP_ABS="$(realpath -m "$OUT_ZIP")"
mkdir -p "$(dirname "$OUT_ZIP_ABS")"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

cp -a "${TEMPLATE_DIR}/." "$STAGE_DIR/"
rm -f "$STAGE_DIR/README.md"

CONFIG_PROP="$STAGE_DIR/config.prop"
if [ ! -f "$CONFIG_PROP" ]; then
  echo "[-] ERROR: config.prop missing in template dir: $TEMPLATE_DIR" >&2
  exit 1
fi

sed -i "s/^ZRAM_ALGO=.*/ZRAM_ALGO=${ALGO}/" "$CONFIG_PROP"
sed -i "s/^ZRAM_SIZE=.*/ZRAM_SIZE=${SIZE_BYTES}/" "$CONFIG_PROP"

chmod 755 "$STAGE_DIR"/*.sh "$STAGE_DIR/META-INF/com/google/android/update-binary"

rm -f "$OUT_ZIP_ABS"
( cd "$STAGE_DIR" && zip -r9 -q "$OUT_ZIP_ABS" . )

echo "[+] Packaged ZRAM auxiliary module: $OUT_ZIP_ABS (algo=${ALGO}, size=${SIZE_BYTES})"
LISTING="$(unzip -l "$OUT_ZIP_ABS")"
for req in \
  "module.prop" \
  "config.prop" \
  "zram_common.sh" \
  "service.sh" \
  "action.sh" \
  "customize.sh" \
  "META-INF/com/google/android/update-binary"; do
  if ! printf '%s\n' "$LISTING" | grep -qE "[[:space:]]${req}$"; then
    echo "[-] ERROR: packaged zip is missing required entry: ${req}" >&2
    exit 1
  fi
done
echo "$LISTING"
