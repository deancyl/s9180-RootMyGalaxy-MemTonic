#!/system/bin/sh
# memtonic.sh —— RMG MemTonic v2.0.15（SM-S9180 内存与异常主守护）
#
# v2.0.15 彻查根治版（部署后 7.66h 真机实测画像驱动）：
# 1. perfhal_sentinel 待重建短路(0ms) + --pid 精确服务端过滤(3,870ms→210ms, 18.4x)；
# 2. Dropbox 崩溃雷达收窄 SYSTEM_TOMBSTONE@ 并过滤 0 字节空占位，消除假崩溃与 HAL dump 误报；
# 3. 0-fork nice_of_fast + renice_tree/storm_restore_pending 64-TID 分批 renice；
# 4. 0-fork FIFO 休眠(mt_sleep)、thermal_sentinel 0-fork 读 sysfs、idle_drain_sentinel 自动清告警闭环、smaps 加速。

_mt_self_dir=${0%/*}
[ "$_mt_self_dir" = "$0" ] && _mt_self_dir="/data/adb/modules/rmg_memtonic/scripts"
if [ -f "$_mt_self_dir/mt_lib.sh" ]; then
  . "$_mt_self_dir/mt_lib.sh"
else
  . "/data/adb/modules/rmg_memtonic/scripts/mt_lib.sh"
fi

# maintenance <标签>：执行一轮内存按需压实（仅息屏且满足物理空闲底线时）
_MAINT_DID_COMPACT=0
maintenance() {
  tag=$1
  _MAINT_DID_COMPACT=0
  if [ -f "$CAMERA_ACTIVE_FLAG" ]; then
    logx W "[$tag] 拒绝执行：相机活跃中，严禁内存压实防录像掉帧"
    return 1
  fi
  if [ -f "$SCREENSHOT_ACTIVE_FLAG" ]; then
    logx W "[$tag] 拒绝执行：截屏处理中，严禁内存压实防掉帧"
    return 1
  fi
  if ! screen_off; then
    logx W "[$tag] 拒绝执行：屏幕处于亮屏/交互状态，严禁内存压实防掉帧"
    return 1
  fi
  _mf_free=$(awk '/^MemFree:/{print $2+0; exit}' /proc/meminfo 2>/dev/null)
  _mf_avail=$(awk '/^MemAvailable:/{print $2+0; exit}' /proc/meminfo 2>/dev/null)
  case "$_mf_free" in ''|*[!0-9]*) _mf_free=0;; esac
  case "$_mf_avail" in ''|*[!0-9]*) _mf_avail=0;; esac
  if [ "$_mf_free" -lt 262144 ] || [ "$_mf_avail" -lt 1572864 ]; then
    if [ "$tag" != "on_demand_pressure" ] || [ "${_compact_skip_logged:-0}" -eq 0 ]; then
      [ "$tag" = "on_demand_pressure" ] && _compact_skip_logged=1
      logx S "[$tag] 跳过息屏压实 free_kb=$_mf_free avail_kb=$_mf_avail msg=物理空闲低于256MB或可用低于1.5GB_防高失败率规整停顿"
    fi
    return 0
  fi
  if ! mkdir "$LOCK" 2>/dev/null; then
    lp=$(cat "$LOCK/pid" 2>/dev/null)
    if alive "$lp"; then
      log "[$tag] 忙碌：另一轮维护持锁中 (pid $lp)"
      return 1
    fi
    rm -rf "$LOCK" 2>/dev/null
    mkdir "$LOCK" 2>/dev/null || { log "[$tag] 无法获取锁"; return 1; }
  fi
  (
    exec 8<&- 2>/dev/null
    echo "$$" > "$LOCK/pid" 2>/dev/null
    trap 'rm -rf "$LOCK" 2>/dev/null' EXIT INT TERM
    log "[$tag] 开始 free=${_mf_free}KB avail=${_mf_avail}KB psi_mem=$(psi_val memory some)"
    if command -v timeout >/dev/null 2>&1; then
      _cm_cmd="timeout -k 3 15 sh -c"
    else
      _cm_cmd="sh -c"
    fi
    if $_cm_cmd 'echo 1 > /proc/sys/vm/compact_memory' 2>/dev/null; then
      log "[$tag] 内存压实完成"
      _cm_rc=0
    else
      _cm_rc=$?
      log "[$tag] 内存压实失败或超时(rc=$_cm_rc)"
    fi
    log "[$tag] 结束 avail=$(avail_kb)KB"
    exit "$_cm_rc"
  )
  [ "$?" -eq 0 ] && _MAINT_DID_COMPACT=1
}

compact_fail_now() {
  awk '/^compact_fail /{print $2+0; exit}' /proc/vmstat 2>/dev/null
}

perfhal_sentinel() {
  _ph_now=$1
  # v2.0.14: 息屏完全跳过 logcat（避免扫描 29MiB 环形缓冲区），仅保留 0-fork 待重建检查
  if screen_off; then
    if [ -f "$PERFHAL_PENDING_FLAG" ] && [ ! -f "$CAMERA_ACTIVE_FLAG" ]; then
      if ! in_voice_call; then
        perfhal_recycle_now daemon_idle 0
      fi
    fi
    return 0
  fi

  # v2.0.15: 已标记待锁屏重建时亮屏直接短路 0ms，避免重复扫 logcat
  [ -f "$PERFHAL_PENDING_FLAG" ] && return 0

  _ph_scan_ts=$(date '+%Y-%m-%d %H:%M:%S.000' 2>/dev/null)
  _ph_since=""
  [ -r "$PERFHAL_TS_FILE" ] && IFS= read -r _ph_since < "$PERFHAL_TS_FILE" 2>/dev/null
  _ph_pid=$(pidof vendor.qti.hardware.perf-hal-service 2>/dev/null); _ph_pid=${_ph_pid%% *}
  if [ -n "$_ph_pid" ]; then
    if [ -n "$_ph_since" ]; then
      _ph_lines=$(logcat -b main -d -v time,year --pid="$_ph_pid" -T "$_ph_since" -s ANDR-PERF-MPCTL:E 2>/dev/null)
    else
      _ph_lines=$(logcat -b main -d -v time,year --pid="$_ph_pid" -s ANDR-PERF-MPCTL:E 2>/dev/null)
    fi
  elif [ -n "$_ph_since" ]; then
    _ph_lines=$(logcat -b main -d -v time,year -T "$_ph_since" -s ANDR-PERF-MPCTL:E 2>/dev/null)
  else
    _ph_lines=$(logcat -b main -d -v time,year -t 200 -s ANDR-PERF-MPCTL:E 2>/dev/null)
  fi
  _ph_res=$(printf '%s\n' "$_ph_lines" | awk -v since="$_ph_since" '
    /Perflock Submit request limit reached/ {
      ts = $1 " " $2
      if (since == "" || ts > since) {
        cnt++
        last_ts = ts
      }
    }
    END { print cnt+0, last_ts }
  ')
  _ph_cnt=${_ph_res%% *}
  _ph_last=${_ph_res#* }
  [ "$_ph_last" = "$_ph_res" ] && _ph_last=""
  # v2.0.14: 无论是否命中均推进游标，根治空闲期每轮全盘重扫 29MiB main buffer
  if [ -n "$_ph_last" ] && [ -n "$_ph_scan_ts" ]; then
    case "$_ph_last" in
      *)
        if awk -v a="$_ph_last" -v b="$_ph_scan_ts" 'BEGIN{exit !(a > b)}' 2>/dev/null; then
          echo "$_ph_last" > "$PERFHAL_TS_FILE" 2>/dev/null
        else
          echo "$_ph_scan_ts" > "$PERFHAL_TS_FILE" 2>/dev/null
        fi
        ;;
    esac
  elif [ -n "$_ph_last" ]; then
    echo "$_ph_last" > "$PERFHAL_TS_FILE" 2>/dev/null
  elif [ -n "$_ph_scan_ts" ]; then
    echo "$_ph_scan_ts" > "$PERFHAL_TS_FILE" 2>/dev/null
  fi

  if [ "$_ph_cnt" -ge 3 ]; then
    echo "count=$_ph_cnt ts=$(date '+%Y-%m-%d %H:%M:%S')" > "$PERFHAL_PENDING_FLAG" 2>/dev/null
    logx W "warn=perflock_exhausted count=$_ph_cnt msg=高通PerfHAL请求池耗尽_已标记待锁屏自动重建"

    _ph_alert_last=0
    [ -r "$PERFHAL_ALERT_TS" ] && IFS= read -r _ph_alert_last < "$PERFHAL_ALERT_TS" 2>/dev/null
    case "$_ph_alert_last" in ''|*[!0-9]*) _ph_alert_last=0;; esac
    [ "$_ph_now" -lt "$_ph_alert_last" ] && _ph_alert_last=0
    if [ "$_ph_alert_last" -eq 0 ] || [ $((_ph_now - _ph_alert_last)) -ge 21600 ]; then
      echo "$_ph_now" > "$PERFHAL_ALERT_TS" 2>/dev/null
      notify_alert perfhal "MemTonic: 高通 PerfHAL 请求池耗尽(${_ph_cnt}次)，锁屏数秒即自动无感重建（也可在 WebUI 手动清池）"
    fi
  fi
  return 0
}

idle_compact_maybe() {
  _ic_now=$1
  screen_off || return 0
  [ ! -f "$CAMERA_ACTIVE_FLAG" ] && [ ! -f "$SCREENSHOT_ACTIVE_FLAG" ] && [ ! -d "$STORM_FLAG" ] || return 0
  [ "${_sc_off_since:-0}" -gt 0 ] && [ $((_ic_now - _sc_off_since)) -ge 1800 ] || return 0
  [ $((_ic_now - last_compact_ts)) -ge 21600 ] || return 0

  _ic_btemp=$(sysfs_int_read /sys/class/power_supply/battery/temp 0)
  _ic_bsiop=$(sysfs_int_read /sys/class/power_supply/battery/siop_level 100)
  if [ "$_ic_btemp" -ge 410 ] || { [ "$_ic_bsiop" -gt 0 ] && [ "$_ic_bsiop" -lt 100 ]; }; then
    if [ "${_compact_skip_logged:-0}" -eq 0 ]; then
      _compact_skip_logged=1
      logx S "[on_demand_pressure] 跳过息屏压实 temp_dc=$_ic_btemp siop=$_ic_bsiop msg=机身温度偏高或SIOP限流中_避让防止蓄热"
    fi
    return 0
  fi

  _ic_cf_now=$(compact_fail_now)
  case "$_ic_cf_now" in ''|*[!0-9]*) _ic_cf_now=0;; esac
  _ic_cf_delta=$((_ic_cf_now - ${last_compact_fail:-0}))
  [ "$_ic_cf_delta" -lt 0 ] && _ic_cf_delta=0
  if [ "$_ic_cf_delta" -lt 500 ] && [ "${kswapd_growth_seen:-0}" -eq 0 ]; then
    return 0
  fi

  _ic_sw=$(awk '/^SwapTotal/{t=$2}/^SwapFree/{f=$2}END{print t-f}' /proc/meminfo 2>/dev/null)
  case "$_ic_sw" in ''|*[!0-9]*) _ic_sw=0;; esac
  [ "$_ic_sw" -ge 4194304 ] || return 0

  maintenance on_demand_pressure
  if [ "${_MAINT_DID_COMPACT:-0}" -eq 1 ]; then
    last_compact_ts=$_ic_now
    _compact_skip_logged=0
    _ic_cf_after=$(compact_fail_now)
    case "$_ic_cf_after" in ''|*[!0-9]*) _ic_cf_after=$_ic_cf_now;; esac
    last_compact_fail=$_ic_cf_after
    kswapd_growth_seen=0
    logx A "act=idle_compact compact_fail_delta=$_ic_cf_delta swap_kb=$_ic_sw avail_kb=$(avail_kb)"
    update_module_desc
  fi
}

thermal_sentinel() {
  _ts_now=$1
  sysfs_int_read_fast /sys/class/power_supply/battery/temp 0; _th_temp=$_SIR_OUT
  [ "$_th_temp" -gt 0 ] || return 0
  sysfs_int_read_fast /sys/class/power_supply/battery/siop_level 100; _th_siop=$_SIR_OUT
  sysfs_int_read_fast /sys/class/power_supply/battery/lrp 0; _th_lrp=$_SIR_OUT
  sysfs_int_read_fast /sys/class/power_supply/battery/current_now 0; _th_cur=$_SIR_OUT
  _th_chg=""; [ -r /sys/class/power_supply/battery/status ] && IFS= read -r _th_chg < /sys/class/power_supply/battery/status 2>/dev/null

  _th_hot=0
  if [ "$_th_temp" -ge 420 ]; then
    _th_hot=1
  elif [ "$_th_siop" -gt 0 ] && [ "$_th_siop" -lt 100 ] && [ "$_th_temp" -ge 390 ]; then
    _th_hot=1
  fi

  if [ "$_th_hot" -eq 0 ]; then
    thermal_hot_streak=0
    _th_last_log_ts=0
    _th_last_log_temp=0
    if [ -f "$THERMAL_FLAG" ] && [ "$_th_temp" -lt 395 ] && { [ "$_th_siop" -le 0 ] || [ "$_th_siop" -ge 100 ]; }; then
      rm -f "$THERMAL_FLAG" 2>/dev/null
      logx I "act=thermal_cleared temp_dc=$_th_temp siop=$_th_siop msg=机身温度已回落安全区间"
    fi
    return 0
  fi

  thermal_hot_streak=$(( ${thermal_hot_streak:-0} + 1 ))
  if ! screen_off && [ "$thermal_hot_streak" -lt 2 ] && [ "$_th_temp" -lt 435 ]; then
    return 0
  fi

  _top_info=$(thermal_top_culprit)
  set -- $_top_info
  _top_pid=${1:-0}; _top_ticks=${2:-0}; _top_name=${3:-NA}
  screen_off && _sc_mode=off || _sc_mode=on
  _th_c_int=$((_th_temp / 10)); _th_c_dec=$((_th_temp % 10))
  _th_c_str="${_th_c_int}.${_th_c_dec}"

  echo "temp_dc=$_th_temp temp_c=$_th_c_str lrp=$_th_lrp siop=$_th_siop cur_ma=$_th_cur status=${_th_chg:-NA} screen=$_sc_mode top_pid=$_top_pid top_pkg=$_top_name top_pct=$_top_ticks ts=$(date '+%m-%d %H:%M:%S')" > "$THERMAL_FLAG" 2>/dev/null
  # v2.0.12: 温控日志 600s 节流（首次必记，或升温 >=1.0°C 补记），保留 THERMAL_FLAG 每轮实时刷新
  if [ "${_th_last_log_ts:-0}" -eq 0 ] || [ $((_ts_now - ${_th_last_log_ts:-0})) -ge 600 ] || [ $((_th_temp - ${_th_last_log_temp:-0})) -ge 10 ]; then
    _th_last_log_ts=$_ts_now
    _th_last_log_temp=$_th_temp
    logx W "warn=thermal_alert temp_dc=$_th_temp lrp=$_th_lrp siop=$_th_siop cur_ma=$_th_cur status=${_th_chg:-NA} screen=$_sc_mode top_pid=$_top_pid top_pkg=$_top_name top_pct=$_top_ticks msg=机身温控告警_已暂停息屏压实并捕获高耗进程"
  fi

  _th_n_last=0
  [ -r "$THERMAL_NOTIFY_TS" ] && IFS= read -r _th_n_last < "$THERMAL_NOTIFY_TS" 2>/dev/null
  case "$_th_n_last" in ''|*[!0-9]*) _th_n_last=0;; esac
  [ "$_ts_now" -lt "$_th_n_last" ] && _th_n_last=0
  if [ "$_th_n_last" -eq 0 ] || [ $((_ts_now - _th_n_last)) -ge 1800 ]; then
    echo "$_ts_now" > "$THERMAL_NOTIFY_TS" 2>/dev/null
    capture_thermal_snapshot "$_th_c_str" "$_th_siop" "$_top_name" "$_top_ticks"
    _siop_hint=""
    [ "$_th_siop" -gt 0 ] && [ "$_th_siop" -lt 100 ] && _siop_hint="，SIOP限流=${_th_siop}%"
    [ "$_th_chg" = "Charging" ] && [ "$_th_cur" -le 100 ] && _siop_hint="${_siop_hint}(充电已受热保护暂停)"
    notify_alert thermal "MemTonic: 机身过热(电池${_th_c_str}°C${_siop_hint})，最高负载 ${_top_name}(CPU ${_top_ticks}%)"
  fi
  return 0
}

# v2.0.14: 息屏隐性耗电只读哨兵（GPS 15m 节流 + 懒查通话 + 冻结真空缓存 + 30m 日志限流 + 12h 持续空转通知）
idle_drain_sentinel() {
  _id_now=$1
  if ! screen_off || [ -f "$CAMERA_ACTIVE_FLAG" ]; then
    _idle_cpu_snap=""
    _idle_cpu_ts=0
    _idle_spin_pkg=""
    _idle_spin_streak=0
    _idle_spin_vac_pkg=""
    _idle_spin_vac_val=""
    _idle_spin_log_pkg=""
    _idle_spin_log_ts=0
    _idle_clean_rounds=0
    _idle_gps_pkg=""
    _idle_gps_streak=0
    _idle_gps_last_ts=0
    return 0
  fi
  [ "${_sc_off_since:-0}" -gt 0 ] && [ $((_id_now - _sc_off_since)) -ge 300 ] || return 0

  # 维度 A：息屏非前台未冻结后台单核空转（>=15% 持续 2 轮，即 >=10 分钟）
  _id_cur_snap=$(awk '{pid=FILENAME; sub(/.*\/proc\//,"",pid); sub(/\/stat/,"",pid); if (pid !~ /^[0-9]+$/) next; sub(/^[0-9]+ \(.*\) /,""); t=$12+$13; if (t>0) print pid, t}' /proc/[0-9]*/stat 2>/dev/null)
  if [ -n "$_idle_cpu_snap" ] && [ "${_idle_cpu_ts:-0}" -gt 0 ]; then
    _id_dt=$((_id_now - _idle_cpu_ts))
    if [ "$_id_dt" -ge 120 ]; then
      _id_cands=$(printf '%s\n---\n%s\n' "$_idle_cpu_snap" "$_id_cur_snap" | awk -v dt="$_id_dt" '
        $0=="---" { phase=1; next }
        phase==0 { t1[$1]=$2+0; next }
        {
          if (($1 in t1) && t1[$1] > 0) {
            d = ($2+0) - t1[$1]
            if (d > 0 && d <= dt * 850) {
              pct = int(d / dt)
              if (pct >= 15) print pct, $1
            }
          }
        }
      ' | sort -nr | head -n 6)
      _id_hit_pid=""; _id_hit_pkg=""; _id_hit_pct=0; _id_hit_kind="bg"
      _id_fgs_pid=""; _id_fgs_pkg=""; _id_fgs_pct=0
      while read -r _cpct _cpid; do
        case "$_cpid" in ''|*[!0-9]*) continue;; esac
        [ -d "/proc/$_cpid" ] || continue
        is_app_uid "$_cpid" >/dev/null || continue
        is_frozen_pid "$_cpid" && continue
        is_in_top_app_cgroup "$_cpid" && continue
        _cpkg=$(pkg_of "$_cpid")
        case "$_cpkg" in ''|*" "*) continue;; esac
        if is_foreground_service "$_cpid"; then
          if [ -z "$_id_fgs_pkg" ] && [ "$_cpct" -ge 25 ]; then
            _id_fgs_pid=$_cpid; _id_fgs_pkg=$_cpkg; _id_fgs_pct=$_cpct
          fi
          continue
        fi
        _id_hit_pid=$_cpid; _id_hit_pkg=$_cpkg; _id_hit_pct=$_cpct; _id_hit_kind="bg"
        break
      done <<EOF
