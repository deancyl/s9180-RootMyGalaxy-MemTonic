#!/system/bin/sh
# inotifyd 回调参数: $1=事件 $2=目录 $3=文件名 (RMG NetGuard v3.4.5)
# 兼容新版 AGH tool.sh（settings.conf 无 PID_FILE 时不写 agh.pid）与 aghctl 双路径
unset ASH_STANDALONE
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR=$(CDPATH= cd -- "$MODDIR" 2>/dev/null && pwd)
case "$MODDIR" in
  */scripts) MODDIR="${MODDIR%/scripts}" ;;
  "") MODDIR="/data/adb/modules/rmg_netguard" ;;
esac
RUN="$MODDIR/run"
mkdir -p "$RUN" 2>/dev/null

has_live_agh() {
  local d p comm st
  for d in /proc/[0-9]*; do
    p="${d#/proc/}"
    [ -r "/proc/$p/comm" ] || continue
    read -r comm < "/proc/$p/comm" 2>/dev/null || continue
    [ "$comm" = "AdGuardHome" ] || continue
    read -r st < "/proc/$p/stat" 2>/dev/null || continue
    st="${st##*) }"
    [ "${st%% *}" != "Z" ] && return 0
  done
  return 1
}

wait_agh_ready() {
  local max_iter="${1:-40}" en_ipt="true" blk_v6="true" _v="" i=0
  if [ -r /data/adb/agh/settings.conf ]; then
    _v=$(grep '^enable_iptables=' /data/adb/agh/settings.conf 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '"\r ')
    [ -n "$_v" ] && en_ipt="$_v"
    _v=$(grep '^block_ipv6_dns=' /data/adb/agh/settings.conf 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '"\r ')
    [ -n "$_v" ] && blk_v6="$_v"
  fi
  while [ "$i" -lt "$max_iter" ]; do
    has_live_agh || return 1
    if grep -q ":15D7 " /proc/net/udp /proc/net/udp6 2>/dev/null; then
      if [ "$en_ipt" != "true" ]; then
        return 0
      fi
      if iptables -w -t nat -L ADGUARD_REDIRECT_DNS >/dev/null 2>&1; then
        if [ "$blk_v6" = "true" ]; then
          ip6tables -w -t filter -L ADGUARD_BLOCK_DNS >/dev/null 2>&1 && return 0
        else
          return 0
        fi
      fi
    fi
    sleep 0.5
    i=$(( i + 1 ))
  done
  return 0
}

case "$3" in
  agh.pid)
    if [ "$1" = "d" ]; then
      sleep 0.3
      exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "pid:d"
    fi
    wait_agh_ready 40
    exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "pid:$1"
    ;;
  disable)
    [ "$2" = "/data/adb/modules/AdGuardHome" ] || exit 0
    if [ "$1" = "n" ]; then
      i=0
      while [ "$i" -lt 12 ]; do
        has_live_agh || break
        sleep 0.5
        i=$(( i + 1 ))
      done
      exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "disable:n"
    elif [ "$1" = "d" ]; then
      i=0
      while [ "$i" -lt 20 ]; do
        has_live_agh && break
        sleep 0.5
        i=$(( i + 1 ))
      done
      has_live_agh && wait_agh_ready 40
      exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "disable:d"
    fi
    exit 0
    ;;
  history.log)
    [ "$2" = "/data/adb/agh" ] || exit 0
    _tok="$$.$(date +%s 2>/dev/null)"
    echo "$_tok" > "$RUN/.agh_hist_tok" 2>/dev/null
    sleep 1
    _cur=""
    [ -r "$RUN/.agh_hist_tok" ] && read -r _cur < "$RUN/.agh_hist_tok" 2>/dev/null
    [ "$_cur" = "$_tok" ] || exit 0
    if has_live_agh; then
      wait_agh_ready 30
    fi
    exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "hist:$1"
    ;;
esac
exit 0
