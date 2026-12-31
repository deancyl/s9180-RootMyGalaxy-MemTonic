#!/system/bin/sh
# mt_lib.sh —— RMG MemTonic 公共函数库 (v2.0.15)
MT_VERSION="v2.0.15"

# v2.0.2: 规范路径解析——被 . (source) 调用时 $0 常为 sh 或 /system/bin/sh，
# 严禁盲信 ${0%/*} 导致 MODDIR 退化为 /system/bin！
_mt_resolve_moddir() {
  case "$0" in
    */*)
      _c=${0%/*}
      case "$_c" in */scripts) _c=${_c%/scripts} ;; esac
      if [ -f "$_c/module.prop" ] && [ -f "$_c/scripts/mt_lib.sh" ]; then
        echo "$_c"
        return 0
      fi
      ;;
  esac
  if [ -f "/data/adb/modules/rmg_memtonic/scripts/mt_lib.sh" ]; then
    echo "/data/adb/modules/rmg_memtonic"
  elif [ -f "/data/adb/modules_update/rmg_memtonic/scripts/mt_lib.sh" ]; then
    echo "/data/adb/modules_update/rmg_memtonic"
  else
    echo "/data/adb/modules/rmg_memtonic"
  fi
}
MODDIR=$(_mt_resolve_moddir)
unset -f _mt_resolve_moddir 2>/dev/null || true

RUN=$MODDIR/run
PIDF=$RUN/memtonic.pid
GUARD_PIDF=$RUN/guard.pid
LOG=$RUN/memtonic.log
MODULE_PROP=$MODDIR/module.prop
LOCK=$RUN/compact.lock

CAMERA_ACTIVE_FLAG=$RUN/camera_active.flag
CAMERA_VIP_BAK=$RUN/camera_vip.bak
CAMERA_AFF_BAK=$RUN/camera_affinity.bak
SCREENSHOT_ACTIVE_FLAG=$RUN/screenshot_active.flag
SCREENSHOT_END_TS=$RUN/screenshot_end.ts

SS_HEAP_KB_FILE=$RUN/ss_heap.kb
SS_HEAP_HIST=$RUN/ss_heap.hist
SS_SNAP_TS=$RUN/ss_snap.ts
SS_SNAP_CLEAN_TS=$RUN/ss_snap_clean.ts
SS_HEAP_WARN_KB=450560      # 440MB 预警线
SS_SNAP_CRISIS_KB=491520    # 480MB 危机线
SS_SNAP_COOL=3600           # 非危机态快照每小时最多 1 个

STORM_FLAG=$RUN/storm_active.flag
RLST=/data/local/tmp/memtonic_storm_renice.lst
ROGUE_LST=$RUN/cpu_rogue_renice.lst
ROGUE_SNAP=$RUN/rogue_snap.tsv
ROGUE_TRACK=$RUN/rogue_track.tsv
INCIDENT_LOCK=$RUN/incident.lock
INCIDENT_LAST_TS=$RUN/incident_last.ts
DROPBOX=/data/system/dropbox
DROPBOX_STATE=$RUN/dropbox_state.txt
PERFHAL_TS_FILE=$RUN/perfhal_log_ts.txt
PERFHAL_RECYCLE_TS=$RUN/perfhal_recycle.ts
PERFHAL_ALERT_TS=$RUN/perfhal_alert.ts
PERFHAL_PENDING_FLAG=$RUN/perfhal_pending.flag
PERFHAL_LOCK=$RUN/perfhal.lock
PERFHAL_RECYCLE_COOL=7200   # 息屏自动重建冷却 2h（亮屏无感，避免池满硬扛 2h 空窗）

FR9_EXTREME_FLAG=$RUN/fr9_extreme.enable

CNSS_DIAG_KEEP_FLAG=$RUN/cnss_diag.keep
CNSS_DIAG_WAS_RUNNING=$RUN/cnss_diag.was_running

CPUCTL_SHARES_ORIG=$RUN/cpuctl_shares.orig

MGLRU_TTL_NODE=/sys/kernel/mm/lru_gen/min_ttl_ms
MGLRU_TTL_ORIG=$RUN/mglru_ttl.orig

VM_WMARK_NODE=/proc/sys/vm/watermark_scale_factor
VM_WMARK_TARGET=60
VM_WMARK_ORIG=$RUN/vm_wmark.orig
VM_WMARK_KEEP_FLAG=$RUN/vm_wmark.keep

ZRAM_BD_NODE=/sys/block/zram0/backing_dev
ZRAM_WBL_EN_NODE=/sys/block/zram0/writeback_limit_enable
ZRAM_WBL_NODE=/sys/block/zram0/writeback_limit
ZRAM_BDSTAT_NODE=/sys/block/zram0/bd_stat
ZRAM_WBL_ORIG=$RUN/zram_wbl.orig
ZRAM_WBL_KEEP_FLAG=$RUN/zram_wbl.keep

THERMAL_FLAG=$RUN/thermal_alert.flag
THERMAL_NOTIFY_TS=$RUN/thermal_notify.ts

IDLE_SPIN_FLAG=$RUN/idle_spin.flag
IDLE_GPS_FLAG=$RUN/idle_gps.flag
ROLLBACK_NOTIFY_TS=$RUN/rollback_notify.ts
IDLE_SPIN_NOTIFY_TS=$RUN/idle_spin_notify.ts

SYNC_VIB_ORIG=$RUN/sync_vib.orig

CHECK_INTERVAL=60
STORM_WINDOW=180
STORM_SCAN=5
STORM_EXIT_PSI=20
STORM_MAX_APP=180
STORM_NICE_APP=5

LAUNCHER_PKG="com.sec.android.app.launcher"
LAUNCHER_NICE=-4
WHITELIST_PKGS="com.rayneo.venus.pub com.alibaba.wow com.google.android.apps.bard com.tencent.wework com.android.bluetooth com.omarea.vtools com.omarea.gesture com.topjohnwu.magisk io.github.vvb2060.magisk com.github.metacubex.clash.meta com.v2ray.ang org.telegram.messenger com.tencent.mm"

mkdir -p "$RUN" 2>/dev/null
chmod 700 "$RUN" 2>/dev/null

notify_alert() {
  _ch=$1; _msg=$2; [ -n "$_msg" ] || return 0
  command -v cmd >/dev/null 2>&1 && cmd notification post -S bigtext -t "RMG MemTonic" "tag_$_ch" "$_msg" >/dev/null 2>&1
}

logx() {
  _lvl=$1; shift; _msg="$*"
  echo "[$(date '+%Y-%m-%d %H:%M:%S')] [$_lvl] $_msg" >> "$LOG" 2>/dev/null
  if [ -f "$LOG" ]; then
    _sz=$(wc -c < "$LOG" 2>/dev/null)
    case "$_sz" in ''|*[!0-9]*) ;; *)
      [ "$_sz" -ge 524288 ] && tail -c 262144 "$LOG" > "$LOG.tmp" 2>/dev/null && mv "$LOG.tmp" "$LOG" 2>/dev/null;;
    esac
  fi
}
log() { logx I "$*"; }
avail_kb() { awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null; }