$_id_cands
EOF
      if [ -z "$_id_hit_pkg" ] && [ -n "$_id_fgs_pkg" ] && ! in_voice_call; then
        _id_hit_pid=$_id_fgs_pid; _id_hit_pkg=$_id_fgs_pkg; _id_hit_pct=$_id_fgs_pct; _id_hit_kind="fgs"
      fi
      if [ -n "$_id_hit_pkg" ]; then
        _idle_clean_rounds=0
        if [ "$_id_hit_pkg" = "$_idle_spin_pkg" ]; then
          _idle_spin_streak=$((_idle_spin_streak + 1))
        else
          _idle_spin_pkg=$_id_hit_pkg
          _idle_spin_streak=1
          _idle_spin_vac_pkg=""
          _idle_spin_vac_val=""
        fi
        if [ "$_idle_spin_streak" -ge 2 ]; then
          if [ "$_idle_spin_vac_pkg" = "$_id_hit_pkg" ] && [ -n "$_idle_spin_vac_val" ]; then
            _id_vac=$_idle_spin_vac_val
          else
            _id_vac=$(classify_freeze_vacuum "$_id_hit_pkg")
            _idle_spin_vac_pkg=$_id_hit_pkg
            _idle_spin_vac_val=$_id_vac
          fi
          echo "pkg=$_id_hit_pkg pid=$_id_hit_pid cpu=$_id_hit_pct kind=$_id_hit_kind vacuum=$_id_vac span=$_id_dt streak=$_idle_spin_streak ts=$(date '+%m-%d %H:%M:%S')" > "$IDLE_SPIN_FLAG" 2>/dev/null
          if [ "$_idle_spin_log_pkg" != "$_id_hit_pkg" ] || [ "${_idle_spin_log_ts:-0}" -eq 0 ] || [ $((_id_now - ${_idle_spin_log_ts:-0})) -ge 1800 ]; then
            _idle_spin_log_pkg=$_id_hit_pkg
            _idle_spin_log_ts=$_id_now
            logx W "warn=idle_cpu_spin pid=$_id_hit_pid pkg=$_id_hit_pkg cpu=${_id_hit_pct}% kind=$_id_hit_kind vacuum=$_id_vac span=${_id_dt}s streak=$_idle_spin_streak msg=息屏未冻结持续空转_只读告警"
          fi
          if [ "$_idle_spin_streak" -ge 4 ]; then
            _id_n_last=0
            [ -r "$IDLE_SPIN_NOTIFY_TS" ] && IFS= read -r _id_n_last < "$IDLE_SPIN_NOTIFY_TS" 2>/dev/null
            case "$_id_n_last" in ''|*[!0-9]*) _id_n_last=0;; esac
            [ "$_id_now" -lt "$_id_n_last" ] && _id_n_last=0
            if [ "$_id_n_last" -eq 0 ] || [ $((_id_now - _id_n_last)) -ge 43200 ]; then
              echo "$_id_now" > "$IDLE_SPIN_NOTIFY_TS" 2>/dev/null
              notify_alert idle_spin "MemTonic: 息屏后台持续空转 ${_id_hit_pkg} (CPU ${_id_hit_pct}%, ${_id_vac})，可在 WebUI 查看详情"
            fi
          fi
        fi
      else
        _idle_spin_pkg=""
        _idle_spin_streak=0
        _idle_spin_vac_pkg=""
        _idle_spin_vac_val=""
        _idle_clean_rounds=$(( ${_idle_clean_rounds:-0} + 1 ))
        if [ "$_idle_clean_rounds" -ge 2 ] && [ -f "$IDLE_SPIN_FLAG" ]; then
          rm -f "$IDLE_SPIN_FLAG" 2>/dev/null
          logx I "act=idle_spin_cleared msg=连续2轮息屏无空转_自动解除息屏空转告警"
          update_module_desc
        fi
      fi
    fi
  fi
  _idle_cpu_snap=$_id_cur_snap
  _idle_cpu_ts=$_id_now

  # 维度 B：息屏高精度 GPS 定位持续占用（v2.0.14: 15m 节流 + 懒查 in_voice_call，持续 2 轮即 >=30m）
  if [ "${_idle_gps_last_ts:-0}" -eq 0 ] || [ $((_id_now - ${_idle_gps_last_ts:-0})) -ge 900 ]; then
    _idle_gps_last_ts=$_id_now
    _id_gps_info=$(idle_gps_active_culprit)
    if [ -n "$_id_gps_info" ] && ! in_voice_call; then
      set -- $_id_gps_info
      _id_gpkg=${1:-}; _id_gintv=${2:-HIGH}
      if [ "$_id_gpkg" = "$_idle_gps_pkg" ]; then
        _idle_gps_streak=$((_idle_gps_streak + 1))
      else
        _idle_gps_pkg=$_id_gpkg
        _idle_gps_streak=1
      fi
      if [ "$_idle_gps_streak" -ge 2 ]; then
        echo "pkg=$_id_gpkg interval=$_id_gintv streak=$_idle_gps_streak ts=$(date '+%m-%d %H:%M:%S')" > "$IDLE_GPS_FLAG" 2>/dev/null
        logx W "warn=idle_gps_hold pkg=$_id_gpkg interval=$_id_gintv streak=$_idle_gps_streak msg=息屏后台持续持有高精度GPS定位_只读告警"
      fi
    else
      _idle_gps_pkg=""
      _idle_gps_streak=0
      if [ -f "$IDLE_GPS_FLAG" ]; then
        rm -f "$IDLE_GPS_FLAG" 2>/dev/null
        logx I "act=idle_gps_cleared msg=息屏高频GPS已释放_自动解除告警"
        update_module_desc
      fi
    fi
  fi
  return 0
}

