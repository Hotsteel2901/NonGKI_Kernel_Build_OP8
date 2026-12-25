#!/system/bin/sh
# Hot-reload ZRAM configuration from config.prop (manager Action button).
# Safe for built-in NonGKI 4.19 CONFIG_ZRAM=y kernels.

MODDIR=${0%/*}
CONFIG_FILE="$MODDIR/config.prop"

parse_size_bytes() {
  raw="$1"
  case "$raw" in
    *[gG])
      num="${raw%[gG]}"
      case "$num" in ''|*[!0-9]*) return 1 ;; esac
      echo $((num * 1024 * 1024 * 1024))
      ;;
    *[mM])
      num="${raw%[mM]}"
      case "$num" in ''|*[!0-9]*) return 1 ;; esac
      echo $((num * 1024 * 1024))
      ;;
    *)
      case "$raw" in ''|*[!0-9]*) return 1 ;; esac
      echo "$raw"
      ;;
  esac
}

if [ ! -f "$CONFIG_FILE" ]; then
  echo "[-] 未找到 config.prop: $CONFIG_FILE" >&2
  exit 1
fi

. "$CONFIG_FILE"

if [ -z "${ZRAM_ALGO:-}" ] || [ -z "${ZRAM_SIZE:-}" ]; then
  echo "[-] ZRAM_ALGO 或 ZRAM_SIZE 未设置" >&2
  exit 1
fi

TARGET_SIZE="$(parse_size_bytes "$ZRAM_SIZE")" || {
  echo "[-] 无效的 ZRAM_SIZE: $ZRAM_SIZE" >&2
  exit 1
}
if [ "$TARGET_SIZE" -le 0 ] 2>/dev/null; then
  echo "[-] ZRAM_SIZE 必须大于 0: $ZRAM_SIZE" >&2
  exit 1
fi

if [ ! -e /sys/block/zram0 ] || [ ! -e /dev/block/zram0 ]; then
  echo "[-] 未检测到 /sys/block/zram0 或 /dev/block/zram0" >&2
  exit 1
fi

AVAIL_ALGOS="$(cat /sys/block/zram0/comp_algorithm 2>/dev/null)"
echo "[i] 当前状态: algo=$AVAIL_ALGOS size=$(cat /sys/block/zram0/disksize 2>/dev/null)"

FOUND_ALGO=0
for tok in $AVAIL_ALGOS; do
  clean="$(echo "$tok" | tr -d '[]')"
  if [ "$clean" = "$ZRAM_ALGO" ]; then
    FOUND_ALGO=1
    break
  fi
done

if [ "$FOUND_ALGO" -ne 1 ]; then
  echo "[-] 内核不支持算法 '$ZRAM_ALGO'，保持现有 ZRAM 状态不变" >&2
  exit 1
fi

echo "[i] 停用当前 zram0..."
swapoff /dev/block/zram0 2>/dev/null || true

echo "[i] 重置并应用: algo=$ZRAM_ALGO size=$TARGET_SIZE"
echo 1 > /sys/block/zram0/reset
echo 0 > /sys/block/zram0/disksize
if [ -w /sys/block/zram0/max_comp_streams ]; then
  echo 8 > /sys/block/zram0/max_comp_streams 2>/dev/null || true
fi

if ! echo "$ZRAM_ALGO" > /sys/block/zram0/comp_algorithm; then
  echo "[!] 设置 '$ZRAM_ALGO' 失败，回退到 lz4"
  echo lz4 > /sys/block/zram0/comp_algorithm || true
fi

echo "$TARGET_SIZE" > /sys/block/zram0/disksize
mkswap /dev/block/zram0
if [ -n "${ZRAM_PRIORITY:-}" ]; then
  swapon -p "$ZRAM_PRIORITY" /dev/block/zram0
else
  swapon /dev/block/zram0
fi

echo "[+] 重载完成: algo=$(cat /sys/block/zram0/comp_algorithm) size=$(cat /sys/block/zram0/disksize)"
exit 0