sysfs_int_read_fast() {
  _SIR_OUT=""
  case "$1" in
    /proc/sys/*) [ -r "$1" ] && _SIR_OUT=$(cat "$1" 2>/dev/null) ;;
    *) [ -r "$1" ] && IFS= read -r _SIR_OUT < "$1" 2>/dev/null ;;
  esac
  case "$_SIR_OUT" in
    ''|*[!0-9-]*) _SIR_OUT="${2:-0}" ;;
  esac
}

sysfs_int_read() {
  sysfs_int_read_fast "$1" "${2:-0}"
  echo "$_SIR_OUT"
}

psi_val() {
  _res=$(awk -v r="$2" '$1==r{for(i=1;i<=NF;i++) if($i ~ /^avg10=/) {sub(/avg10=/,"",$i); print $i; exit}}' /proc/pressure/$1 2>/dev/null)
  echo "${_res:-0.00}"
}

self_cpu_ms() {
  [ -n "$1" ] && [ -r "/proc/$1/stat" ] || { echo 0; return; }
  awk '{sub(/^[0-9]+ \(.*\) /,""); print int(($12+$13)*10)}' "/proc/$1/stat" 2>/dev/null
}

snapshot() {
  logx S "snap avail_kb=$(avail_kb) psi_cpu=$(psi_val cpu some) psi_mem=$(psi_val memory some) psi_io=$(psi_val io some)"
}

alive() {
  _pid=$1; case "$_pid" in ''|*[!0-9]*) return 1;; esac
  [ -d "/proc/$_pid" ] && grep -q memtonic "/proc/$_pid/cmdline" 2>/dev/null
}

pid_starttime() {
  [ -r "/proc/$1/stat" ] && awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$1/stat" 2>/dev/null
}

# v2.0.14: 纯 0-fork mksh starttime 读取（调用方读取 $_PSF_OUT，函数内隔离 set -- 防覆盖位置参数）
pid_starttime_fast() {
  _PSF_OUT=""
  [ -r "/proc/$1/stat" ] || return 1
  IFS= read -r _psf_line < "/proc/$1/stat" 2>/dev/null || return 1
  _psf_after=${_psf_line##*) }
  set -- $_psf_after
  _PSF_OUT=${20}
  [ -n "$_PSF_OUT" ]
}

# v2.0.15: 纯 0-fork mksh FIFO 休眠（消除外部 /system/bin/sleep fork；rc<128 自动回落外部 sleep 防忙等）
_MT_SLEEP_FD=0
_MT_SLEEP_FIFO=""
mt_sleep_init() {
  _msi_f=$1
  [ -n "$_msi_f" ] || return 1
  rm -f "$_msi_f" 2>/dev/null
  if mkfifo "$_msi_f" 2>/dev/null; then
    chmod 600 "$_msi_f" 2>/dev/null
    if exec 8<>"$_msi_f" 2>/dev/null; then
      _MT_SLEEP_FD=1
      _MT_SLEEP_FIFO="$_msi_f"
      return 0
    fi
    rm -f "$_msi_f" 2>/dev/null
  fi
  _MT_SLEEP_FD=0
  _MT_SLEEP_FIFO=""
  return 1
}

mt_sleep() {
  _ms_s=$1
  if [ "${_MT_SLEEP_FD:-0}" -eq 1 ]; then
    read -t "$_ms_s" _ms_d <&8 2>/dev/null
    _ms_rc=$?
    [ "$_ms_rc" -ge 128 ] && return 0
  fi
  sleep "$_ms_s"
}

mt_sleep_close() {
  if [ "${_MT_SLEEP_FD:-0}" -eq 1 ]; then
    exec 8<&- 2>/dev/null
    _MT_SLEEP_FD=0
  fi
  [ -n "$_MT_SLEEP_FIFO" ] && rm -f "$_MT_SLEEP_FIFO" 2>/dev/null
  _MT_SLEEP_FIFO=""
}

flag_is_fresh() {
  _fif_f=$1; _fif_ttl=${2:-86400}
  [ -f "$_fif_f" ] || return 1
  _fif_mt=$(stat -c %Y "$_fif_f" 2>/dev/null)
  _fif_now=$(date +%s 2>/dev/null)
  case "$_fif_mt:$_fif_now" in
    *:[!0-9]*|[!0-9]*:*|:*|*:) return 0 ;;
  esac
  if [ "$_fif_now" -ge "$_fif_mt" ] && [ $((_fif_now - _fif_mt)) -gt "$_fif_ttl" ]; then
    rm -f "$_fif_f" 2>/dev/null
    return 1
  fi
  return 0
}

write_pidfile_st() {
  _wp_f=$1; _wp_p=$2
  case "$_wp_p" in ''|*[!0-9]*) return 1;; esac
  _wp_st=$(pid_starttime "$_wp_p")
  if [ -n "$_wp_st" ]; then
    echo "${_wp_p}:${_wp_st}" > "$_wp_f" 2>/dev/null
  else
    echo "$_wp_p" > "$_wp_f" 2>/dev/null
  fi
}

# v2.0.13: 强制校验 pid + cmdline + starttime（防 PID 复用误杀/误判）；
# 仅在旧格式无 ':' 时回退 cmdline 校验以兼容平滑升级。
alive_pidfile() {
  _ap_f=$1; _ap_pat=$2
  [ -r "$_ap_f" ] || return 1
  _ap_raw=""
  IFS= read -r _ap_raw < "$_ap_f" 2>/dev/null
  [ -n "$_ap_raw" ] || return 1
  _ap_p=${_ap_raw%%:*}
  case "$_ap_p" in ''|*[!0-9]*) return 1;; esac
  [ -r "/proc/$_ap_p/cmdline" ] || return 1
  grep -q "$_ap_pat" "/proc/$_ap_p/cmdline" 2>/dev/null || return 1
  case "$_ap_raw" in
    *:*)
      _ap_rec=${_ap_raw#*:}
      _ap_cur=$(pid_starttime "$_ap_p")
      [ -n "$_ap_rec" ] && [ "$_ap_cur" = "$_ap_rec" ] || return 1
      ;;
  esac
  echo "$_ap_p"
  return 0
}

# v2.0.13: ps -A 单次粗筛 + tr '\0' '\n' 精确解析 argv[0]/argv[1]（兼容 toybox awk，耗时 <100ms），彻底根除 pkill -f 子串误杀。
cmdline_matches_script() {
  _cm_pid=$1; _cm_suffix=$2
  [ -r "/proc/$_cm_pid/cmdline" ] || return 1
  _cm_raw=$(tr '\0' '\n' < "/proc/$_cm_pid/cmdline" 2>/dev/null) || return 1
  _cm_a=""; _cm_b=""; _cm_n=0
  while IFS= read -r _cm_tok; do
    _cm_n=$((_cm_n + 1))
    if [ "$_cm_n" -eq 1 ]; then _cm_a=$_cm_tok
    elif [ "$_cm_n" -eq 2 ]; then _cm_b=$_cm_tok; break
    fi
  done <<EOF
$_cm_raw
EOF
  case "$_cm_a" in
    sh|*/sh|mksh|*/mksh|bash|*/bash) ;;
    *) return 1 ;;
  esac
  case "$_cm_b" in
    "$_cm_suffix"|*/"$_cm_suffix") return 0 ;;
    *) return 1 ;;
  esac
}

kill_verified_script() {
  _kv_suffix=$1; _kv_sig=${2:-KILL}
  _kv_cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$_kv_suffix" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for _kv_p in $_kv_cands; do
    [ "$_kv_p" = "$$" ] || [ "$_kv_p" = "${PPID:-0}" ] && continue
    if cmdline_matches_script "$_kv_p" "$_kv_suffix"; then
      kill -s "$_kv_sig" "$_kv_p" 2>/dev/null || kill -"$_kv_sig" "$_kv_p" 2>/dev/null
    fi
  done
}

_CACHED_BL_NODE=""
_BL_PROBE_LOGGED=0

_dumpsys_screen_off() {
  dumpsys power 2>/dev/null | awk '
    /mHoldingDisplaySuspendBlocker=(false|true)/ { blk = ($0 ~ /false/) ? 1 : 0 }
    /mWakefulness=(Awake|Asleep|Dozing)/ { wake = ($0 ~ /(Asleep|Dozing)/) ? 1 : 0 }
    END { if (blk == 1 && wake == 1) exit 0; else exit 1; }
  '
}

_bl_node_has_valid_max() {
  _mb_path="${1%/*}/max_brightness"
  [ -r "$_mb_path" ] || return 0
  _mb_val=""
  IFS= read -r _mb_val < "$_mb_path" 2>/dev/null
  case "$_mb_val" in
    ''|*[!0-9]*) return 1;;
    0) return 1;;
    *) return 0;;
  esac
}

screen_off() {
  if [ -n "$_CACHED_BL_NODE" ] && [ -r "$_CACHED_BL_NODE" ]; then
    _bl=""; IFS= read -r _bl < "$_CACHED_BL_NODE" 2>/dev/null
    case "$_bl" in
      0) return 0;;
      ''|*[!0-9]*) ;;
      *) return 1;;
    esac
  fi

  for _node in /sys/class/backlight/panel0-backlight/brightness /sys/class/backlight/*/brightness /sys/class/leds/*backlight*/brightness; do
    [ -r "$_node" ] || continue
    _bl_node_has_valid_max "$_node" || continue
    _bl=""; IFS= read -r _bl < "$_node" 2>/dev/null
    case "$_bl" in
      0)
        if _dumpsys_screen_off; then
          _CACHED_BL_NODE="$_node"
          if [ "$_BL_PROBE_LOGGED" -eq 0 ]; then
            _BL_PROBE_LOGGED=1
            logx I "event=screen_off_probe pid=$$ node=$_CACHED_BL_NODE bl=0 wake=Off"
          fi
          return 0
        fi
        # Node reads 0 while dumpsys power reports Awake: fake node, never cache
        ;;
      ''|*[!0-9]*) ;;
      *)
        _CACHED_BL_NODE="$_node"
        if [ "$_BL_PROBE_LOGGED" -eq 0 ]; then
          _BL_PROBE_LOGGED=1
          logx I "event=screen_off_probe pid=$$ node=$_CACHED_BL_NODE bl=$_bl wake=Awake"
        fi
        return 1
        ;;
    esac
  done

  _dumpsys_screen_off
}

psi_mem_pressure_high() {
  _p=$(psi_val memory some); _p=${_p%%.*}
  case "$_p" in ''|*[!0-9]*) return 1;; esac
  [ "$_p" -ge 15 ]
}

# pid_starttime 已上移至 alive_pidfile 附近（统一去 comm 括号安全解析第 20 字段）

pkg_of() {
  _p=$1; [ -r "/proc/$_p/cmdline" ] || return 1
  _cmd=""
  IFS= read -r _cmd < "/proc/$_p/cmdline" 2>/dev/null
  [ -n "$_cmd" ] || return 1
  _cmd=${_cmd%%:*}
  echo "${_cmd%% *}"
}

is_app_uid() {
  [ -r "/proc/$1/status" ] || return 1
  while IFS=': 	' read -r _k _v _; do
    if [ "$_k" = "Uid" ]; then
      case "$_v" in
        ''|*[!0-9]*) return 1;;
        *) [ "$_v" -ge 10000 ] && return 0 || return 1;;
      esac
    fi
  done < "/proc/$1/status" 2>/dev/null
  return 1
}

nice_of_fast() {
  _NF_OUT=""
  [ -r "/proc/$1/stat" ] || return 1
  IFS= read -r _nf_line < "/proc/$1/stat" 2>/dev/null || return 1
  _nf_after=${_nf_line##*) }
  set -- $_nf_after
  _NF_OUT=${17}
  case "$_NF_OUT" in ''|*[!0-9-]*) _NF_OUT=""; return 1;; esac
  return 0
}

nice_of() {
  nice_of_fast "$1" && echo "$_NF_OUT"
}

in_whitelist() {
  for _w in $WHITELIST_PKGS; do [ "$1" = "$_w" ] && return 0; done; return 1
}