# scan_extreme_rogue: 高门槛极端 CPU+IO 熔断器（v2.0.13: 双 TSV 快照替代动态 eval，零 VmData 泄漏）
_rogue_track_remove() {
  _rtr_p=$1
  [ -f "$ROGUE_TRACK" ] || return 0
  awk -v p="$_rtr_p" '$1 != p' "$ROGUE_TRACK" > "$ROGUE_TRACK.t" 2>/dev/null
  if [ -s "$ROGUE_TRACK.t" ]; then
    mv "$ROGUE_TRACK.t" "$ROGUE_TRACK" 2>/dev/null
  else
    rm -f "$ROGUE_TRACK.t" "$ROGUE_TRACK" 2>/dev/null
  fi
}

scan_extreme_rogue() {
  _cur_rogue_ts=$1
  _time_span=$((_cur_rogue_ts - ${last_rogue_scan_ts:-$((_cur_rogue_ts - 180))}))
  [ "$_time_span" -le 0 ] && _time_span=180
  last_rogue_scan_ts=$_cur_rogue_ts

  _tinfo=$(get_top_app_info 2>/dev/null)
  _focus_pkg=""
  [ -n "$_tinfo" ] && _focus_pkg=${_tinfo#* }

  _cur_stats=$(awk '
    FNR==1 {
      pid=FILENAME; sub(/.*\/proc\//,"",pid); sub(/\/stat/,"",pid)
    }
    {
      sub(/^[0-9]+ \([^)]*\) /,"")
      if (pid ~ /^[0-9]+$/) print pid, $10+0, $12+$13+0
    }
  ' /proc/[0-9]*/stat 2>/dev/null)

  _snap_tmp="$ROGUE_SNAP.tmp.$$"
  printf '%s\n' "$_cur_stats" > "$_snap_tmp" 2>/dev/null

  if [ ! -s "$ROGUE_SNAP" ]; then
    mv "$_snap_tmp" "$ROGUE_SNAP" 2>/dev/null
    return 0
  fi

  _eval_lines=$(
    {
      echo "===SNAP==="
      cat "$ROGUE_SNAP" 2>/dev/null
      echo "===TRACK==="
      [ -r "$ROGUE_TRACK" ] && cat "$ROGUE_TRACK" 2>/dev/null
      echo "===CUR==="
      cat "$_snap_tmp" 2>/dev/null
    } | awk -v span="$_time_span" '
      $0=="===SNAP==="  { sec=1; next }
      $0=="===TRACK===" { sec=2; next }
      $0=="===CUR==="   { sec=3; next }
      sec==1 && NF>=3 { pt[$1]=$3+0; pf[$1]=$2+0; next }
      sec==2 && NF>=4 { hc[$1]=$2+0; lc[$1]=$3+0; rg[$1]=$4+0; next }
      sec==3 && NF>=3 {
        p=$1; flt=$2+0; ticks=$3+0
        if (!(p in pt)) next
        dt = ticks - pt[p]
        if (dt < 0) next
        df = flt - pf[p]
        pct = int(dt / span)
        is_r = (p in rg) ? rg[p] : 0
        if (is_r == 1 || pct >= 150) {
          h = (p in hc) ? hc[p] : 0
          l = (p in lc) ? lc[p] : 0
          print p, pct, df, h, l, is_r
        }
      }
    '
  )

  mv "$_snap_tmp" "$ROGUE_SNAP" 2>/dev/null

  _track_tmp="$ROGUE_TRACK.tmp.$$"
  : > "$_track_tmp" 2>/dev/null

  if [ -n "$_eval_lines" ]; then
    while read -r _p _cpu_pct _d_flt _hcnt _lcnt _is_r; do
      case "$_p" in ''|*[!0-9]*) continue;; esac
      [ -d "/proc/$_p" ] || continue

      if [ "$_is_r" = "1" ]; then
        _p_pkg=$(pkg_of "$_p")
        if [ "$_p_pkg" = "$_focus_pkg" ] || is_in_top_app_cgroup "$_p"; then
          restore_one_rogue "$_p" "$_p_pkg"
        elif [ "$_cpu_pct" -lt 30 ]; then
          _lcnt=$((_lcnt + 1))
          if [ "$_lcnt" -ge 2 ]; then
            restore_one_rogue "$_p" "$_p_pkg"
          else
            echo "$_p 0 $_lcnt 1" >> "$_track_tmp" 2>/dev/null
          fi
        else
          echo "$_p 0 0 1" >> "$_track_tmp" 2>/dev/null
        fi
        continue
      fi

      is_app_uid "$_p" >/dev/null || continue
      _p_pkg=$(pkg_of "$_p")
      case "$_p_pkg" in ''|*" "*) continue;; esac
      in_whitelist "$_p_pkg" && continue
      [ "$_p_pkg" = "$_focus_pkg" ] && continue
      is_in_top_app_cgroup "$_p" && continue
      is_foreground_service "$_p" && continue
      [ "$_d_flt" -gt 200 ] && continue

      _hcnt=$((_hcnt + 1))
      if [ "$_cpu_pct" -ge 350 ] || [ "$_hcnt" -ge 3 ]; then
        _orig_nice=$(nice_of "$_p")
        case "$_orig_nice" in ''|*[!0-9-]*) _orig_nice=0;; esac
        apply_rogue_mitigation "$_p" "$_p_pkg"
        echo "$_p $_orig_nice $_p_pkg" >> "$ROGUE_LST" 2>/dev/null
        echo "$_p 0 0 1" >> "$_track_tmp" 2>/dev/null
        logx W "event=cpu_rogue_intervene pid=$_p pkg=$_p_pkg cpu=${_cpu_pct}% majflt_delta=$_d_flt"
        update_module_desc
      else
        echo "$_p $_hcnt 0 0" >> "$_track_tmp" 2>/dev/null
      fi
    done <<EOF
