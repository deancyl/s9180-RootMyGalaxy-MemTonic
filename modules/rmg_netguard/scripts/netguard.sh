#!/system/bin/sh
# RMG NetGuard v3.5.1 — Kernel-Native -o tun+ Bypass, Persistent pref 17500->24500 nop Anchor, Clash Integration, AGH Control & True One-Click 11-Item Doctor/Repair
# 0 permanent shell daemons, 0 curl, 0 UDP probes, 0 SIGHUP.
unset ASH_STANDALONE
if [ -z "${_RMG_MKSH:-}" ] && [ -x /system/bin/sh ]; then
  export _RMG_MKSH=1
  exec /system/bin/sh "$0" "$@"
fi
case ":$PATH:" in
  *:/data/adb/ksu/bin:*) ;;
  *) [ -d /data/adb/ksu/bin ] && export PATH="$PATH:/data/adb/ksu/bin" ;;
esac

IP_BIN="/system/bin/ip"
[ -x "$IP_BIN" ] || IP_BIN="ip"

MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR=$(CDPATH= cd -- "$MODDIR" 2>/dev/null && pwd)
case "$MODDIR" in
  */scripts) MODDIR="${MODDIR%/scripts}" ;;
  "") MODDIR="/data/adb/modules/rmg_netguard" ;;
esac

RUN="$MODDIR/run"
BKDIR="$RUN/backups"
MODE_FILE="$RUN/mode"          # auto | observe
INTEG_FILE="$RUN/integration"  # on | off
AGH_PROFILE_FILE="$RUN/agh_profile" # fast (1.2s) | relaxed (2.0s)
LOG_FILE="$RUN/events.log"
FLAG_FB="$RUN/fallback"
FLAG_MANUAL_DETACH="$RUN/manual_detach"
AGH_LOG_REPAIRED_TS="$RUN/agh_log_repaired_ts"
LOCK_FILE="$RUN/.lock.fd"
LOCK_DIR="$RUN/.lock"

AGH_PID_FILE="/data/adb/agh/agh.pid"
AGH_PID_FILE_LEGACY="/data/adb/agh/bin/agh.pid"
AGH_YAML="/data/adb/agh/bin/AdGuardHome.yaml"
AGH_SETTINGS="/data/adb/agh/settings.conf"
AGH_CTL="/data/adb/agh/bin/aghctl"
AGH_TOOL_LEGACY="/data/adb/agh/scripts/tool.sh"
AGH_IPT_SCRIPT="/data/adb/agh/scripts/iptables.sh"
AGH_MOD_SVC="/data/adb/modules/AdGuardHome/service.sh"
AGH_CHAIN="ADGUARD_REDIRECT_DNS"
AGH_CHAIN6="ADGUARD_REDIRECT_DNS6"
AGH_BLOCK6="ADGUARD_BLOCK_DNS"
META_PKG="com.github.metacubex.clash.meta"
META_PREFS="/data/data/$META_PKG/shared_prefs/service.xml"
META_IMPORT="/data/data/$META_PKG/files/imported"
META_OVERRIDE="/data/data/$META_PKG/files/clash/override.json"
NS5591="127.0.0.1:5591"
PATCH_MARKER="rmg_netguard_v321"
PATCH_CHANGED=0

mkdir -p "$RUN" "$BKDIR" 2>/dev/null

# 加载模块化子库（由本入口已安全解析 $MODDIR）
for _ng_lib in ng_core.sh ng_net.sh ng_clash.sh ng_agh_diag.sh; do
  if [ -r "$MODDIR/scripts/$_ng_lib" ]; then
    . "$MODDIR/scripts/$_ng_lib"
  else
    echo "FAIL: missing $MODDIR/scripts/$_ng_lib" >&2
    exit 1
  fi
done
unset _ng_lib

do_mode_auto() {
  rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null
  echo auto > "$MODE_FILE"
  sync_all
  echo "OK: mode=auto"
}

do_mode_obs() {
  echo observe > "$MODE_FILE"
  clear_agh_direct_route
  echo "OK: mode=observe"
}

do_net_bounce() {
  local target="${1:-auto}"
  case "$target" in auto|wifi|cellular) ;; *) echo '{"ok":0,"err":"invalid transport"}'; return 1 ;; esac
  if net_bounce_transport "$target"; then
    local dns_ok=0
    net_live_dns_probe "$NS5591" "www.baidu.com" && dns_ok=1
    printf '{"ok":1,"transport":"%s","dns_ok":%d}\n' "$(_json_esc "$LAST_BOUNCE_TR")" "$dns_ok"
    return 0
  fi
  printf '{"ok":0,"transport":"%s","err":"transport bounce failed or none active"}\n' "$(_json_esc "${LAST_BOUNCE_TR:-$target}")"
  return 1
}

case "$1" in
  sync_rules|on_agh_change|on_clash_change) with_lock sync_all ;;
  refresh_clash_watch) with_lock refresh_clash_watch ;;
  status)     do_status ;;
  doctor)     do_doctor ;;
  repair)     with_lock do_repair ;;
  net_bounce) with_lock do_net_bounce "${2:-auto}" ;;
  stop)       with_lock do_stop ;;
  detach)     with_lock do_detach_manual ;;
  attach)     with_lock do_attach ;;
  mode_auto)  with_lock do_mode_auto ;;
  mode_obs)   with_lock do_mode_obs ;;
  integ_on)   with_lock do_integ_on ;;
  integ_off)  with_lock do_integ_off ;;
  agh_start)  with_lock do_agh_ctrl start ;;
  agh_stop)   with_lock do_agh_ctrl stop ;;
  agh_restart) with_lock do_agh_ctrl restart ;;
  set_upstream) with_lock do_set_upstream "$2" ;;
  flush_conn) with_lock do_flush_conn ;;
  wl_list)    do_wl_list ;;
  wl_add)     with_lock do_wl_add "$2" ;;
  wl_del)     with_lock do_wl_del "$2" ;;
  log_panel)  do_log_panel ;;
  log)        tail -n 30 "$LOG_FILE" 2>/dev/null ;;
  *)          echo "Usage: netguard.sh {sync_rules|refresh_clash_watch|status|doctor|repair|net_bounce|stop|detach|attach|mode_auto|mode_obs|integ_on|integ_off|agh_start|agh_stop|agh_restart|set_upstream|flush_conn|wl_list|wl_add|wl_del|log_panel|log}"; exit 1 ;;
esac
