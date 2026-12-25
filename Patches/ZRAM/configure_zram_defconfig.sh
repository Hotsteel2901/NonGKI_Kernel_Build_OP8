#!/usr/bin/env bash
# ==============================================================================
# configure_zram_defconfig.sh
# Configure built-in ZRAM compression algorithms for Linux 4.19 (NonGKI OP8).
#
# Usage:
#   bash configure_zram_defconfig.sh <config_file> [algo] [--no-writeback]
# ==============================================================================
set -euo pipefail

if [ "$#" -lt 1 ]; then
  echo "Usage: $0 <config_file> [algo] [--no-writeback]" >&2
  exit 1
fi

CONFIG_FILE="$1"
ALGO="lz4kd"
NO_WRITEBACK="false"

shift
for arg in "$@"; do
  case "$arg" in
    --no-writeback)
      NO_WRITEBACK="true"
      ;;
    *)
      ALGO="$arg"
      ;;
  esac
done

if [ ! -f "$CONFIG_FILE" ]; then
  echo "[-] ERROR: config file not found: $CONFIG_FILE" >&2
  exit 1
fi

case "$ALGO" in
  lz4|lz4hc|lz4k|lz4kd|lz4k_oplus|842|zstd|deflate|lzo)
    ;;
  *)
    echo "[-] ERROR: unsupported ZRAM algorithm for Linux 4.19: '$ALGO'" >&2
    echo "    Supported: lz4 lz4hc lz4k lz4kd lz4k_oplus 842 zstd deflate lzo" >&2
    exit 1
    ;;
esac

ALGO_UPPER="$(echo "$ALGO" | tr '[:lower:]' '[:upper:]')"

set_cfg_y() {
  local key="$1"
  sed -i "/^${key}=/d; /^# ${key} is not set$/d" "$CONFIG_FILE"
  echo "${key}=y" >> "$CONFIG_FILE"
}

echo "[+] Configuring ZRAM algorithms in ${CONFIG_FILE} (default=${ALGO})"

for k in \
  CONFIG_ZRAM \
  CONFIG_CRYPTO_LZO \
  CONFIG_CRYPTO_LZ4 \
  CONFIG_CRYPTO_LZ4HC \
  CONFIG_CRYPTO_LZ4K \
  CONFIG_CRYPTO_LZ4KD \
  CONFIG_CRYPTO_LZ4K_OPLUS \
  CONFIG_CRYPTO_842 \
  CONFIG_CRYPTO_ZSTD \
  CONFIG_CRYPTO_DEFLATE; do
  set_cfg_y "$k"
done

# CONFIG_HYBRIDSWAP on luk / TropsPK depends on !ZRAM_WRITEBACK.
# Never enable ZRAM_WRITEBACK when HybridSwap is active or explicitly disabled.
HYBRIDSWAP_DETECTED="false"
if [ "$NO_WRITEBACK" = "true" ]; then
  echo "[i] --no-writeback specified: skipping CONFIG_ZRAM_WRITEBACK=y"
elif grep -qxF "CONFIG_HYBRIDSWAP=y" "$CONFIG_FILE"; then
  HYBRIDSWAP_DETECTED="true"
  echo "[i] CONFIG_HYBRIDSWAP=y found in ${CONFIG_FILE}: skipping CONFIG_ZRAM_WRITEBACK=y"
elif [ -f "arch/arm64/configs/vendor/oplus.config" ] && grep -qxF "CONFIG_HYBRIDSWAP=y" "arch/arm64/configs/vendor/oplus.config"; then
  HYBRIDSWAP_DETECTED="true"
  echo "[i] CONFIG_HYBRIDSWAP=y found in vendor/oplus.config: skipping CONFIG_ZRAM_WRITEBACK=y"
fi

if [ "$NO_WRITEBACK" != "true" ] && [ "$HYBRIDSWAP_DETECTED" != "true" ]; then
  set_cfg_y CONFIG_ZRAM_WRITEBACK
  echo "[+] Enabled CONFIG_ZRAM_WRITEBACK=y"
fi

# Clear any previous default compressor choice entries
sed -i '/^CONFIG_ZRAM_DEF_COMP/d; /^# CONFIG_ZRAM_DEF_COMP/d' "$CONFIG_FILE"
set_cfg_y "CONFIG_ZRAM_DEF_COMP_${ALGO_UPPER}"

echo "[+] ZRAM defconfig fragment written:"
grep -nE "^CONFIG_(ZRAM|ZRAM_WRITEBACK|ZRAM_DEF_COMP(_[A-Z0-9_]+)?|CRYPTO_(LZO|LZ4|LZ4HC|LZ4K|LZ4KD|LZ4K_OPLUS|842|ZSTD|DEFLATE))=" "$CONFIG_FILE"