$_eval_lines
EOF
  fi

  if [ -s "$_track_tmp" ]; then
    mv "$_track_tmp" "$ROGUE_TRACK" 2>/dev/null
  else
    rm -f "$_track_tmp" "$ROGUE_TRACK" 2>/dev/null
  fi

  if [ -s "$ROGUE_LST" ]; then
    _tmp_rl="$RUN/rogue_tmp_$$"
    while read -r _rpid _ron _rpkg; do
      if [ -d "/proc/$_rpid" ]; then
        echo "$_rpid $_ron $_rpkg" >> "$_tmp_rl" 2>/dev/null
      fi
    done < "$ROGUE_LST"
    if [ -s "$_tmp_rl" ]; then
      mv "$_tmp_rl" "$ROGUE_LST" 2>/dev/null
    else
      rm -f "$_tmp_rl" "$ROGUE_LST" 2>/dev/null
    fi
  fi
}

restore_one_rogue() {
  _rp=$1; _rpkg=$2
  [ -d "/proc/$_rp" ] || return 0
  _on=$(awk -v p="$_rp" '$1==p{print $2; exit}' "$ROGUE_LST" 2>/dev/null)
  case "$_on" in ''|*[!0-9-]*) _on=0;; esac
  _cn=$(nice_of "$_rp")
  case "$_cn" in ''|*[!0-9-]*) ;;
    *) renice -n $((_on - _cn)) -p "$_rp" >/dev/null 2>&1;;
  esac
  ionice -c 2 -n 4 -p "$_rp" 2>/dev/null
  if [ -f "$ROGUE_LST" ]; then
    grep -v "^$_rp " "$ROGUE_LST" > "$ROGUE_LST.t" 2>/dev/null && mv "$ROGUE_LST.t" "$ROGUE_LST" 2>/dev/null
  fi
  _rogue_track_remove "$_rp"
  logx I "act=rogue_restore pid=$_rp pkg=$_rpkg msg=高负载回落或切回前台_无损还原"
  update_module_desc
}