apply_rogue_mitigation() {
  _arm_pid=$1; _arm_pkg=$2
  [ -n "$_arm_pid" ] && [ -d "/proc/$_arm_pid" ] || return 0
  _arm_cur=$(nice_of "$_arm_pid")
  case "$_arm_cur" in ''|*[!0-9-]*) return 0;; esac
  # 严格遵守增量语义与高优豁免：仅将 [0, 9] 区间进程精确推至 10，绝不降级高优或超调
  if [ "$_arm_cur" -ge 0 ] && [ "$_arm_cur" -lt 10 ]; then
    renice -n $((10 - _arm_cur)) -p "$_arm_pid" >/dev/null 2>&1
  fi
  ionice -c 3 -p "$_arm_pid" >/dev/null 2>&1
  logx W "act=rogue_ionice pid=$_arm_pid pkg=$_arm_pkg orig_nice=$_arm_cur msg=后台极端占用_施加renice10与Idle_IO"
}

# v2.0.2 P0 修复：get_top_app_info 严格校验 Uid>=10000 与 oom_score_adj == 0，排除系统常驻绑定服务与Root子服务
get_top_app_info() {
  _top_file=""
  if [ -r /dev/cpuset/top-app/cgroup.procs ]; then _top_file=/dev/cpuset/top-app/cgroup.procs
  elif [ -r /dev/cpuctl/top-app/cgroup.procs ]; then _top_file=/dev/cpuctl/top-app/cgroup.procs
  elif [ -r /dev/cpuset/top-app/tasks ]; then _top_file=/dev/cpuset/top-app/tasks; fi
  [ -n "$_top_file" ] || return 1
  _target_pid=""; _target_pkg=""
  while IFS= read -r _tpid; do
    case "$_tpid" in ''|*[!0-9]*) continue;; esac
    [ -d "/proc/$_tpid" ] || continue
    is_app_uid "$_tpid" || continue
    _cmd_raw=""
    IFS= read -r _cmd_raw < "/proc/$_tpid/cmdline" 2>/dev/null
    [ -n "$_cmd_raw" ] || continue
    _cmd_raw=${_cmd_raw%%:*}; _cmd_raw=${_cmd_raw%% *}
    case "$_cmd_raw" in
      system_server|*surfaceflinger*|/system/*|/vendor/*|/apex/*|android.hardware.*|com.android.systemui*|com.samsung.SMT|com.google.android.tts|com.samsung.android.honeyboard) continue ;;
      *.*)
        _adj=""
        read -r _adj < "/proc/$_tpid/oom_score_adj" 2>/dev/null
        if [ "$_adj" = "0" ]; then
          _target_pid=$_tpid; _target_pkg=$_cmd_raw; break
        fi
        ;;
    esac
  done < "$_top_file"
  if [ -n "$_target_pid" ] && [ -n "$_target_pkg" ]; then
    echo "$_target_pid $_target_pkg"; return 0
  fi
  return 1
}

focused_pkg() {
  _tinfo=$(get_top_app_info 2>/dev/null)
  if [ -n "$_tinfo" ]; then echo "${_tinfo#* }"; return 0; fi
  dumpsys window 2>/dev/null | grep -m1 'mCurrentFocus=Window{' | sed -n 's/.* u0 \([^ /}]*\).*//p'
}

is_foreground_service() {
  [ -r "/proc/$1/oom_score_adj" ] || return 1
  read -r _adj < "/proc/$1/oom_score_adj" 2>/dev/null
  case "$_adj" in ''|*[!0-9-]*) return 1;; *) [ "$_adj" -le 200 ];; esac
}

is_in_top_app_cgroup() {
  [ -r "/proc/$1/cpuset" ] && read -r _cs < "/proc/$1/cpuset" 2>/dev/null && [ "$_cs" = "/top-app" ]
}

main_daemon_alive() {
  alive_pidfile "$PIDF" "memtonic" >/dev/null
}

rollback_dump_get() { dumpsys rollback 2>/dev/null; }

rollback_enabling_count() {
  _rec_cnt=$(rollback_dump_get | grep -c 'state: enabling')
  case "$_rec_cnt" in ''|*[!0-9]*) _rec_cnt=0;; esac
  echo "$_rec_cnt"
}

check_staged_rollback() {
  _rb_cnt=$1
  case "$_rb_cnt" in ''|*[!0-9]*) _rb_cnt=$(rollback_enabling_count);; esac
  if [ "$_rb_cnt" -gt 0 ]; then
    logx W "warn=staged_rollback active_count=$_rb_cnt msg=检出待生效回滚会话_禁止软重启防丢Root"
    echo "rollback_count=$_rb_cnt ts=$(date '+%m-%d %H:%M:%S')" > "$RUN/reboot_suppressed.flag" 2>/dev/null
    _rb_now=0
    IFS='. ' read -r _rb_now _ < /proc/uptime 2>/dev/null
    case "$_rb_now" in ''|*[!0-9]*) _rb_now=$(date +%s);; esac
    _rb_n_last=0
    [ -r "$ROLLBACK_NOTIFY_TS" ] && IFS= read -r _rb_n_last < "$ROLLBACK_NOTIFY_TS" 2>/dev/null
    case "$_rb_n_last" in ''|*[!0-9]*) _rb_n_last=0;; esac
    [ "$_rb_now" -lt "$_rb_n_last" ] && _rb_n_last=0
    if [ "$_rb_n_last" -eq 0 ] || [ $((_rb_now - _rb_n_last)) -ge 21600 ]; then
      echo "$_rb_now" > "$ROLLBACK_NOTIFY_TS" 2>/dev/null
      notify_alert rollback "MemTonic: 检出 $_rb_cnt 条staged rollback——严禁重启,避免丢Root"
    fi
  else
    [ -f "$RUN/reboot_suppressed.flag" ] && rm -f "$RUN/reboot_suppressed.flag" 2>/dev/null
  fi
}

capture_incident() {
  _ci_reason=${1:-unknown}
  _ci_now=$(date +%s 2>/dev/null)
  case "$_ci_now" in ''|*[!0-9]*) _ci_now=0;; esac
  _ci_last=0
  [ -r "$INCIDENT_LAST_TS" ] && IFS= read -r _ci_last < "$INCIDENT_LAST_TS" 2>/dev/null
  case "$_ci_last" in ''|*[!0-9]*) _ci_last=0;; esac
  if [ "$_ci_now" -gt 0 ] && [ "$_ci_last" -gt 0 ] && [ $((_ci_now - _ci_last)) -lt 30 ]; then
    logx S "event=incident_suppressed reason=$_ci_reason cooldown=30s"
    return 0
  fi
  if ! mkdir "$INCIDENT_LOCK" 2>/dev/null; then
    _ci_lp=$(cat "$INCIDENT_LOCK/pid" 2>/dev/null)
    if [ -n "$_ci_lp" ] && [ -d "/proc/$_ci_lp" ]; then
      logx S "event=incident_suppressed reason=$_ci_reason lock=busy"
      return 0
    fi
    rm -rf "$INCIDENT_LOCK" 2>/dev/null
    mkdir "$INCIDENT_LOCK" 2>/dev/null || return 0
  fi
  echo "$_ci_now" > "$INCIDENT_LAST_TS" 2>/dev/null
  _ts=$(date '+%Y%m%d_%H%M%S')
  _inc_file="$RUN/incident-${_ts}_$$.log"
  (
    exec 8<&- 2>/dev/null
    echo "$$" > "$INCIDENT_LOCK/pid" 2>/dev/null
    trap 'rm -rf "$INCIDENT_LOCK" 2>/dev/null' EXIT INT TERM
    echo "=== INCIDENT SNAPSHOT: $_ts reason=$_ci_reason ==="
    echo "--- UPTIME ---" && uptime 2>/dev/null
    echo "--- PSI ---" && cat /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io 2>/dev/null
    echo "--- ROLLBACK ACTIVE ---" && rollback_dump_get | grep -E '(enabling|committed)'
    echo "--- TOP 20 ---" && top -b -n 1 -m 20 2>/dev/null
    echo "--- CRASH LOGCAT ---" && logcat -b crash -d -t 60 2>/dev/null
    echo "--- RECENT DROPBOX ---" && ls -t /data/system/dropbox 2>/dev/null | grep -E 'crash|watchdog|anr|tombstone' | head -n 8
    echo "--- MEMTONIC LOG TAIL ---" && tail -c 65536 "$LOG" 2>/dev/null
  ) > "$_inc_file" 2>&1 &
  logx E "event=incident_snapshot path=$_inc_file reason=$_ci_reason"
}

check_root_liveness() {
  if [ "${USER_ID:-$(id -u 2>/dev/null)}" != "0" ]; then
    logx E "event=root_lost_exit msg=Root会话失效_安全清场退出"
    restore_all_on_exit; exit 0
  fi
}

renice_tree() {
  _rp=$1; _rn=$2; _rpkg=$3; _rec=$4
  [ -d "/proc/$_rp/task" ] || return 0
  _rt_b0=""; _rt_b0_n=0; _rt_b0_rec=""
  for _t in /proc/$_rp/task/*; do
    _tid=${_t##*/}; case "$_tid" in ''|*[!0-9]*) continue;; esac
    nice_of_fast "$_tid" || continue
    _orig=$_NF_OUT
    [ "$_orig" -lt 0 ] && [ "$_rn" -gt 0 ] && continue
    [ "$_orig" = "$_rn" ] && continue
    if [ "$_orig" -eq 0 ]; then
      _rt_b0="${_rt_b0} $_tid"
      _rt_b0_n=$((_rt_b0_n + 1))
      [ "$_rec" = "1" ] && _rt_b0_rec="${_rt_b0_rec}${_tid} 0 ${_rn} ${_rpkg}
