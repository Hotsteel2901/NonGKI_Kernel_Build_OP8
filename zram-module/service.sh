#!/system/bin/sh
# NonGKI 4.19 ZRAM configurator (late_start service stage).
# Safe for built-in CONFIG_ZRAM=y kernels: does NOT rmmod/insmod zram.ko
# unless /sys/block/zram0 is absent and a module file is explicitly provided.
# Never leaves swap disabled on error; always exits 0.

MODDIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)"
[ -n "$MODDIR" ] || MODDIR="/data/adb/modules/ZRAM-Module"
CONFIG_FILE="$MODDIR/config.prop"

ZRAM_TAG="zram_module/service"
ZRAM_UI_ECHO=0

if [ ! -f "$MODDIR/zram_common.sh" ]; then
  exit 0
fi
. "$MODDIR/zram_common.sh"

# Wait for boot completion (up to 120s)
i=0
while [ "$(getprop sys.boot_completed 2>/dev/null)" != "1" ] && [ "$i" -lt 120 ]; do
  sleep 1
  i=$((i + 1))
done

# Let vendor init.qcom.post_boot.sh finish its own zram0 setup first (min 5s, max 15s)
w=0
while [ "$w" -lt 15 ]; do
  if [ "$w" -ge 5 ] && grep -q 'zram0' "$PROC_SWAPS" 2>/dev/null; then
    break
  fi
  sleep 1
  w=$((w + 1))
done

# Optional out-of-tree fallback only if built-in zram0 is missing
if [ ! -e "$ZRAM_SYS" ] && [ -f "$MODDIR/zram/zram.ko" ]; then
  zram_log "[i] zram0 missing; loading fallback $MODDIR/zram/zram.ko"
  _ins_out="$(insmod "$MODDIR/zram/zram.ko" 2>&1)" || \
    zram_log "[!] insmod zram.ko failed: ${_ins_out:-unknown}"
  sleep 2
fi

zram_apply_config "service" "$CONFIG_FILE" || true
exit 0
