#!/system/bin/sh
# RMG NetGuard - KernelSU 原生热安装钩子
unset ASH_STANDALONE
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR=$(CDPATH= cd -- "$MODDIR" 2>/dev/null && pwd)
[ -n "$MODDIR" ] || MODDIR="/data/adb/modules/rmg_netguard"

if [ ! -f "$MODDIR/disable" ] && [ ! -f "$MODDIR/remove" ] && [ -f "$MODDIR/service.sh" ]; then
  exec /system/bin/sh "$MODDIR/service.sh" >/dev/null 2>&1
fi

exit 0
