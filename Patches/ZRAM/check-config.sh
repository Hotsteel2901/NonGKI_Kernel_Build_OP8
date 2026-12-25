#!/usr/bin/env bash
# ==============================================================================
# check-config.sh
# Verify the effective Linux 4.19 ZRAM config after olddefconfig.
#
# Usage:
#   bash check-config.sh <out/.config> [expected_algo]
# ==============================================================================
set -euo pipefail

CONFIG="${1:?expected a .config path}"
EXPECTED_ALGO="${2:-}"

if [ ! -s "$CONFIG" ]; then
  echo "::error::Missing or empty kernel config: $CONFIG" >&2
  exit 1
fi

FAILED=0
REQUIRED_KEYS=(
  CONFIG_ZRAM
  CONFIG_CRYPTO_LZO
  CONFIG_CRYPTO_LZ4
  CONFIG_CRYPTO_LZ4HC
  CONFIG_CRYPTO_LZ4K
  CONFIG_CRYPTO_LZ4KD
  CONFIG_CRYPTO_LZ4K_OPLUS
  CONFIG_CRYPTO_842
  CONFIG_CRYPTO_ZSTD
  CONFIG_CRYPTO_DEFLATE
  CONFIG_LZ4K_COMPRESS
  CONFIG_LZ4K_DECOMPRESS
  CONFIG_LZ4KD_COMPRESS
  CONFIG_LZ4KD_DECOMPRESS
)

for key in "${REQUIRED_KEYS[@]}"; do
  if ! grep -qxF "${key}=y" "$CONFIG"; then
    echo "::error::ZRAM check failed: ${key}=y is missing in ${CONFIG}" >&2
    FAILED=1
  fi
done

if [ -n "$EXPECTED_ALGO" ]; then
  if ! grep -qxF "CONFIG_ZRAM_DEF_COMP=\"${EXPECTED_ALGO}\"" "$CONFIG"; then
    GOT="$(grep -E '^CONFIG_ZRAM_DEF_COMP=' "$CONFIG" || echo '<unset>')"
    echo "::error::ZRAM default compressor mismatch: expected \"${EXPECTED_ALGO}\", got ${GOT}" >&2
    FAILED=1
  else
    echo "[+] CONFIG_ZRAM_DEF_COMP=\"${EXPECTED_ALGO}\""
  fi
fi

if [ "$FAILED" -ne 0 ]; then
  exit 1
fi

echo "[+] All required ZRAM compression options are enabled in ${CONFIG}."
