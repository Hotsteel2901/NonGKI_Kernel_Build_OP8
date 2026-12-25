#!/system/bin/sh
# NonGKI 4.19 ZRAM auxiliary module installer hook

MODNAME="$(basename "$MODPATH")"
OLD_MODPATH="/data/adb/modules/$MODNAME"
ZRAM_DIR="$MODPATH/zram"
OLD_ZRAM_DIR="$OLD_MODPATH/zram"

ui_print "----------------------------------------"
ui_print "   NonGKI 4.19 ZRAM Auxiliary Module    "
ui_print "      OnePlus 8 (SM8250 / kona)         "
ui_print "----------------------------------------"

if [ -d "$OLD_ZRAM_DIR" ]; then
  ui_print ">> 保留旧模块 zram/ 目录..."
  mkdir -p "$ZRAM_DIR"
  cp -af "$OLD_ZRAM_DIR/." "$ZRAM_DIR/"
fi

if [ -f "$MODPATH/config.prop" ]; then
  . "$MODPATH/config.prop"
  ui_print ">> 目标算法: ${ZRAM_ALGO:-unset}"
  ui_print ">> 目标大小: ${ZRAM_SIZE:-unset}"
fi

if [ -r /sys/block/zram0/comp_algorithm ]; then
  ui_print ">> 当前内核支持算法: $(cat /sys/block/zram0/comp_algorithm)"
else
  ui_print ">> 未检测到 /sys/block/zram0/comp_algorithm（重启后生效）"
fi

if [ -f "$MODPATH/service.sh" ]; then
  chmod 755 "$MODPATH/service.sh"
fi
if [ -f "$MODPATH/action.sh" ]; then
  chmod 755 "$MODPATH/action.sh"
fi
if [ -f "$MODPATH/post-fs-data.sh" ]; then
  chmod 755 "$MODPATH/post-fs-data.sh"
fi
