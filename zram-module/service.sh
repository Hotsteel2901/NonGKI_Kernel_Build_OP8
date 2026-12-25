#!/system/bin/sh
# NonGKI 4.19 ZRAM configurator (late_start service stage).
# Safe for built-in CONFIG_ZRAM=y kernels: does NOT rmmod/insmod zram.ko
# unless /sys/block/zram0 is absent and a module file is explicitly provided.
# Never leaves swap disabled on error; always exits 0.

MODDIR=${0%/*}
CONFIG_FILE="$MODDIR/config.prop"
LOG=/data/adb/zram_module.log
TAG="zram_module/service"

log() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [$TAG] $*" >> "$LOG" 2>/dev/null
}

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
  log "config.prop not found: $CONFIG_FILE"
  exit 0
fi

. "$CONFIG_FILE"

if [ -z "${ZRAM_ALGO:-}" ] || [ -z "${ZRAM_SIZE:-}" ]; then
  log "ZRAM_ALGO or ZRAM_SIZE is empty, skipping"
  exit 0
fi

TARGET_SIZE="$(parse_size_bytes "$ZRAM_SIZE")" || {
  log "invalid ZRAM_SIZE='$ZRAM_SIZE', skipping"
  exit 0
}
if [ "$TARGET_SIZE" -le 0 ] 2>/dev/null; then
  log "ZRAM_SIZE must be > 0, got '$ZRAM_SIZE'"
  exit 0
fi

# Wait for boot completion (up to 120s), then let system init settle
i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$i" -lt 120 ]; do
  sleep 1
  i=$((i + 1))
done
sleep 5

# Optional out-of-tree fallback only if built-in zram0 is missing
if [ ! -e /sys/block/zram0 ] && [ -f "$MODDIR/zram/zram.ko" ]; then
  log "zram0 missing; loading fallback $MODDIR/zram/zram.ko"
  insmod "$MODDIR/zram/zram.ko" >> "$LOG" 2>&1 || log "insmod zram.ko failed (rc=$?)"
  sleep 2
fi

if [ ! -e /sys/block/zram0 ] || [ ! -e /dev/block/zram0 ]; then
  log "zram0 device not present, exiting without changes"
  exit 0
fi

AVAIL_ALGOS="$(cat /sys/block/zram0/comp_algorithm 2>/dev/null)"
log "available algorithms: $AVAIL_ALGOS"

# Validate target algorithm is supported BEFORE swapoff
FOUND_ALGO=0
for tok in $AVAIL_ALGOS; do
  clean="$(echo "$tok" | tr -d '[]')"
  if [ "$clean" = "$ZRAM_ALGO" ]; then
    FOUND_ALGO=1
    break
  fi
done

if [ "$FOUND_ALGO" -ne 1 ]; then
  log "ERROR: algorithm '$ZRAM_ALGO' not supported by kernel; leaving existing zram0 untouched"
  exit 0
fi

# Check if already active with matching algorithm and size
CUR_SIZE="$(cat /sys/block/zram0/disksize 2>/dev/null)"
case " $AVAIL_ALGOS " in
  *" [$ZRAM_ALGO] "*)
    if [ "$CUR_SIZE" = "$TARGET_SIZE" ] && grep -q '/dev/block/zram0' /proc/swaps 2>/dev/null; then
      log "zram0 already active with [$ZRAM_ALGO] and size $TARGET_SIZE; nothing to do"
      exit 0
    fi
    ;;
esac

log "reconfiguring zram0: algo=$ZRAM_ALGO size=$TARGET_SIZE (was size=${CUR_SIZE:-?})"
swapoff /dev/block/zram0 >> "$LOG" 2>&1 || true
echo 1 > /sys/block/zram0/reset 2>> "$LOG" || true
echo 0 > /sys/block/zram0/disksize 2>> "$LOG" || true

# Write max_comp_streams only if writable (per-cpu streams on 4.19 treat it as no-op)
if [ -w /sys/block/zram0/max_comp_streams ]; then
  echo 8 > /sys/block/zram0/max_comp_streams 2>/dev/null || true
fi

if ! echo "$ZRAM_ALGO" > /sys/block/zram0/comp_algorithm 2>> "$LOG"; then
  log "WARN: failed to set comp_algorithm='$ZRAM_ALGO', falling back to lz4"
  echo lz4 > /sys/block/zram0/comp_algorithm 2>> "$LOG" || true
fi

echo "$TARGET_SIZE" > /sys/block/zram0/disksize 2>> "$LOG" || {
  log "ERROR: failed to set disksize='$TARGET_SIZE'"
  exit 0
}

mkswap /dev/block/zram0 >> "$LOG" 2>&1 || {
  log "ERROR: mkswap failed"
  exit 0
}

if [ -n "${ZRAM_PRIORITY:-}" ]; then
  swapon -p "$ZRAM_PRIORITY" /dev/block/zram0 >> "$LOG" 2>&1 || log "ERROR: swapon -p $ZRAM_PRIORITY failed"
else
  swapon /dev/block/zram0 >> "$LOG" 2>&1 || log "ERROR: swapon failed"
fi

log "done: algo=$(cat /sys/block/zram0/comp_algorithm 2>/dev/null) size=$(cat /sys/block/zram0/disksize 2>/dev/null)"
exit 0
