#!/system/bin/sh
unset ASH_STANDALONE
if [ -z "${_RMG_MKSH:-}" ] && [ -x /system/bin/sh ]; then
  export _RMG_MKSH=1
  exec /system/bin/sh "$0" "$@"
fi
case ":$PATH:" in
  *:/data/adb/ksu/bin:*) ;;
  *) [ -d /data/adb/ksu/bin ] && export PATH="$PATH:/data/adb/ksu/bin" ;;
esac
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/rmg_netguard"
[ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] && exit 0
RUN="$MODDIR/run"
mkdir -p "$RUN" 2>/dev/null

kill_by_pidfile() {
  local pf="$1" pat="$2" p=""
  if [ -r "$pf" ]; then
    read -r p < "$pf" 2>/dev/null
    case "$p" in ''|*[!0-9]*) ;; *)
      if [ -r "/proc/$p/cmdline" ] && grep -q "$pat" "/proc/$p/cmdline" 2>/dev/null; then
        kill "$p" 2>/dev/null
      fi
      ;;
    esac
    rm -f "$pf" 2>/dev/null
  fi
}

is_pid_alive() {
  local pf="$1" pat="$2" p=""
  [ -r "$pf" ] || return 1
  read -r p < "$pf" 2>/dev/null
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  [ -r "/proc/$p/cmdline" ] || return 1
  grep -q "$pat" "/proc/$p/cmdline" 2>/dev/null
}

# 清理旧版与现有残留进程（确保升级或重启时加载最新脚本）
kill_by_pidfile "$RUN/inotify.pid" "on_agh.sh"
kill_by_pidfile "$RUN/clash_inotify.pid" "on_clash.sh"
pkill -f "on_agh.sh" 2>/dev/null
pkill -f "on_clash.sh" 2>/dev/null
for pat in "rmg_netguard/scripts/guard.sh" "rmg_netguard/scripts/netguard.sh"; do
  pkill -f "$pat" 2>/dev/null
done
_w=0
while [ "$_w" -lt 15 ]; do
  pgrep -f "rmg_netguard/scripts/netguard.sh" >/dev/null 2>&1 || break
  sleep 0.1 2>/dev/null || sleep 1
  _w=$(( _w + 1 ))
done
pkill -9 -f "rmg_netguard/scripts/netguard.sh" 2>/dev/null

# 每次启动/软重启/热部署时清除人工摘除标记，确保自动守卫闭环
rm -f "$RUN/manual_detach" 2>/dev/null

# 零延迟第一时间先锁死 24500 nop + 17500 goto 24500 策略路由并统一拉起双 inotifyd 监听器（抢在 AGH 启动联网前防止错绑 tun0）
/system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1

# 异步在 +2s / +10s / +20s 补齐规则（覆盖 AGH 冷启动建链与软重启窗口；20s 后自动退出，0 常驻 Shell）
(
  if [ "$(getprop sys.boot_completed 2>/dev/null)" = "1" ]; then
    sleep 2
    /system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1
    sleep 8
    /system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1
    sleep 10
    /system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1
  else
    sleep 15
    /system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1
    sleep 15
    /system/bin/sh "$MODDIR/scripts/netguard.sh" sync_rules >/dev/null 2>&1
  fi
) </dev/null >/dev/null 2>&1 &
exit 0