"
      if [ "$_rt_b0_n" -ge 64 ]; then
        renice -n "$_rn" -p $_rt_b0 >/dev/null 2>&1
        [ "$_rec" = "1" ] && [ -n "$_rt_b0_rec" ] && printf '%s' "$_rt_b0_rec" >> "$RLST" 2>/dev/null
        _rt_b0=""; _rt_b0_n=0; _rt_b0_rec=""
      fi
    else
      if renice -n $((_rn - _orig)) -p "$_tid" >/dev/null 2>&1; then
        [ "$_rec" = "1" ] && echo "$_tid $_orig $_rn $_rpkg" >> "$RLST" 2>/dev/null
      fi
    fi
  done
  if [ "$_rt_b0_n" -gt 0 ]; then
    renice -n "$_rn" -p $_rt_b0 >/dev/null 2>&1
    [ "$_rec" = "1" ] && [ -n "$_rt_b0_rec" ] && printf '%s' "$_rt_b0_rec" >> "$RLST" 2>/dev/null
  fi
}

storm_restore_pending() {
  [ -s "$RLST" ] || return 0
  _restored=0
  _sr_bd=""; _sr_bp=""; _sr_bn=0
  while read -r _rtid _rorig _rcur _rpkg; do
    case "$_rtid" in ''|*[!0-9]*) continue;; esac
    case "$_rorig" in ''|*[!0-9-]*) continue;; esac
    [ -d "/proc/$_rtid" ] || continue
    nice_of_fast "$_rtid" || continue
    _c=$_NF_OUT
    [ "$_c" = "$_rorig" ] && continue
    _d=$((_rorig - _c))
    if [ "$_sr_bn" -gt 0 ] && { [ "$_d" != "$_sr_bd" ] || [ "$_sr_bn" -ge 64 ]; }; then
      renice -n "$_sr_bd" -p $_sr_bp >/dev/null 2>&1 && _restored=$((_restored + _sr_bn))
      _sr_bd=""; _sr_bp=""; _sr_bn=0
    fi
    _sr_bd=$_d
    _sr_bp="${_sr_bp} $_rtid"
    _sr_bn=$((_sr_bn + 1))
  done < "$RLST"
  if [ "$_sr_bn" -gt 0 ]; then
    renice -n "$_sr_bd" -p $_sr_bp >/dev/null 2>&1 && _restored=$((_restored + _sr_bn))
  fi
  rm -f "$RLST" 2>/dev/null
  [ "$_restored" -gt 0 ] && logx A "act=storm_restore ctx=$1 count=$_restored msg=风暴期降权线程已批量还原"
}

storm_window() {
  _reason=$1; _t0=$(date +%s)
  logx E "event=storm_start reason=$_reason sspid=$(pidof system_server 2>/dev/null)"
  mkdir "$STORM_FLAG" 2>/dev/null
  : > "$RLST" 2>/dev/null
  _end=$((_t0 + STORM_WINDOW)); _n_app=0; _n_launcher=0; _done_pids=" "; _psi_low=0
  while [ "$(date +%s)" -lt "$_end" ]; do
    sleep $STORM_SCAN
    _p=$(psi_val cpu some); _p=${_p%%.*}
    case "$_p" in ''|*[!0-9]*) _p=99;; esac
    if [ "$_p" -lt "$STORM_EXIT_PSI" ]; then _psi_low=$((_psi_low+1)); else _psi_low=0; fi
    [ "$_psi_low" -ge 3 ] && break

    _focus=$(focused_pkg)
    for _d in /proc/[0-9]*; do
      _pid=${_d##*/}; case "$_done_pids" in *" $_pid "*) continue;; esac
      is_app_uid "$_pid" >/dev/null || { _done_pids="$_done_pids$_pid "; continue; }
      _pkg=$(pkg_of "$_pid"); case "$_pkg" in ''|*" "*) _done_pids="$_done_pids$_pid "; continue;; esac
      if [ "$_pkg" = "$LAUNCHER_PKG" ]; then
        renice_tree "$_pid" "$LAUNCHER_NICE" "$_pkg" 0
        _n_launcher=$((_n_launcher+1)); _done_pids="$_done_pids$_pid "; continue
      fi
      if in_whitelist "$_pkg" || is_frozen_pid "$_pid" || is_foreground_service "$_pid"; then
        _done_pids="$_done_pids$_pid "; continue
      fi
      [ "$_pkg" = "$_focus" ] && { _done_pids="$_done_pids$_pid "; continue; }
      [ "$(nice_of "$_pid")" = "0" ] || { _done_pids="$_done_pids$_pid "; continue; }
      [ "$_n_app" -ge "$STORM_MAX_APP" ] && { _done_pids="$_done_pids$_pid "; continue; }
      renice_tree "$_pid" "$STORM_NICE_APP" "$_pkg" 1
      _n_app=$((_n_app+1)); _done_pids="$_done_pids$_pid "
    done
  done
  storm_restore_pending storm_end
  rm -rf "$STORM_FLAG" 2>/dev/null
  logx E "event=storm_end reason=$_reason duration=$(( $(date +%s) - _t0 )) app_renice=$_n_app launcher_boost=$_n_launcher"
}

camera_guard_restore() {
  if [ ! -f "$CAMERA_ACTIVE_FLAG" ]; then
    rm -f "$CAMERA_VIP_BAK" "$CAMERA_AFF_BAK" 2>/dev/null
    return 0
  fi
  _cgp=$(pidof vendor.samsung.hardware.camera.provider-service_64 2>/dev/null); _cgp=${_cgp%% *}
  [ -n "$_cgp" ] && ionice -c 2 -n 4 -p "$_cgp" 2>/dev/null
  rm -f "$CAMERA_ACTIVE_FLAG" "$CAMERA_VIP_BAK" "$CAMERA_AFF_BAK" 2>/dev/null
  logx A "act=camera_guard_off pid=${_cgp:-NA} msg=全域相机退出_provider还原至prio4"
}

ss_get_pss_kb() {
  [ -r "/proc/$1/smaps" ] || return 1
  awk '
    $2 == "rw-p" || $2 == "r--p" || $2 == "r-xp" || $2 == "---p" || $2 == "rw-s" || $2 == "r--s" {
      in_j = (index($0, "[anon:dalvik-") > 0 && ($0 ~ /\[anon:dalvik-(main space|.*large object space|non moving space|zygote space)\]/))
      next
    }
    in_j {
      if ($1 == "Pss:") p += $2
      else if ($1 == "SwapPss:") s += $2
    }
    END { print p + s + 0 }
  ' "/proc/$1/smaps" 2>/dev/null
}

ss_heap_probe() {
  _trig=${1:-manual}
  _ss=$(pidof system_server 2>/dev/null); _ss=${_ss%% *}
  [ -n "$_ss" ] || return 0
  _java_heap=$(ss_get_pss_kb "$_ss")
  case "$_java_heap" in ''|*[!0-9]*|0) return 0;; esac
  echo "$_java_heap" > "$SS_HEAP_KB_FILE" 2>/dev/null
  echo "$_java_heap" >> "$SS_HEAP_HIST" 2>/dev/null
  tail -n 6 "$SS_HEAP_HIST" > "$SS_HEAP_HIST.t" 2>/dev/null && mv "$SS_HEAP_HIST.t" "$SS_HEAP_HIST" 2>/dev/null

  if [ "$_java_heap" -ge "$SS_HEAP_WARN_KB" ]; then
    _snap_ok=1
    if [ "$_java_heap" -lt "$SS_SNAP_CRISIS_KB" ]; then
      _snow=$(date +%s); _st=0
      [ -r "$SS_SNAP_TS" ] && IFS= read -r _st < "$SS_SNAP_TS" 2>/dev/null
      case "$_st" in ''|*[!0-9]*) _st=0;; esac
      [ $((_snow - _st)) -ge "$SS_SNAP_COOL" ] || _snap_ok=0
    fi
    if [ "$_snap_ok" = "1" ]; then
      _ssbb="$RUN/ssheap-$(date '+%Y%m%d_%H%M%S').log"
      { echo "# MemTonic ssheap _trigger=$_trig _ts=$(date '+%m-%d %H:%M:%S') pss_kb=$_java_heap";
        [ -r "/proc/$_ss/status" ] && head -n 35 "/proc/$_ss/status"; } > "$_ssbb" 2>/dev/null
      date +%s > "$SS_SNAP_TS" 2>/dev/null
      logx A "act=ss_heap_probe trigger=$_trig ss_pss_kb=$_java_heap path=$(basename "$_ssbb")"
      _cl=0; [ -r "$SS_SNAP_CLEAN_TS" ] && IFS= read -r _cl < "$SS_SNAP_CLEAN_TS" 2>/dev/null
      case "$_cl" in ''|*[!0-9]*) _cl=0;; esac
      if [ $(( $(date +%s) - _cl )) -ge 86400 ]; then
        find "$RUN" -maxdepth 1 -name 'ssheap-*.log' -mtime +7 -delete 2>/dev/null
        date +%s > "$SS_SNAP_CLEAN_TS" 2>/dev/null
        logx S "act=ss_snap_cleanup msg=已清理7天前堆快照"
      fi
    fi
  fi
  return 0
}

boot_postmortem() {
  logx I "event=boot_postmortem bootreason=$(getprop ro.boot.bootreason 2>/dev/null) rescue_count=$(getprop sys.rescue_boot_count 2>/dev/null)"
}