case "$1" in
once)
  if [ -d "$STORM_FLAG" ]; then
    logx W "event=maintenance_deferred reason=storm_active mode=once"
    echo "风暴护栏活动期，维护已拒绝（避免负优化）"; exit 1
  fi
  sync 2>/dev/null
  if ! maintenance once; then
    exit 1
  fi
  exit 0
  ;;
optimize)
  if [ -d "$STORM_FLAG" ]; then
    logx W "event=webui_optimize_rejected reason=storm_active"
    echo "风暴护栏活动期，优化已拒绝（避免负优化）。"
    exit 1
  fi
  sync 2>/dev/null
  _op_l=0
  for d in /proc/[0-9]*; do
    _op_p=${d##*/}
    is_app_uid "$_op_p" >/dev/null || continue
    _op_k=$(pkg_of "$_op_p"); [ "$_op_k" = "$LAUNCHER_PKG" ] || continue
    renice_tree "$_op_p" "$LAUNCHER_NICE" "$_op_k" 0
    _op_l=$((_op_l+1))
  done
  if screen_off; then
    if maintenance webui_optimize; then _op_c=完成; else _op_c=失败; fi
  else
    _op_c=跳过
    logx W "event=webui_optimize reason=screen_on msg=亮屏严禁压实防掉帧_GEMINI铁律"
  fi
  update_module_desc
  logx A "event=webui_optimize_end avail=$(avail_kb)KB launcher=$_op_l compact=$_op_c"
  if [ "$_op_c" = "跳过" ]; then
    echo "系统优化完成：Launcher 提权 ${_op_l} 个进程；内存压实跳过（亮屏防掉帧铁律，息屏后自动按需执行）；当前可用 $(avail_kb)KB。"
  else
    echo "系统优化完成：Launcher 提权 ${_op_l} 个进程；内存压实${_op_c}；当前可用 $(avail_kb)KB。"
  fi
  exit 0
  ;;
restart)
  sh "$0" stop
  sleep 2
  if [ -f "$MODDIR/service.sh" ]; then
    sh "$MODDIR/service.sh"
  else
    nohup sh "$0" >/dev/null 2>&1 &
  fi
  exit 0
  ;;
recycle_perfhal)
  if perfhal_recycle_now manual 1; then
    echo "PerfHAL 已平滑重建，请求池已释放。"
    exit 0
  else
    echo "PerfHAL 重建未生效，请检查状态。"
    exit 1
  fi
  ;;
cnss_diag_silence)
  rm -f "$CNSS_DIAG_KEEP_FLAG" 2>/dev/null
  _cd_s=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  if [ -z "$_cd_s" ]; then
    echo "当前设备无 vendor.cnss_diag 服务，无需处理。"
    exit 0
  fi
  if [ "$_cd_s" = "stopped" ] || cnss_diag_apply; then
    update_module_desc
    echo "已静音高通 Wi-Fi 诊断日志（vendor.cnss_diag 已停用，cnss-daemon 保持运行）。"
    exit 0
  else
    echo "停用 vendor.cnss_diag 未生效，当前状态：$(getprop init.svc.vendor.cnss_diag 2>/dev/null)"
    exit 1
  fi
  ;;
