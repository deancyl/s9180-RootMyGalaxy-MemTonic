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
  local pf="$1" pat="$2" raw="" p="" rec="" cur=""
  if [ -r "$pf" ]; then
    IFS= read -r raw < "$pf" 2>/dev/null
    p="${raw%%:*}"
    case "$p" in ''|*[!0-9]*) ;; *)
      if [ -r "/proc/$p/cmdline" ] && grep -q "$pat" "/proc/$p/cmdline" 2>/dev/null; then
        case "$raw" in
          *:*)
            rec="${raw#*:}"
            cur=$(awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$p/stat" 2>/dev/null)
            [ -n "$rec" ] && [ "$cur" = "$rec" ] && kill "$p" 2>/dev/null
            ;;
          *) kill "$p" 2>/dev/null ;;
        esac
      fi
      ;;
    esac
    rm -f "$pf" 2>/dev/null
  fi
}

_ng_matches_proc() {
  local pid="$1" kind="$2" target="$3" raw="" a="" b="" n=0 tok=""
  [ -r "/proc/$pid/cmdline" ] || return 1
  raw=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null) || return 1
  while IFS= read -r tok; do
    n=$(( n + 1 ))
    if [ "$n" -eq 1 ]; then a="$tok"
    elif [ "$n" -eq 2 ]; then b="$tok"; break
    fi
  done <<EOF
$raw
EOF
  if [ "$kind" = "inotifyd" ]; then
    case "$a" in inotifyd|*/inotifyd) ;; *) return 1 ;; esac
  else
    case "$a" in sh|*/sh|mksh|*/mksh|bash|*/bash) ;; *) return 1 ;; esac
  fi
  case "$b" in "$MODDIR/scripts/$target"|*/rmg_netguard/scripts/"$target") return 0 ;; esac
  return 1
}

_ng_kill_proc() {
  local kind="$1" target="$2" sig="${3:-TERM}" cands="" p=""
  cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$target" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for p in $cands; do
    [ "$p" = "$$" ] || [ "$p" = "${PPID:-0}" ] && continue
    if _ng_matches_proc "$p" "$kind" "$target"; then
      kill -s "$sig" "$p" 2>/dev/null || kill -"$sig" "$p" 2>/dev/null
    fi
  done
}

_ng_has_proc() {
  local kind="$1" target="$2" cands="" p=""
  cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$target" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for p in $cands; do
    [ "$p" = "$$" ] || [ "$p" = "${PPID:-0}" ] && continue
    _ng_matches_proc "$p" "$kind" "$target" && return 0
  done
  return 1
}

# 清理旧版与现有残留进程（确保升级或重启时加载最新脚本，NUL argv 精确校验防误杀）
kill_by_pidfile "$RUN/inotify.pid" "on_agh.sh"
kill_by_pidfile "$RUN/clash_inotify.pid" "on_clash.sh"
_ng_kill_proc inotifyd "on_agh.sh" TERM
_ng_kill_proc inotifyd "on_clash.sh" TERM
_ng_kill_proc sh "guard.sh" TERM
_ng_kill_proc sh "netguard.sh" TERM
_w=0
while [ "$_w" -lt 15 ]; do
  _ng_has_proc sh "netguard.sh" || break
  sleep 0.1 2>/dev/null || sleep 1
  _w=$(( _w + 1 ))
done
_ng_kill_proc sh "netguard.sh" KILL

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
