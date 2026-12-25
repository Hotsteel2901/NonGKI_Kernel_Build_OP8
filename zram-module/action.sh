#!/system/bin/sh
# Hot-reload / status check for ZRAM configuration from config.prop (manager Action button).
# Safe for built-in NonGKI 4.19 CONFIG_ZRAM=y kernels.

exec 2>&1

MODDIR="$(CDPATH= cd -- "$(dirname -- "$0")" 2>/dev/null && pwd)"
[ -n "$MODDIR" ] || MODDIR="/data/adb/modules/ZRAM-Module"
CONFIG_FILE="$MODDIR/config.prop"

ZRAM_TAG="zram_module/action"
ZRAM_UI_ECHO=1

if [ ! -f "$MODDIR/zram_common.sh" ]; then
  echo "[-] 缺少依赖脚本: $MODDIR/zram_common.sh"
  exit 1
fi
. "$MODDIR/zram_common.sh"

zram_apply_config "action" "$CONFIG_FILE"
exit $?