incident_cleanup() {
  for _ic_pat in "incident-*.log" "thermal-*.log"; do
    _cnt=$(ls "$RUN"/$_ic_pat 2>/dev/null | wc -l)
    if [ "$_cnt" -gt 5 ]; then
      ls -t "$RUN"/$_ic_pat 2>/dev/null | sed -e '1,5d' | while read -r _f; do
        rm -f "$_f" 2>/dev/null && logx S "act=incident_cleanup file=${_f##*/}"
      done
    fi
  done
}

thermal_top_culprit() {
  _ttc_s1=$(awk '{pid=FILENAME; sub(/.*\/proc\//,"",pid); sub(/\/stat/,"",pid); if (pid !~ /^[0-9]+$/) next; sub(/^[0-9]+ \(.*\) /,""); t=$12+$13; if (t>0) print pid, t}' /proc/[0-9]*/stat 2>/dev/null)
  sleep 1
  _ttc_s2=$(awk '{pid=FILENAME; sub(/.*\/proc\//,"",pid); sub(/\/stat/,"",pid); if (pid !~ /^[0-9]+$/) next; sub(/^[0-9]+ \(.*\) /,""); t=$12+$13; if (t>0) print pid, t}' /proc/[0-9]*/stat 2>/dev/null)
  _ttc_best=$(printf '%s\n---\n%s\n' "$_ttc_s1" "$_ttc_s2" | awk '
    $0=="---" { phase=1; next }
    phase==0 { if (($2+0) > 0) t1[$1]=$2+0; next }
    {
      if (($1 in t1) && t1[$1] > 0) {
        d=($2+0)-t1[$1]
        if (d > 0 && d <= 850 && d > best) { best=d; bpid=$1 }
      }
    }
    END { if (bpid!="") print bpid, best; else print "0 0" }
  ')
  _ttc_pid=${_ttc_best%% *}
  _ttc_ticks=${_ttc_best#* }
  _ttc_name="NA"
  if [ -n "$_ttc_pid" ] && [ "$_ttc_pid" != "0" ]; then
    _ttc_name=$(pkg_of "$_ttc_pid")
    if [ -z "$_ttc_name" ] && [ -r "/proc/$_ttc_pid/comm" ]; then
      IFS= read -r _ttc_name < "/proc/$_ttc_pid/comm" 2>/dev/null
    fi
    [ -n "$_ttc_name" ] && _ttc_name=${_ttc_name##*/}
  fi
  echo "${_ttc_pid:-0} ${_ttc_ticks:-0} ${_ttc_name:-NA}"
}

capture_thermal_snapshot() {
  _cts_ts=$(date '+%Y%m%d_%H%M%S')
  _cts_file="$RUN/thermal-${_cts_ts}.log"
  {
    echo "=== THERMAL ALERT SNAPSHOT: $_cts_ts temp_c=$1 siop=$2 top=$3(${4}%) ==="
    for _bf in temp batt_temp chg_temp lrp siop_level current_now status charge_type; do
      [ -r "/sys/class/power_supply/battery/$_bf" ] && echo "battery.$_bf=$(cat "/sys/class/power_supply/battery/$_bf" 2>/dev/null)"
    done
    echo "--- PSI ---" && cat /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io 2>/dev/null
    echo "--- TOP 15 ---" && top -b -n 1 -m 15 2>/dev/null
  } > "$_cts_file" 2>&1
  incident_cleanup
}

# v2.0.11: 低频只读定性 —— 仅在息屏空转告警触发时调用，判定是否处于三星/NoActive“系统外衣冻结真空”
classify_freeze_vacuum() {
  _cfv_pkg=$1
  [ -n "$_cfv_pkg" ] || { echo "unknown"; return 0; }
  _cfv_na=$(pm freezer query "0#${_cfv_pkg}" 2>/dev/null)
  case "$_cfv_na" in
    *isSystem:*)
      _cfv_sys=0; _cfv_ign=0
      case "$_cfv_na" in *"isSystem: true"*) _cfv_sys=1;; esac
      case "$_cfv_na" in *"isIgnore: true"*) _cfv_ign=1;; esac
      if [ "$_cfv_sys" -eq 1 ] && [ "$_cfv_ign" -eq 1 ]; then
        echo "sys_exempt"
      elif [ "$_cfv_sys" -eq 0 ] && [ "$_cfv_ign" -eq 0 ]; then
        echo "user_unfrozen"
      elif [ "$_cfv_sys" -eq 0 ] && [ "$_cfv_ign" -eq 1 ]; then
        echo "user_whitelisted"
      else
        echo "sys_managed"
      fi
      return 0
      ;;
  esac
  _cfv_pf=$(dumpsys package "$_cfv_pkg" 2>/dev/null | grep -m1 'pkgFlags=\[')
  case "$_cfv_pf" in
    *SYSTEM*) echo "sys_app" ;;
    "") echo "unknown" ;;
    *) echo "user_app" ;;
  esac
}