cnss_diag_restore)
  touch "$CNSS_DIAG_KEEP_FLAG" 2>/dev/null
  _cd_s=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
  if [ -z "$_cd_s" ]; then
    echo "当前设备无 vendor.cnss_diag 服务。"
    exit 0
  fi
  if cnss_diag_restore force; then
    update_module_desc
    echo "已恢复原厂 Wi-Fi 诊断日志服务（vendor.cnss_diag 运行中）。"
    exit 0
  else
    echo "恢复 vendor.cnss_diag 未生效，当前状态：$(getprop init.svc.vendor.cnss_diag 2>/dev/null)"
    exit 1
  fi
  ;;
vm_wmark_exp_off)
  vm_wmark_restore force
  update_module_desc
  echo "v2.0.9 已正式下线水线实验，当前保持原厂 vm.watermark_scale_factor=$(cat "$VM_WMARK_NODE" 2>/dev/null)。"
  exit 0
  ;;
zram_wbl_on)
  rm -f "$ZRAM_WBL_KEEP_FLAG" 2>/dev/null
  if ! zram_wbl_supported; then
    echo "当前设备未启用 RAM Plus 闪存回写（或内核不支持 writeback_limit），无需干预。"
    exit 0
  fi
  zram_wbl_apply
  update_module_desc
  echo "已启用 UFS 闪存护航（RAM Plus 回写限额=$(sysfs_int_read "$ZRAM_WBL_NODE" NA)，12GB 纯内存 zram 保持正常运行）。"
  exit 0
  ;;
zram_wbl_off)
  touch "$ZRAM_WBL_KEEP_FLAG" 2>/dev/null
  zram_wbl_restore force
  update_module_desc
  echo "已恢复原厂 RAM Plus 闪存回写配额（当前=$(sysfs_int_read "$ZRAM_WBL_NODE" NA)），并写入保持原厂偏好。"
  exit 0
  ;;
sync_vib_off)
  if sync_vib_set_off; then
    update_module_desc
    echo "已关闭通知同步震动（sync_vibration_with_notification=0），阻断 NMS 与 MediaProvider 级联死锁。"
    exit 0
  else
    echo "关闭通知同步震动未生效，请检查系统设置状态。"
    exit 1
  fi
  ;;
sync_vib_on)
  if sync_vib_restore force; then
    update_module_desc
    echo "已恢复三星原厂通知同步震动（sync_vibration_with_notification=1）。"
    exit 0
  else
    echo "恢复通知同步震动未生效，请检查系统设置状态。"
    exit 1
  fi
  ;;
stop)
  p=$(alive_pidfile "$PIDF" "memtonic")
  if [ -n "$p" ]; then
    kill "$p" 2>/dev/null
    sleep 1
    alive_pidfile "$PIDF" "memtonic" >/dev/null && kill -9 "$p" 2>/dev/null
  fi
  fs=$(alive_pidfile "$RUN/fluencyshield.pid" "fluency_shield")
  [ -n "$fs" ] && kill -9 "$fs" 2>/dev/null
  kill_verified_script "rmg_memtonic/scripts/memtonic.sh" KILL
  kill_verified_script "rmg_memtonic/scripts/fluency_shield.sh" KILL
  rm -f "$PIDF" "$GUARD_PIDF" "$RUN/fluencyshield.pid"
  restore_all_on_exit
  logx E "event=stop"
  update_module_desc
  echo "守护循环已停止，所有子进程已终止，所有状态已还原。"
  exit 0
  ;;
status)
  p=$(alive_pidfile "$PIDF" "memtonic")
  if [ -n "$p" ]; then
    echo "主守护：运行中 pid=$p"
  else
    echo "主守护：未运行"
    rm -f "$PIDF" 2>/dev/null
  fi
  fs=$(alive_pidfile "$RUN/fluencyshield.pid" "fluency_shield")
  if [ -n "$fs" ]; then
    echo "实时护盾：运行中 pid=$fs"
  else
    echo "实时护盾：未运行"
  fi
  echo "可用内存=$(avail_kb)KB  守护自身CPU=$(self_cpu_ms "$p")ms"
  echo "--- 最近日志 ---"
  tail -n 8 "$LOG" 2>/dev/null
  exit 0
  ;;
""|start)
  ;;
*)
  exit 1
  ;;
esac

# ---- 守护模式 ----
_existing=$(alive_pidfile "$PIDF" "memtonic")
if [ -n "$_existing" ]; then
  logx W "event=start_rejected reason=already_running pid=$_existing msg=请先stop再start"
  echo "已有实例运行中 (pid=$_existing)，请先执行 stop。"
  exit 1
fi
check_root_liveness
write_pidfile_st "$PIDF" "$$"
taskset -p 0f $$ >/dev/null 2>&1
logx E "event=start ver=$MT_VERSION pid=$$ mode=DualDaemon(memtonic+fluency_shield)"
boot_postmortem

# 启动初始化：检测并建立基线（v2.0.14: 单次 dumpsys rollback 复用）
_init_rb_cnt=$(rollback_enabling_count)
check_staged_rollback "$_init_rb_cnt"
env_baseline
check_rollback_disarm "$_init_rb_cnt"
storm_restore_pending session_start
rm -rf "$STORM_FLAG" "$PERFHAL_LOCK" 2>/dev/null
restore_all_rogue

_cur_boot_id=""
[ -r /proc/sys/kernel/random/boot_id ] && IFS= read -r _cur_boot_id < /proc/sys/kernel/random/boot_id 2>/dev/null
_prev_boot_id=""
[ -r "$RUN/boot_id.state" ] && IFS= read -r _prev_boot_id < "$RUN/boot_id.state" 2>/dev/null
if [ -n "$_cur_boot_id" ] && [ "$_cur_boot_id" != "$_prev_boot_id" ]; then
  echo "$_cur_boot_id" > "$RUN/boot_id.state" 2>/dev/null
  rm -f "$PERFHAL_RECYCLE_TS" "$PERFHAL_ALERT_TS" "$PERFHAL_TS_FILE" "$PERFHAL_PENDING_FLAG" "$MGLRU_TTL_ORIG" "$CNSS_DIAG_WAS_RUNNING" "$CPUCTL_SHARES_ORIG" "$VM_WMARK_ORIG" "$ZRAM_WBL_ORIG" "$THERMAL_FLAG" "$THERMAL_NOTIFY_TS" "$IDLE_SPIN_FLAG" "$IDLE_GPS_FLAG" "$ROLLBACK_NOTIFY_TS" "$IDLE_SPIN_NOTIFY_TS" 2>/dev/null
fi
[ -s "$PERFHAL_TS_FILE" ] || date '+%Y-%m-%d %H:%M:%S.000' > "$PERFHAL_TS_FILE" 2>/dev/null

# v2.0.5: 撤回 MGLRU 主动干预；若从 v2.0.4 升级残留 mglru_ttl.orig，启动即自动还原原厂基线 0
mglru_restore

# v2.0.6: 默认静音高通 Wi-Fi 调试日志写入服务 vendor.cnss_diag（仅当未设保留标志时执行，stop/卸载自动复原）
cnss_diag_apply

# v2.0.7: 拉开 cpuctl CFS 前后台时间片权重梯度（零轮询、不碰 uclamp、stop/卸载自动还原原值）
cpuctl_shares_apply