# v2.0.14: 修复 Android 16 / One UI 8.5 dumpsys location 解析（适配 listeners: 与 service: ProviderRequest[...WorkSource]）
idle_gps_active_culprit() {
  _ig_lines=$(dumpsys location 2>/dev/null | awk '
    /^    gps provider:/ { in_gps=1; in_reg=0; next }
    in_gps && /^    [a-z]+ provider:/ { in_gps=0; in_reg=0 }
    in_gps && /^  [A-Z]/ { in_gps=0; in_reg=0 }
    in_gps && /^      service: ProviderRequest\[/ {
      if ($0 !~ /ProviderRequest\[OFF\]/ && $0 !~ /Request\[PASSIVE/ && ($0 ~ /HIGH_ACCURACY/ || $0 ~ /@0,/ || $0 ~ /\+[0-9]s/ || $0 ~ /\+10s/ || $0 ~ /\+[0-9]+ms/)) {
        if (match($0, /WorkSource\{[0-9]+ [a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+/)) {
          ws = substr($0, RSTART, RLENGTH)
          sub(/^WorkSource\{[0-9]+ /, "", ws)
          intv = "HIGH"
          if (match($0, /\+[0-9]+[a-z0-9]+/)) intv = substr($0, RSTART, RLENGTH)
          else if ($0 ~ /@0/) intv = "@0"
          svc_pkg = ws; svc_intv = intv
        }
      }
      next
    }
    in_gps && (/^      listeners:/ || /Active Registrations:/) { in_reg=1; next }
    in_gps && in_reg && /^      [^ ]/ { in_reg=0 }
    in_gps && in_reg && /Request\[/ {
      if ($0 !~ /Request\[PASSIVE/ && ($0 ~ /HIGH_ACCURACY/ || $0 ~ /@0 / || $0 ~ /\+[0-9]s/ || $0 ~ /\+10s/ || $0 ~ /\+[0-9]+ms/)) {
        pkg=""; intv="HIGH"
        if (match($0, /\/[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)+/)) pkg = substr($0, RSTART+1, RLENGTH-1)
        if (match($0, /\+[0-9]+[a-z0-9]+/)) intv = substr($0, RSTART, RLENGTH)
        else if ($0 ~ /@0/) intv = "@0"
        if (pkg != "") { print pkg, intv; found=1 }
      }
    }
    END { if (!found && svc_pkg != "") print svc_pkg, svc_intv }
  ')
  [ -n "$_ig_lines" ] || return 0
  while read -r _ig_pkg _ig_intv; do
    [ -n "$_ig_pkg" ] || continue
    case "$_ig_pkg" in
      android|com.android.location.*|com.qualcomm.location*) continue ;;
    esac
    echo "$_ig_pkg ${_ig_intv:-HIGH}"
    return 0
  done <<EOF
$_ig_lines
EOF
  return 0
}

check_rollback_disarm() {
  _rb_enabling=$1
  case "$_rb_enabling" in ''|*[!0-9]*) _rb_enabling=$(rollback_enabling_count);; esac
  [ "$_rb_enabling" -gt 0 ] || return 0
  [ ! -f "$RUN/rollback_disarm.enable" ] && { logx W "warn=rollback_disarm_dryrun active_enabling=$_rb_enabling msg=发现enabling回滚但disarm未开启"; return 0; }
  for _j in /data/rollback/*/rollback.json; do
    [ -f "$_j" ] || continue
    _sid=$(awk -F': ' '/"sessionId"/{gsub(/[, ]/,"",$2); print $2; exit}' "$_j" 2>/dev/null)
    case "$_sid" in ''|*[!0-9]*) continue;; esac
    pm install-abandon "$_sid" >/dev/null 2>&1
    logx A "act=rollback_disarm abandoned_session=$_sid msg=已废弃孤儿回滚session"
  done
}

psi_mem_read() {
  [ -r /proc/pressure/memory ] || return 1
  P_S10=$(awk -F'avg10=' '/some/{print $2; exit}' /proc/pressure/memory 2>/dev/null); P_S10=${P_S10%% *}
  P_F10=$(awk -F'avg10=' '/full/{print $2; exit}' /proc/pressure/memory 2>/dev/null); P_F10=${P_F10%% *}
  return 0
}

mem_blackbox() {
  _ts=$(date '+%Y%m%d_%H%M%S')
  _bb="$RUN/blackbox-${_ts}.log"
  (
    exec 8<&- 2>/dev/null
    echo "=== MEMORY CRISIS BLACKBOX: $_ts reason=$1 ==="
    echo "--- MEMINFO ---" && cat /proc/meminfo 2>/dev/null
    echo "--- PSI ---" && cat /proc/pressure/memory 2>/dev/null
    echo "--- TOP 10 RSS ---"
    for _d in /proc/[0-9]*; do
      _p=${_d##*/}
      [ -r "/proc/$_p/statm" ] && read -r _vmrss _ < "/proc/$_p/statm" 2>/dev/null && echo "$_vmrss $_p $(pkg_of "$_p")"
    done 2>/dev/null | sort -nr | head -n 10
  ) > "$_bb" 2>&1 &
  logx E "act=mem_blackbox path=$_bb reason=$1"
}

collect_stats() {
  _st_pid=$(alive_pidfile "$PIDF" "memtonic")
  if [ -n "$_st_pid" ]; then
    _st_state=running
  else
    _st_raw=$(cat "$PIDF" 2>/dev/null); _st_pid=${_st_raw%%:*}
    case "$_st_pid" in ''|*[!0-9]*) _st_pid=NA;; esac
    _st_state=stopped
  fi
  _st_cnt=$(awk '
    /act=camera_guard_on/ || /act=flush_guard_on/ {cam++}
    /event=shield_activate/ {sh++}
    /act=screenshot_boost/ || /act=screenshot_sentinel_on/ {sc++}
    /event=storm_start/ {st++}
    /event=cpu_rogue_intervene/ || /event=cpu_extreme_intervene/ || /act=rogue_ionice/ {ro++}
    /act=idle_compact/ || /内存压实完成/ {cmp++}
    /event=rollback_disarm/ || /warn=staged_rollback/ {rb++}
    /event=crash_detected/ || /act=mem_blackbox/ {cr++}
    /act=perfhal_recycled/ {ph++}
    /warn=idle_cpu_spin/ || /warn=idle_gps_hold/ {dr++}
    END { print cam+0, sh+0, sc+0, st+0, ro+0, cmp+0, rb+0, cr+0, ph+0, dr+0 }
  ' "$LOG" 2>/dev/null)
  set -- $_st_cnt
  _st_cam=${1:-0}; _st_shield=${2:-0}; _st_sc=${3:-0}; _st_storm=${4:-0}
  _st_rogue=${5:-0}; _st_cmp=${6:-0}; _st_rollback=${7:-0}; _st_crash=${8:-0}; _st_phrec=${9:-0}; _st_drain=${10:-0}
  for _k in _st_cam _st_shield _st_sc _st_storm _st_rogue _st_cmp _st_rollback _st_crash _st_phrec _st_drain; do
    eval "v=\$$_k"; case "$v" in ''|*[!0-9]*) eval "$_k=0";; esac
  done
  psi_mem_read || P_S10=NA P_F10=NA
  _st_ssheap=$(cat "$SS_HEAP_KB_FILE" 2>/dev/null); case "$_st_ssheap" in ''|*[!0-9]*) _st_ssheap=NA;; esac
  _st_st=$(awk '/^SwapTotal:/{print $2}' /proc/meminfo 2>/dev/null); _st_st=${_st_st:-0}
  _st_sf=$(awk '/^SwapFree:/{print $2}' /proc/meminfo 2>/dev/null); _st_sf=${_st_sf:-0}
  _st_cpsi=$(awk -F'avg10=' '/some/{print $2; exit}' /proc/pressure/cpu 2>/dev/null); _st_cpsi=${_st_cpsi%% *}
  _st_mglru="NA"
  [ -r "$MGLRU_TTL_NODE" ] && IFS= read -r _st_mglru < "$MGLRU_TTL_NODE" 2>/dev/null
  [ -f "$PERFHAL_PENDING_FLAG" ] && _st_phpend=1 || _st_phpend=0
  [ -f "$FR9_EXTREME_FLAG" ] && _st_fr9=1 || _st_fr9=0
  _st_cnss=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  [ -z "$_st_cnss" ] && _st_cnss="NA"
  [ -f "$CNSS_DIAG_KEEP_FLAG" ] && _st_cnss_keep=1 || _st_cnss_keep=0
  _st_ctop="NA"; [ -r /dev/cpuctl/top-app/cpu.shares ] && IFS= read -r _st_ctop < /dev/cpuctl/top-app/cpu.shares 2>/dev/null
  _st_cbg="NA"; [ -r /dev/cpuctl/background/cpu.shares ] && IFS= read -r _st_cbg < /dev/cpuctl/background/cpu.shares 2>/dev/null
  _st_wmark=$(sysfs_int_read "$VM_WMARK_NODE" NA)
  _st_zwbl="NA"; _st_zbd_mb="NA"; _st_zwb_mb="NA"
  if zram_wbl_supported; then
    _st_zwbl=$(sysfs_int_read "$ZRAM_WBL_NODE" NA)
    if [ -r "$ZRAM_BDSTAT_NODE" ]; then
      read -r _zb1 _zb2 _zb3 _zb4 _ < "$ZRAM_BDSTAT_NODE" 2>/dev/null
      case "$_zb2" in ''|*[!0-9]*) ;; *) _st_zbd_mb=$((_zb2 / 256));; esac
      case "$_zb4" in ''|*[!0-9]*) ;; *) _st_zwb_mb=$((_zb4 / 256));; esac
    fi
  fi
  [ -f "$ZRAM_WBL_KEEP_FLAG" ] && _st_zwbl_keep=1 || _st_zwbl_keep=0
  _st_btemp=$(sysfs_int_read /sys/class/power_supply/battery/temp NA)
  _st_bsiop=$(sysfs_int_read /sys/class/power_supply/battery/siop_level NA)
  [ -f "$THERMAL_FLAG" ] && _st_thalert=1 || _st_thalert=0
  flag_is_fresh "$IDLE_SPIN_FLAG" 86400 && _st_ispin=1 || _st_ispin=0
  flag_is_fresh "$IDLE_GPS_FLAG" 86400 && _st_igps=1 || _st_igps=0
  _st_svib=$(settings get system sync_vibration_with_notification 2>/dev/null)
  case "$_st_svib" in 0|1) ;; *) _st_svib=NA;; esac
  echo "state=$_st_state pid=${_st_pid:-NA} cam=$_st_cam shield=$_st_shield sc=$_st_sc storm=$_st_storm rogue=$_st_rogue compact=$_st_cmp rollback=$_st_rollback crash=$_st_crash ssheap=$_st_ssheap avail_kb=$(avail_kb) psi_s10=${P_S10:-NA} psi_f10=${P_F10:-NA} swap_total_kb=$_st_st swap_free_kb=$_st_sf cpu_psi_s10=${_st_cpsi:-NA} mglru_ttl=${_st_mglru:-NA} perfhal_pending=$_st_phpend fr9_extreme=$_st_fr9 perfhal_recycled=$_st_phrec cnss_diag_svc=$_st_cnss cnss_diag_keep=$_st_cnss_keep cpuctl_top=${_st_ctop:-NA} cpuctl_bg=${_st_cbg:-NA} vm_wmark=${_st_wmark:-NA} zram_wbl=${_st_zwbl:-NA} zram_wbl_keep=$_st_zwbl_keep zram_bd_mb=${_st_zbd_mb:-NA} zram_wb_mb=${_st_zwb_mb:-NA} batt_temp_dc=${_st_btemp:-NA} batt_siop=${_st_bsiop:-NA} thermal_alert=$_st_thalert drain=$_st_drain idle_spin_alert=$_st_ispin idle_gps_alert=$_st_igps sync_vib=$_st_svib"
}

# v2.0.2: update_module_desc —— SS堆缺失时明确显示「待采集」，清理废弃压实字段
update_module_desc() {
  [ -f "$MODULE_PROP" ] || return 0
  _cs=$(collect_stats)
  _state=NA; _pid=NA; _cam=0; _shield=0; _sc=0; _storm=0; _rogue=0; _rollback=0; _crash=0; _ssheap=NA; _avail=NA; _psis=NA; _psif=NA; _ispin=0; _igps=0
  for kv in $_cs; do
    k=${kv%%=*}; v=${kv#*=}
    case "$k" in
      state) _state=$v;; pid) _pid=$v;; cam) _cam=$v;; shield) _shield=$v;; sc) _sc=$v;; storm) _storm=$v;;
      rogue) _rogue=$v;; rollback) _rollback=$v;; crash) _crash=$v;;
      ssheap) _ssheap=$v;; avail_kb) _avail=$v;; psi_s10) _psis=$v;; psi_f10) _psif=$v;;
      idle_spin_alert) _ispin=$v;; idle_gps_alert) _igps=$v;;
    esac
  done
  _avgb=$(( ${_avail:-0} / 1024 )) 2>/dev/null || _avgb=NA
  case "$_ssheap" in ''|*[!0-9]*) _ssheap_str="待采集";; *) _ssheap_str="$(( _ssheap / 1024 ))MB";; esac
  _sw=$(awk '/^SwapTotal/{t=$2}/^SwapFree/{f=$2}END{print (t-f)/1024}' /proc/meminfo 2>/dev/null)
  _swi=${_sw%%.*}; case "$_swi" in ''|*[!0-9]*) _swi=NA;; esac
  _idle_tag=""
  if [ "$_ispin" = "1" ] || [ "$_igps" = "1" ]; then _idle_tag="·息屏告警"; fi
  _nd="description=RMG MemTonic 内存守护 ($MT_VERSION)｜守护:${_state}(pid ${_pid})｜⚡本日志周期:相机${_cam}·护盾${_shield}·截屏${_sc}·风暴${_storm}·熔断${_rogue}·回滚${_rollback}·崩溃${_crash}${_idle_tag}｜可用${_avgb}MB·swap${_swi}MB·PSI ${_psis}/${_psif}·SS堆:${_ssheap_str}｜边界:不杀进程/不冻结/保留纯内存zram/不持久内核参数"
  if [ -x /data/adb/ksud ]; then
    KSU_MODULE=rmg_memtonic /data/adb/ksud module config set --temp override.description "${_nd#description=}" >/dev/null 2>&1 && return 0
  fi
  _tmp="$RUN/module.prop.tmp"
  awk -v nd="$_nd" '/^description=/{print nd; next} {print}' "$MODULE_PROP" > "$_tmp" 2>/dev/null || return 0
  if [ -s "$_tmp" ]; then
    mv "$_tmp" "$MODULE_PROP" 2>/dev/null
    chmod 0644 "$MODULE_PROP" 2>/dev/null
  fi
}