# v2.0.9: 正式撤回 watermark_scale_factor=60 实验；若从 v2.0.8 升级残留 vm_wmark.orig，启动即自动还原原厂 37
vm_wmark_restore force

# v2.0.9: 默认启用 UFS 闪存护航（将 RAM Plus writeback_limit 置 0，保留纯内存 zram 压缩池，stop/卸载自动复原）
zram_wbl_apply

# 启动即备份一次无障碍服务，确保自愈备份立即就绪
_a11y_init=$(settings get secure enabled_accessibility_services 2>/dev/null)
if [ -n "$_a11y_init" ] && [ "$_a11y_init" != "null" ]; then
  echo "$_a11y_init" > "$RUN/a11y.bak"
fi

# 启动即采集一次真实 Dalvik 堆水位，刷新卡片描述
ss_heap_probe startup
update_module_desc

# 仅拉起实时流畅护盾子进程（先启动子进程，再初始化主守护 FIFO 避免 fd 8 继承）
kill_verified_script "rmg_memtonic/scripts/fluency_shield.sh" KILL
nohup sh "$MODDIR/scripts/fluency_shield.sh" >/dev/null 2>&1 &
_fs_child=$!
write_pidfile_st "$RUN/fluencyshield.pid" "$_fs_child"
logx E "event=fluencyshield_launched pid=$_fs_child msg=实时流畅护盾已启动"
mt_sleep_init "$RUN/.mt_sleep.fifo"

# 初始化时间线变量
IFS='. ' read -r _init_ts _ < /proc/uptime 2>/dev/null
case "$_init_ts" in ''|*[!0-9]*) _init_ts=$(date +%s);; esac
last_health_ts=$_init_ts
last_ss_probe_ts=$_init_ts
last_perfhal_ts=$((_init_ts - 240))
[ "$last_perfhal_ts" -lt 0 ] && last_perfhal_ts=0
last_rogue_ts=$_init_ts
last_rogue_scan_ts=$_init_ts
last_compact_ts=0
last_compact_fail=$(compact_fail_now)
case "$last_compact_fail" in ''|*[!0-9]*) last_compact_fail=0;; esac
kswapd_growth_seen=0
_compact_skip_logged=0
_sc_off_since=0
last_kswapd_cpu=0
ss_heap_high_count=0
thermal_hot_streak=0
_th_last_log_ts=0
_th_last_log_temp=0
_idle_cpu_snap=""
_idle_cpu_ts=0
_idle_spin_pkg=""
_idle_spin_streak=0
_idle_spin_vac_pkg=""
_idle_spin_vac_val=""
_idle_spin_log_pkg=""
_idle_spin_log_ts=0
_idle_clean_rounds=0
_idle_gps_pkg=""
_idle_gps_streak=0
_idle_gps_last_ts=0
last_tick=""
rm -f "$THERMAL_FLAG" 2>/dev/null

last_sspid=$(pidof system_server 2>/dev/null); last_sspid=${last_sspid%% *}
touch "$DROPBOX_STATE" 2>/dev/null

# 主循环：亮屏 60 秒 / 息屏 300 秒零 fork 轻节拍
while true; do
  IFS='. ' read -r _loop_ts _ < /proc/uptime 2>/dev/null
  case "$_loop_ts" in ''|*[!0-9]*) _loop_ts=$(date +%s);; esac
  if screen_off; then
    [ "${_sc_off_since:-0}" -eq 0 ] && _sc_off_since=$_loop_ts
    mt_sleep 300
  else
    _sc_off_since=0
    _compact_skip_logged=0
    mt_sleep 60
  fi

  check_root_liveness
  IFS='. ' read -r now_s _ < /proc/uptime 2>/dev/null
  case "$now_s" in ''|*[!0-9]*) now_s=$(date +%s);; esac

  # ---------------------------------------------------------
  # 1. 每轮执行（60s/300s，全零 fork）
  # ---------------------------------------------------------
  # a. 软重启检测与自愈
  if [ -n "$last_sspid" ] && [ ! -d "/proc/$last_sspid" ]; then
    logx W "event=soft_reboot_detected old_sspid=$last_sspid msg=检测到system_server已重启"
    rm -f "$RUN"/*.flag "$RUN"/ss_heap.* 2>/dev/null
    capture_incident soft_reboot
    incident_cleanup
    sleep 15
    _new_sspid=$(pidof system_server 2>/dev/null); _new_sspid=${_new_sspid%% *}
    if [ -n "$_new_sspid" ]; then
      last_sspid=$_new_sspid
    fi
    # v2.0.10: 软重启后系统会立即重填 RAM Plus 日配额，此处抢先重锁（压窄空窗至 ~15s）
    zram_wbl_apply
    if [ -s "$RUN/a11y.bak" ]; then
      _saved_a11y=$(cat "$RUN/a11y.bak" 2>/dev/null)
      _cur_a11y=$(settings get secure enabled_accessibility_services 2>/dev/null)
      if [ -n "$_saved_a11y" ] && [ "$_cur_a11y" != "$_saved_a11y" ]; then
        settings put secure enabled_accessibility_services "$_saved_a11y" 2>/dev/null
        logx A "act=a11y_restored msg=软重启后无障碍服务已从备份自动恢复"
      fi
    fi
    ss_heap_probe soft_reboot_recover 2>/dev/null
    last_ss_probe_ts=$now_s
    storm_window soft_reboot
    update_module_desc
  fi

  if [ -z "$last_sspid" ] || [ ! -d "/proc/$last_sspid" ]; then
    _cur_ss=$(pidof system_server 2>/dev/null); _cur_ss=${_cur_ss%% *}
    [ -n "$_cur_ss" ] && last_sspid=$_cur_ss
  fi

  # b. Dropbox 崩溃感知（目录时间戳 0-fork 比对 + 严重崩溃白名单过滤）
  if [ -d "/data/system/dropbox" ]; then
    if [ ! -f "$DROPBOX_STATE" ]; then
      touch "$DROPBOX_STATE" 2>/dev/null
    elif [ "/data/system/dropbox" -nt "$DROPBOX_STATE" ]; then
      _hit_file=""
      for _f in $(ls -t /data/system/dropbox 2>/dev/null | grep -E '^(system_server_crash|system_server_watchdog|system_server_anr|SYSTEM_TOMBSTONE@|system_app_anr)' | head -n 10); do
        if [ -s "/data/system/dropbox/$_f" ] && [ "/data/system/dropbox/$_f" -nt "$DROPBOX_STATE" ]; then
          _hit_file="$_f"
          break
        fi
      done
      if [ -n "$_hit_file" ]; then
        _is_hal_dump=0
        case "$_hit_file" in
          SYSTEM_TOMBSTONE@*)
            _tb_hdr=""
            case "$_hit_file" in
              *.gz) _tb_hdr=$(gzip -dc "/data/system/dropbox/$_hit_file" 2>/dev/null | head -n 45) ;;
              *) _tb_hdr=$(head -n 45 "/data/system/dropbox/$_hit_file" 2>/dev/null) ;;
            esac
            if printf '%s\n' "$_tb_hdr" | grep -q 'signal 35 (<debuggerd signal>)' && ! printf '%s\n' "$_tb_hdr" | grep -qE 'Fatal signal|signal [0-9]+ \(SIG(ABRT|SEGV|BUS|ILL|FPE|SYS|TRAP)'; then
              _is_hal_dump=1
            fi
            ;;
        esac
        if [ "$_is_hal_dump" -eq 1 ]; then
          logx W "warn=hal_dump msg=Dropbox非致命HAL堆栈_${_hit_file}"
        else
          logx E "event=crash_detected msg=Dropbox严重事件_${_hit_file}"
          update_module_desc
        fi
      fi
      touch "$DROPBOX_STATE" 2>/dev/null
    fi
  fi

  # c. 0-fork 只读温控巡检（>=42.0°C 或 SIOP 限流时定位最高 CPU 负载进程并通知）
  thermal_sentinel "$now_s"

  # d. v2.0.10: 0-fork UFS 闪存护航搭车复检（稳态仅内置 read 1 个 sysfs 整数，0 新增唤醒防跨日重填）
  zram_wbl_apply

  # e. v2.0.11: 息屏隐性耗电与“冻结真空”只读哨兵（亮屏 0-fork 跳过，息屏 >=5m 搭车 300s 节拍）
  idle_drain_sentinel "$now_s"

  # ---------------------------------------------------------
  # 2. 每 3 分钟（仅亮屏且非 CAMERA_ACTIVE_FLAG 时）：极端 CPU+IO 熔断器
  # ---------------------------------------------------------
  if [ $((now_s - last_rogue_ts)) -ge 180 ]; then
    last_rogue_ts=$now_s
    if ! screen_off && [ ! -f "$CAMERA_ACTIVE_FLAG" ]; then
      scan_extreme_rogue "$now_s"
    fi
  fi

  # ---------------------------------------------------------
  # 2b. 高通 PerfHAL 耗尽哨兵（v2.0.14: 亮屏 600s 增量扫描；息屏跳过 logcat，仅 0-fork 检查待重建标志）
  # ---------------------------------------------------------
  if screen_off; then
    [ -f "$PERFHAL_PENDING_FLAG" ] && perfhal_sentinel "$now_s"
  elif [ $((now_s - last_perfhal_ts)) -ge 600 ]; then
    last_perfhal_ts=$now_s
    perfhal_sentinel "$now_s"
  fi

  # ---------------------------------------------------------
  # 3. Dalvik Java 堆只读预警与回滚检测（v2.0.14: 亮屏 30m / 息屏 2h 门控 + 单次 dumpsys rollback 复用）
  # ---------------------------------------------------------
  _ss_intv=1800
  screen_off && _ss_intv=7200
  if [ $((now_s - last_ss_probe_ts)) -ge "$_ss_intv" ] && [ ! -f "$CAMERA_ACTIVE_FLAG" ]; then
    last_ss_probe_ts=$now_s
    ss_heap_probe 30min
    _cur_heap=$(cat "$SS_HEAP_KB_FILE" 2>/dev/null)
    case "$_cur_heap" in ''|*[!0-9]*) _cur_heap=0;; esac
    _rb_cnt=$(rollback_enabling_count)
    _rb_checked_this_round=0
    if [ "$_cur_heap" -ge 450560 ]; then
      ss_heap_high_count=$((ss_heap_high_count + 1))
      if [ "$ss_heap_high_count" -ge 2 ]; then
        _rb_checked_this_round=1
        if [ "$_rb_cnt" -eq 0 ]; then
          [ -f "$RUN/reboot_suppressed.flag" ] && rm -f "$RUN/reboot_suppressed.flag" 2>/dev/null
          echo "advised=$(date '+%m-%d %H:%M:%S') reason=ss_heap_high heap_kb=$_cur_heap" > "$RUN/soft_reboot_advised.flag" 2>/dev/null
          notify_alert advise "MemTonic: system_server Java堆持续过高($(( _cur_heap / 1024 ))MB)——建议择机手动软重启"
          logx W "warn=ss_heap_high heap_kb=$_cur_heap streak=$ss_heap_high_count suggest=soft_reboot"
        else
          echo "heap_kb=$_cur_heap rollback_count=$_rb_cnt ts=$(date '+%m-%d %H:%M:%S')" > "$RUN/reboot_suppressed.flag" 2>/dev/null
          logx W "warn=ss_heap_high heap_kb=$_cur_heap note=suppressed_due_to_rollback"
        fi
      fi
    else
      ss_heap_high_count=0
      if [ -f "$RUN/soft_reboot_advised.flag" ]; then
        case "$(cat "$RUN/soft_reboot_advised.flag" 2>/dev/null)" in
          *reason=ss_heap_high*)
            rm -f "$RUN/soft_reboot_advised.flag" 2>/dev/null
            logx I "act=ss_heap_recovered heap_kb=$_cur_heap msg=Java堆回落_软重启建议已撤除"
            ;;
        esac
      fi
    fi
    [ "$_rb_checked_this_round" -eq 0 ] && check_staged_rollback "$_rb_cnt"
    check_rollback_disarm "$_rb_cnt"
  fi

  # ---------------------------------------------------------
  # 4. 每 60 分钟：无障碍自愈备份 + health_snap + description
  # ---------------------------------------------------------
  if [ $((now_s - last_health_ts)) -ge 3600 ]; then
    last_health_ts=$now_s
    a11y=$(settings get secure enabled_accessibility_services 2>/dev/null)
    if [ -n "$a11y" ] && [ "$a11y" != "null" ]; then
      echo "$a11y" > "$RUN/a11y.bak"
    fi

    sw=$(awk '/^SwapTotal/{t=$2}/^SwapFree/{f=$2}END{print t-f}' /proc/meminfo 2>/dev/null)
    ks_pid=$(pgrep -x kswapd0 2>/dev/null | head -n 1)
    if [ -n "$ks_pid" ]; then
      new_kswapd_cpu=$(self_cpu_ms "$ks_pid")
      if [ -n "$new_kswapd_cpu" ] && [ "${last_kswapd_cpu:-0}" -gt 0 ]; then
        ks_delta=$((new_kswapd_cpu - last_kswapd_cpu))
        logx S "health_snap avail_kb=$(avail_kb) swap_used=${sw}KB psi_cpu=$(psi_val cpu some) psi_mem=$(psi_val memory some) psi_io=$(psi_val io some) kswapd_pid=$ks_pid kswapd_delta_ms=$ks_delta"
        if [ "$ks_delta" -ge 90000 ]; then
          kswapd_growth_seen=1
          logx W "warn=kswapd_growth delta_ms=$ks_delta msg=换页风暴实锤_严禁亮屏压实防allocstall"
        fi
      else
        logx S "health_snap avail_kb=$(avail_kb) swap_used=${sw}KB psi_cpu=$(psi_val cpu some) psi_mem=$(psi_val memory some) psi_io=$(psi_val io some) kswapd_pid=$ks_pid kswapd_delta_ms=NA"
      fi
      last_kswapd_cpu=${new_kswapd_cpu:-0}
    fi
    cnss_diag_apply
    cpuctl_shares_apply
    zram_wbl_apply
    update_module_desc
    incident_cleanup
    today=$(date '+%Y%m%d')
    if [ "$today" != "$last_tick" ]; then
      last_tick=$today
      log "[tick] 存活检查 avail=$(avail_kb)KB"
    fi
  fi

  # 息屏深度碎片整理（连续息屏>=30min + 冷却>=6h + 碎片/换页承压 + Swap>=4GB + 物理空闲门槛）
  idle_compact_maybe "$now_s"
done