env_baseline() {
  logx S "env_baseline bg_apps_limit=$(getprop ro.sys.fw.bg_apps_limit 2>/dev/null)"
}

is_frozen_pid() {
  [ -r "/proc/$1/wchan" ] && read -r _w < "/proc/$1/wchan" 2>/dev/null && case "$_w" in *freeze*|*freezer*) return 0;; esac
  return 1
}

shield_fg_restore() {
  [ -s "$RUN/shield_fg.bak" ] || return 0
  _sfr=0
  while read -r _sfr_tag _sfr_p _sfr_o; do
    case "$_sfr_p" in ''|*[!0-9]*) continue;; esac
    case "$_sfr_o" in ''|*[!0-9-]*) continue;; esac
    [ -d "/proc/$_sfr_p" ] || continue
    _sfr_c=$(nice_of "$_sfr_p"); [ -n "$_sfr_c" ] || continue
    [ "$_sfr_c" = "$_sfr_o" ] && continue
    renice -n $((_sfr_o - _sfr_c)) -p "$_sfr_p" >/dev/null 2>&1 && _sfr=$((_sfr+1))
  done < "$RUN/shield_fg.bak"
  rm -f "$RUN/shield_fg.bak" 2>/dev/null
  [ "$_sfr" -gt 0 ] && logx A "act=shield_fg_restore restored=$_sfr msg=护盾提权残留已还原"
  return 0
}

restore_all_rogue() {
  [ -s "$ROGUE_LST" ] || return 0
  _rar=0
  while read -r _rpid _ron _rpkg; do
    case "$_rpid" in ''|*[!0-9]*) continue;; esac
    [ -d "/proc/$_rpid" ] || continue
    _rc=$(nice_of "$_rpid"); case "$_rc" in ''|*[!0-9-]*) continue;; esac
    [ "$_rc" != "$_ron" ] && renice -n $((_ron - _rc)) -p "$_rpid" >/dev/null 2>&1
    ionice -c 2 -n 4 -p "$_rpid" 2>/dev/null
    _rar=$((_rar+1))
  done < "$ROGUE_LST"
  rm -f "$ROGUE_LST" 2>/dev/null
  [ "$_rar" -gt 0 ] && logx I "act=rogue_restore_all restored=$_rar msg=极端CPU降权已全量还原"
}

# v2.0.5: 彻底撤回 MGLRU min_ttl_ms 主动干预；保留还原钩子供 v2.0.4 升级/停服自动归零原厂基线
mglru_restore() {
  [ -f "$MGLRU_TTL_ORIG" ] || return 0
  _mg_orig=""; IFS= read -r _mg_orig < "$MGLRU_TTL_ORIG" 2>/dev/null
  rm -f "$MGLRU_TTL_ORIG" 2>/dev/null
  case "$_mg_orig" in ''|*[!0-9]*) return 0;; esac
  if [ -w "$MGLRU_TTL_NODE" ]; then
    echo "$_mg_orig" > "$MGLRU_TTL_NODE" 2>/dev/null
    logx I "act=mglru_ttl_restore val=$_mg_orig msg=已还原MGLRU原厂min_ttl_ms基线"
  fi
  return 0
}

in_voice_call() {
  dumpsys telephony.registry 2>/dev/null | grep -qE 'mCallState=[12]'
}

perfhal_recycle_now() {
  _pr_ctx=${1:-auto}
  _pr_force=${2:-0}
  _pr_now=0
  IFS='. ' read -r _pr_now _ < /proc/uptime 2>/dev/null
  case "$_pr_now" in ''|*[!0-9]*) _pr_now=$(date +%s);; esac

  if [ "$_pr_force" != "1" ]; then
    _pr_last=0
    [ -r "$PERFHAL_RECYCLE_TS" ] && IFS= read -r _pr_last < "$PERFHAL_RECYCLE_TS" 2>/dev/null
    case "$_pr_last" in ''|*[!0-9]*) _pr_last=0;; esac
    [ "$_pr_now" -lt "$_pr_last" ] && _pr_last=0
    if [ "$_pr_last" -gt 0 ] && [ $((_pr_now - _pr_last)) -lt "${PERFHAL_RECYCLE_COOL:-7200}" ]; then
      return 1
    fi
  fi

  if ! mkdir "$PERFHAL_LOCK" 2>/dev/null; then
    return 1
  fi
  _old_phpid=$(pidof vendor.qti.hardware.perf-hal-service 2>/dev/null); _old_phpid=${_old_phpid%% *}
  stop perf-hal-2-3 >/dev/null 2>&1
  sleep 1
  start perf-hal-2-3 >/dev/null 2>&1
  sleep 1
  _new_phpid=$(pidof vendor.qti.hardware.perf-hal-service 2>/dev/null); _new_phpid=${_new_phpid%% *}
  if [ -z "$_new_phpid" ] || [ "$_new_phpid" = "$_old_phpid" ]; then
    killall vendor.qti.hardware.perf-hal-service >/dev/null 2>&1
    sleep 2
    _new_phpid=$(pidof vendor.qti.hardware.perf-hal-service 2>/dev/null); _new_phpid=${_new_phpid%% *}
  fi
  rm -rf "$PERFHAL_LOCK" 2>/dev/null

  if [ -n "$_new_phpid" ] && [ "$_new_phpid" != "$_old_phpid" ]; then
    echo "$_pr_now" > "$PERFHAL_RECYCLE_TS" 2>/dev/null
    date '+%Y-%m-%d %H:%M:%S.000' > "$PERFHAL_TS_FILE" 2>/dev/null
    rm -f "$PERFHAL_PENDING_FLAG" 2>/dev/null
    logx A "act=perfhal_recycled ctx=$_pr_ctx old_pid=${_old_phpid:-NA} new_pid=$_new_phpid msg=平滑重建PerfHAL释放请求池"
    update_module_desc
    return 0
  fi
  return 1
}

# v2.0.6: 高通 Wi-Fi 调试日志静音（仅停用独立的 oneshot 日志写入服务 vendor.cnss_diag，不动 cnss-daemon）
# 默认停用；若存在 $CNSS_DIAG_KEEP_FLAG 则保持原厂运行；stop/卸载自动复原。
cnss_diag_apply() {
  [ -f "$CNSS_DIAG_KEEP_FLAG" ] && return 0
  _cd_svc=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  [ "$_cd_svc" = "running" ] || return 0
  echo 1 > "$CNSS_DIAG_WAS_RUNNING" 2>/dev/null
  stop vendor.cnss_diag >/dev/null 2>&1
  sleep 1
  _cd_after=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  if [ "$_cd_after" = "stopped" ]; then
    logx A "act=cnss_diag_silenced msg=已静音高通Wi-Fi调试日志(vendor.cnss_diag)_保留cnss-daemon正常通信"
    return 0
  fi
  return 1
}

cnss_diag_restore() {
  _cd_force=${1:-0}
  if [ "$_cd_force" != "force" ] && [ ! -f "$CNSS_DIAG_WAS_RUNNING" ]; then
    return 0
  fi
  rm -f "$CNSS_DIAG_WAS_RUNNING" 2>/dev/null
  _cd_svc=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  [ -n "$_cd_svc" ] || return 0
  if [ "$_cd_svc" != "running" ]; then
    start vendor.cnss_diag >/dev/null 2>&1
    sleep 1
    _cd_after=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
    if [ "$_cd_after" = "running" ]; then
      logx I "act=cnss_diag_restored msg=已恢复原厂vendor.cnss_diag调试日志服务"
      return 0
    fi
    return 1
  fi
  return 0
}

# v2.0.7: 顺应三星动态 20480 前台提权——绝不触碰 top-app / foreground-boost / foreground，
# 仅下调三星未接管的后台权重（system-background=512、background=256，stop/卸载自动还原原厂 1024）
cpuctl_shares_apply() {
  _cs_changed=0
  _cs_need_bak=0
  [ ! -s "$CPUCTL_SHARES_ORIG" ] && _cs_need_bak=1
  for _pair in "system-background:512" "background:256"; do
    _grp=${_pair%%:*}
    _tgt=${_pair#*:}
    _node="/dev/cpuctl/$_grp/cpu.shares"
    [ -r "$_node" ] && [ -w "$_node" ] || continue
    _cur=""; IFS= read -r _cur < "$_node" 2>/dev/null
    case "$_cur" in ''|*[!0-9]*) continue;; esac
    if [ "$_cs_need_bak" -eq 1 ]; then
      echo "$_grp $_cur" >> "$CPUCTL_SHARES_ORIG" 2>/dev/null
    fi
    if [ "$_cur" != "$_tgt" ]; then
      if echo "$_tgt" > "$_node" 2>/dev/null; then
        _cs_changed=$((_cs_changed + 1))
      fi
    fi
  done
  if [ "$_cs_changed" -gt 0 ]; then
    logx A "act=cpuctl_shares_set groups=$_cs_changed sys_bg=512 bg=256 msg=已温和下调后台CFS权重_保留三星原厂前台动态提权"
  fi
  return 0
}

cpuctl_shares_restore() {
  [ -s "$CPUCTL_SHARES_ORIG" ] || return 0
  _csr=0
  while read -r _grp _orig; do
    case "$_orig" in ''|*[!0-9]*) continue;; esac
    _node="/dev/cpuctl/$_grp/cpu.shares"
    if [ -w "$_node" ]; then
      echo "$_orig" > "$_node" 2>/dev/null && _csr=$((_csr + 1))
    fi
  done < "$CPUCTL_SHARES_ORIG"
  rm -f "$CPUCTL_SHARES_ORIG" 2>/dev/null
  [ "$_csr" -gt 0 ] && logx I "act=cpuctl_shares_restore groups=$_csr msg=已还原cpuctl原厂cpu.shares权重"
  return 0
}

# v2.0.9: 正式下线 vm.watermark_scale_factor=60 实验（53h 实机对照 kswapd0 +17.2%）。
# 保留还原钩子，确保从 v2.0.8 升级的设备自动回归原厂 37 并清理残留标志。
vm_wmark_restore() {
  _vw_force=${1:-0}
  _vw_orig=""
  if [ -s "$VM_WMARK_ORIG" ]; then
    IFS= read -r _vw_orig < "$VM_WMARK_ORIG" 2>/dev/null
    rm -f "$VM_WMARK_ORIG" 2>/dev/null
  elif [ "$_vw_force" = "force" ]; then
    _vw_cur=$(cat "$VM_WMARK_NODE" 2>/dev/null)
    [ "$_vw_cur" = "$VM_WMARK_TARGET" ] && _vw_orig=37
  else
    rm -f "$VM_WMARK_KEEP_FLAG" 2>/dev/null
    return 0
  fi
  rm -f "$VM_WMARK_KEEP_FLAG" 2>/dev/null
  case "$_vw_orig" in ''|*[!0-9]*) return 0;; esac
  if [ -w "$VM_WMARK_NODE" ]; then
    _vw_cur=$(cat "$VM_WMARK_NODE" 2>/dev/null)
    if [ "$_vw_cur" != "$_vw_orig" ]; then
      echo "$_vw_orig" > "$VM_WMARK_NODE" 2>/dev/null
      logx I "act=vm_wmark_restore val=$_vw_orig msg=已还原原厂vm.watermark_scale_factor"
    fi
  fi
  return 0
}

# v2.0.9: UFS 闪存护航 —— RAM Plus (zram0 backing_dev) 闪存回写限流（100% 可逆、零副作用）
# 实机证实：保留 12GB 纯内存 zram 压缩池与已有冷页正常读回，仅将 writeback_limit 置 0 阻断
# PerProcessNandswap 对 WriteBooster 的高频随机 4KB 回写冲刷；stop/卸载自动还原原厂配额。
zram_wbl_supported() {
  [ -r "$ZRAM_BD_NODE" ] && [ -r "$ZRAM_WBL_EN_NODE" ] && [ -w "$ZRAM_WBL_NODE" ] || return 1
  _zw_bd=""; IFS= read -r _zw_bd < "$ZRAM_BD_NODE" 2>/dev/null
  case "$_zw_bd" in ''|none) return 1;; esac
  _zw_en=$(sysfs_int_read "$ZRAM_WBL_EN_NODE" 0)
  [ "$_zw_en" = "1" ]
}

# v2.0.10: 稳态快路径全 0-fork（仅内置 read 读 1 个 sysfs 整数，命中 0 即刻返回，
# 供主循环每轮 60s/300s 搭车与软重启恢复即刻复检，0 新增唤醒、0 额外耗电）
zram_wbl_apply() {
  [ -f "$ZRAM_WBL_KEEP_FLAG" ] && return 0
  [ -r "$ZRAM_WBL_NODE" ] && [ -w "$ZRAM_WBL_NODE" ] || return 0
  _zw_cur=""; IFS= read -r _zw_cur < "$ZRAM_WBL_NODE" 2>/dev/null
  case "$_zw_cur" in ''|*[!0-9]*|0) return 0;; esac
  zram_wbl_supported || return 0
  _zw_had_orig=0
  [ -s "$ZRAM_WBL_ORIG" ] && _zw_had_orig=1
  echo "$_zw_cur" > "$ZRAM_WBL_ORIG" 2>/dev/null
  if echo 0 > "$ZRAM_WBL_NODE" 2>/dev/null; then
    if [ "$_zw_had_orig" -eq 0 ]; then
      logx A "act=zram_wbl_clamped orig=$_zw_cur msg=已启用UFS闪存护航_RAMPlus回写限流为0_纯内存zram正常保留"
    else
      logx A "act=zram_wbl_reclamp refilled=$_zw_cur msg=检测到系统重填RAMPlus日配额_已重新限流为0"
    fi
    return 0
  fi
  return 1
}

zram_wbl_restore() {
  _zwr_force=${1:-0}
  zram_wbl_supported || { rm -f "$ZRAM_WBL_ORIG" 2>/dev/null; return 0; }
  _zwr_orig=""
  if [ -s "$ZRAM_WBL_ORIG" ]; then
    IFS= read -r _zwr_orig < "$ZRAM_WBL_ORIG" 2>/dev/null
    rm -f "$ZRAM_WBL_ORIG" 2>/dev/null
  elif [ "$_zwr_force" = "force" ]; then
    _zwr_cur=$(sysfs_int_read "$ZRAM_WBL_NODE" NA)
    if [ "$_zwr_cur" = "0" ]; then
      _zwr_orig=$(getprop persist.sys.zram.daily_quota 2>/dev/null)
      case "$_zwr_orig" in ''|*[!0-9]*|0) _zwr_orig=13107200;; esac
    fi
  else
    return 0
  fi
  case "$_zwr_orig" in ''|*[!0-9]*|0) return 0;; esac
  _zwr_cur=$(sysfs_int_read "$ZRAM_WBL_NODE" NA)
  if [ "$_zwr_cur" != "$_zwr_orig" ]; then
    if echo "$_zwr_orig" > "$ZRAM_WBL_NODE" 2>/dev/null; then
      logx I "act=zram_wbl_restore val=$_zwr_orig msg=已恢复原厂RAMPlus闪存回写配额"
    fi
  fi
  return 0
}

# v2.0.12: 通知同步震动防死锁（sync_vibration_with_notification=0）
# 三星 One UI 开启该项时，system_server 持 NMS 全局锁同步调用 MediaProvider 提取提示音波形，
# 一旦 MediaProvider 正在扫描/写锁即诱发级联 Watchdog 卡死。仅由用户手动点击切换，不覆盖用户原为 0 的状态。
sync_vib_set_off() {
  _sv_cur=$(settings get system sync_vibration_with_notification 2>/dev/null)
  case "$_sv_cur" in
    0) return 0 ;;
    1) [ ! -s "$SYNC_VIB_ORIG" ] && echo 1 > "$SYNC_VIB_ORIG" 2>/dev/null ;;
    *) return 1 ;;
  esac
  if settings put system sync_vibration_with_notification 0 2>/dev/null; then
    logx A "act=sync_vib_off orig=$_sv_cur msg=已关闭通知同步震动_阻断NMS与MediaProvider级联死锁"
    return 0
  fi
  return 1
}

sync_vib_restore() {
  _svr_force=${1:-0}
  if [ "$_svr_force" = "force" ]; then
    rm -f "$SYNC_VIB_ORIG" 2>/dev/null
    if settings put system sync_vibration_with_notification 1 2>/dev/null; then
      logx I "act=sync_vib_on mode=manual msg=已手动恢复三星通知同步震动"
      return 0
    fi
    return 1
  fi
  [ -s "$SYNC_VIB_ORIG" ] || return 0
  _svr_orig=""; IFS= read -r _svr_orig < "$SYNC_VIB_ORIG" 2>/dev/null
  rm -f "$SYNC_VIB_ORIG" 2>/dev/null
  if [ "$_svr_orig" = "1" ]; then
    settings put system sync_vibration_with_notification 1 2>/dev/null
    logx I "act=sync_vib_restore val=1 msg=已还原原厂通知同步震动设置"
  fi
  return 0
}

restore_all_on_exit() {
  storm_restore_pending manual_stop 2>/dev/null
  camera_guard_restore              2>/dev/null
  shield_fg_restore                 2>/dev/null
  restore_all_rogue                 2>/dev/null
  mglru_restore                     2>/dev/null
  cnss_diag_restore                 2>/dev/null
  cpuctl_shares_restore             2>/dev/null
  vm_wmark_restore                  2>/dev/null
  zram_wbl_restore                  2>/dev/null
  sync_vib_restore                  2>/dev/null
  rm -rf "$PERFHAL_LOCK" "$INCIDENT_LOCK" 2>/dev/null
  rm -f "$ROGUE_LST" "$ROGUE_SNAP" "$ROGUE_TRACK" "$CAMERA_ACTIVE_FLAG" "$SCREENSHOT_ACTIVE_FLAG" "$RUN/screenshot_fg.bak" "$PERFHAL_PENDING_FLAG" "$THERMAL_FLAG" "$IDLE_SPIN_FLAG" "$IDLE_GPS_FLAG" "$RUN/.mt_sleep.fifo" "$RUN/.fs_sleep.fifo" 2>/dev/null
  return 0
}

# 库文件结尾：严禁在被 . (source) 时执行 exit 1 误杀宿主 shell
case "$0" in
  */mt_lib.sh|mt_lib.sh)
    (return 0 2>/dev/null) || { echo "mt_lib.sh 是公共库，请运行 memtonic.sh"; exit 1; }
    ;;
esac
return 0 2>/dev/null || true
