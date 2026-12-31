#!/system/bin/sh
# fluency_shield.sh —— RMG MemTonic v2.0.14 实时护盾 (Universal Camera Guard + 息屏PerfHAL秒修 + FR-9极高阈值开关 + Screenshot Sentinel)
#
# v2.0.14 极速省电重构：
# 1. 热循环淘汰 alive_pidfile 的 grep+awk 双 fork，改为 0-fork /proc/$_main_pid 检查 + 60s 0-fork pid_starttime_fast 校验；
# 2. 息屏空闲休眠由 25s 拉长至 60s（sleep 5 + sleep 55），仍保持锁屏 5s 内秒修 PerfHAL 与相机自动收尾；
# 3. 相机护航改为 2-tick 防抖（_delta >= 10 连续 2 轮），过滤人脸解锁瞬态尖峰并移除 camera_guard_off 的高频 update_module_desc。

_fs_self_dir=${0%/*}
[ "$_fs_self_dir" = "$0" ] && _fs_self_dir="/data/adb/modules/rmg_memtonic/scripts"
if [ -f "$_fs_self_dir/mt_lib.sh" ]; then
  . "$_fs_self_dir/mt_lib.sh"
else
  . "/data/adb/modules/rmg_memtonic/scripts/mt_lib.sh"
fi
write_pidfile_st "$RUN/fluencyshield.pid" "$$"
taskset -p 0f $$ >/dev/null 2>&1
logx E "event=fluency_shield_start ver=$MT_VERSION msg=UniversalCameraGuard+FR-9+ScreenshotSentinel"

is_boosting=0
shield_cooldown_until=0   # 护盾冷却截止时间戳（单调秒）
cam_state=0               # 0=相机空闲, 1=相机激活
_cam_active_rounds=0
_cam_idle_rounds=0
_last_cam_ticks=0
_cam_prov_pid=""
_tick_ts=0

# v2.0.14: 启动缓存主守护 pid:starttime，热循环全 0-fork 存活检查
_main_raw=""
[ -r "$PIDF" ] && IFS= read -r _main_raw < "$PIDF" 2>/dev/null
_main_pid=${_main_raw%%:*}
_main_st=""
case "$_main_raw" in *:*) _main_st=${_main_raw#*:};; esac
_last_alive_chk=0

# FR-S: 截屏目录初始化
sc_dir=""
for _d in "/sdcard/DCIM/Screenshots" "/sdcard/Pictures/Screenshots" "/storage/emulated/0/DCIM/Screenshots"; do
  [ -d "$_d" ] && { sc_dir="$_d"; break; }
done
sc_prev_count=0
if [ -n "$sc_dir" ]; then
  touch "$RUN/sc_dir.ref" 2>/dev/null
  sc_prev_count=$(ls "$sc_dir" 2>/dev/null | wc -l)
fi

# 启动自愈：上一轮异常残留还原
shield_fg_restore
rm -f "$CAMERA_ACTIVE_FLAG" "$SCREENSHOT_ACTIVE_FLAG" "$RUN/screenshot_fg.bak" 2>/dev/null

while true; do
  sleep 5
  IFS='. ' read -r _tick_ts _ < /proc/uptime 2>/dev/null
  case "$_tick_ts" in ''|*[!0-9]*) _tick_ts=$(date +%s);; esac

  # v2.0.14: 0-fork 主守护存活校验（每轮仅判 /proc/$_main_pid，每 60s 0-fork 校验 starttime）
  if [ -z "$_main_pid" ]; then
    [ -r "$PIDF" ] && IFS= read -r _main_raw < "$PIDF" 2>/dev/null
    _main_pid=${_main_raw%%:*}
    case "$_main_raw" in *:*) _main_st=${_main_raw#*:};; *) _main_st="";; esac
  fi
  [ -n "$_main_pid" ] && [ -d "/proc/$_main_pid" ] || break
  if [ $((_tick_ts - _last_alive_chk)) -ge 60 ]; then
    _last_alive_chk=$_tick_ts
    if [ -n "$_main_st" ]; then
      pid_starttime_fast "$_main_pid" && [ "$_PSF_OUT" = "$_main_st" ] || break
    else
      main_daemon_alive || break
    fi
  fi

  # 息屏判定（0-fork 优先读取背光面板亮度）
  _idle_screen=0
  if screen_off; then
    _idle_screen=1
  fi

  # v2.0.4 P0 修复：息屏瞬间自动收尾未退出的相机护航，杜绝 camera_active.flag 滞留数小时
  if [ "$_idle_screen" -eq 1 ]; then
    _cam_active_rounds=0
    if [ "$cam_state" -eq 1 ]; then
      cam_state=0
      _cam_idle_rounds=0
      rm -f "$CAMERA_ACTIVE_FLAG" 2>/dev/null
      [ -n "$_cam_prov_pid" ] && [ -d "/proc/$_cam_prov_pid" ] && ionice -c 2 -n 4 -p "$_cam_prov_pid" 2>/dev/null
      logx A "act=camera_guard_off pid=${_cam_prov_pid:-NA} reason=screen_off msg=息屏自动收尾_provider还原至prio4"
    fi
  fi

  # v2.0.4 P1 特性：息屏 5 秒内接管 perfhal_pending.flag，确认稳定息屏且非通话后平滑清池
  if [ "$_idle_screen" -eq 1 ] && [ -f "$PERFHAL_PENDING_FLAG" ] && [ ! -f "$CAMERA_ACTIVE_FLAG" ]; then
    sleep 2
    if screen_off && [ ! -f "$CAMERA_ACTIVE_FLAG" ] && ! in_voice_call; then
      perfhal_recycle_now screen_off_fast 0
    fi
  fi

  # v2.0.14: 息屏深度短路休眠（0 fork，总节拍 5+55=60s，彻底切断息屏无效轮询）
  if [ "$_idle_screen" -eq 1 ] && [ "$cam_state" -eq 0 ] && [ "$is_boosting" -eq 0 ] && [ ! -f "$SCREENSHOT_ACTIVE_FLAG" ]; then
    sleep 55
    continue
  fi

  # =========================================================
  # 1. Universal Camera Guard (0-fork 全域硬件相机护航)
  # =========================================================
  if [ "$_idle_screen" -eq 0 ]; then
    if [ -z "$_cam_prov_pid" ] || [ ! -d "/proc/$_cam_prov_pid" ]; then
      _cam_prov_pid=$(pidof vendor.samsung.hardware.camera.provider-service_64 2>/dev/null)
      _cam_prov_pid=${_cam_prov_pid%% *}
    fi
    _delta=0
    if [ -n "$_cam_prov_pid" ] && [ -r "/proc/$_cam_prov_pid/stat" ]; then
      if read -r _a _b _c _d _e _f _g _h _i _j _k _l _m _ut _st _rest < "/proc/$_cam_prov_pid/stat" 2>/dev/null; then
        case "${_ut:-}${_st:-}" in
          ''|*[!0-9]*) ;;
          *)
            _cam_tot=$(( _ut + _st ))
            if [ "${_last_cam_ticks:-0}" -gt 0 ]; then
              _delta=$(( _cam_tot - _last_cam_ticks ))
              [ "$_delta" -lt 0 ] && _delta=0
            fi
            _last_cam_ticks=$_cam_tot
            ;;
        esac
      fi
    fi

    if [ "$_delta" -ge 10 ]; then
      _cam_idle_rounds=0
      if [ "$cam_state" -eq 0 ]; then
        _cam_active_rounds=$(( ${_cam_active_rounds:-0} + 1 ))
        if [ "$_cam_active_rounds" -ge 2 ]; then
          cam_state=1
          _cam_active_rounds=0
          touch "$CAMERA_ACTIVE_FLAG" 2>/dev/null
          ionice -c 2 -n 0 -p "$_cam_prov_pid" 2>/dev/null
          logx A "act=camera_guard_on pid=$_cam_prov_pid delta=$_delta msg=全域相机激活_provider提权至prio0"
        fi
      fi
    else
      _cam_active_rounds=0
      if [ "$cam_state" -eq 1 ]; then
        _cam_idle_rounds=$(( ${_cam_idle_rounds:-0} + 1 ))
        if [ "$_cam_idle_rounds" -ge 3 ]; then
          cam_state=0
          _cam_idle_rounds=0
          rm -f "$CAMERA_ACTIVE_FLAG" 2>/dev/null
          ionice -c 2 -n 4 -p "$_cam_prov_pid" 2>/dev/null
          logx A "act=camera_guard_off pid=$_cam_prov_pid msg=全域相机退出_provider还原至prio4"
        fi
      fi
    fi
  fi

  # =========================================================
  # 2. FR-S Screenshot Sentinel (0-fork 目录时间戳检测，仅保留避让标志，不抢占官方前台调度)
  # =========================================================
  if [ -n "$sc_dir" ] && [ "$_idle_screen" -eq 0 ]; then
    if [ "$sc_dir" -nt "$RUN/sc_dir.ref" ]; then
      touch "$RUN/sc_dir.ref" 2>/dev/null
      sc_cur_count=$(ls "$sc_dir" 2>/dev/null | wc -l)
      if [ "$sc_cur_count" -gt "$sc_prev_count" ]; then
        sc_prev_count=$sc_cur_count
        _sc_was_active=0
        [ -f "$SCREENSHOT_ACTIVE_FLAG" ] && _sc_was_active=1
        touch "$SCREENSHOT_ACTIVE_FLAG" 2>/dev/null
        echo $((_tick_ts + 30)) > "$SCREENSHOT_END_TS" 2>/dev/null
        if [ "$_sc_was_active" -eq 0 ]; then
          logx A "act=screenshot_sentinel_on msg=检测到新截屏_启动压实避让窗口"
        fi
      else
        sc_prev_count=$sc_cur_count
      fi
    fi
  fi

  if [ -f "$SCREENSHOT_ACTIVE_FLAG" ]; then
    _sc_end=0
    [ -r "$SCREENSHOT_END_TS" ] && read -r _sc_end < "$SCREENSHOT_END_TS" 2>/dev/null
    case "$_sc_end" in ''|*[!0-9]*) _sc_end=0;; esac
    if [ "$_tick_ts" -ge "$_sc_end" ]; then
      rm -f "$SCREENSHOT_ACTIVE_FLAG" "$SCREENSHOT_END_TS" "$RUN/screenshot_fg.bak" 2>/dev/null
      logx A "act=screenshot_sentinel_off msg=截屏避让窗口结束"
    fi
  fi

  # =========================================================
  # 3. FR-9 Foreground Shield (默认关闭的极高阈值应急开关；顺应三星 /top-app + /sf 官方调度)
  # =========================================================
  if [ "$_idle_screen" -ne 0 ] || [ ! -f "$FR9_EXTREME_FLAG" ]; then
    continue
  fi
  if [ "$_tick_ts" -lt "$shield_cooldown_until" ]; then
    continue
  fi

  # 零 fork 读取 memory 与 cpu pressure
  psi_mem_int=0
  if [ -r /proc/pressure/memory ]; then
    while IFS= read -r _line; do
      case "$_line" in
        some*)
          _val=${_line#*avg10=}; _val=${_val%% *}
          _int=${_val%%.*}; _dec=${_val#*.}
          _d1=${_dec:0:1}; _d2=${_dec:1:1}
          [ -z "$_d1" ] && _d1=0; [ -z "$_d2" ] && _d2=0
          psi_mem_int=$(( _int * 100 + _d1 * 10 + _d2 ))
          break
          ;;
      esac
    done < /proc/pressure/memory
  fi

  psi_cpu_int=0
  if [ -r /proc/pressure/cpu ]; then
    while IFS= read -r _line; do
      case "$_line" in
        some*)
          _val=${_line#*avg10=}; _val=${_val%% *}
          _int=${_val%%.*}; _dec=${_val#*.}
          _d1=${_dec:0:1}; _d2=${_dec:1:1}
          [ -z "$_d1" ] && _d1=0; [ -z "$_d2" ] && _d2=0
          psi_cpu_int=$(( _int * 100 + _d1 * 10 + _d2 ))
          break
          ;;
      esac
    done < /proc/pressure/cpu
  fi

  # 极高应急门槛：mem PSI >= 3500 (35.00%) 或 cpu PSI >= 6000 (60.00%)
  if [ "$psi_mem_int" -ge 3500 ] || [ "$psi_cpu_int" -ge 6000 ]; then
    is_boosting=1
    _tinfo=$(get_top_app_info 2>/dev/null)
    fg_pid=""; fg_pkg=""
    if [ -n "$_tinfo" ]; then
      fg_pid=${_tinfo%% *}
      fg_pkg=${_tinfo#* }
    fi

    # 1. 提权 SurfaceFlinger 至 -10（严禁 -15）
    sf_pid=$(pidof surfaceflinger 2>/dev/null); sf_pid=${sf_pid%% *}
    sf_orig=""
    if [ -n "$sf_pid" ] && [ -d "/proc/$sf_pid" ]; then
      sf_orig=$(nice_of "$sf_pid")
      case "$sf_orig" in ''|*[!0-9-]*) sf_orig=0;; esac
      if [ "$sf_orig" -gt -10 ]; then
        renice -n $((-10 - sf_orig)) -p "$sf_pid" >/dev/null 2>&1
      fi
    fi

    # 2. 精准提权前台 App 主线程与 RenderThread 至 -10（严禁 -15）
    rt_tid=""
    fg_orig=""
    rt_orig=""
    if [ -n "$fg_pid" ] && [ -d "/proc/$fg_pid" ]; then
      fg_orig=$(nice_of "$fg_pid")
      case "$fg_orig" in ''|*[!0-9-]*) fg_orig=0;; esac
      if [ "$fg_orig" -gt -10 ]; then
        renice -n $((-10 - fg_orig)) -p "$fg_pid" >/dev/null 2>&1
      fi

      # 0-fork 读取 comm 查找 RenderThread
      for _tid_p in /proc/$fg_pid/task/*; do
        _t="${_tid_p##*/}"
        case "$_t" in ''|*[!0-9]*) continue;; esac
        _tcomm=""
        read -r _tcomm < "$_tid_p/comm" 2>/dev/null
        if [ "$_tcomm" = "RenderThread" ]; then
          rt_tid=$_t
          rt_orig=$(nice_of "$rt_tid")
          case "$rt_orig" in ''|*[!0-9-]*) rt_orig=0;; esac
          if [ "$rt_orig" -gt -10 ]; then
            renice -n $((-10 - rt_orig)) -p "$rt_tid" >/dev/null 2>&1
          fi
          break
        fi
      done
      logx W "event=shield_activate psi_mem=$psi_mem_int psi_cpu=$psi_cpu_int pkg=$fg_pkg pid=$fg_pid msg=系统高压_温和护航主线程与渲染线程至-10"
    fi

    : > "$RUN/shield_fg.bak" 2>/dev/null
    [ -n "$sf_pid" ] && [ -n "$sf_orig" ] && echo "sf $sf_pid $sf_orig" >> "$RUN/shield_fg.bak" 2>/dev/null
    [ -n "$fg_pid" ] && [ -n "$fg_orig" ] && echo "fg $fg_pid $fg_orig" >> "$RUN/shield_fg.bak" 2>/dev/null
    [ -n "$rt_tid" ] && [ -n "$rt_orig" ] && echo "rt $rt_tid $rt_orig" >> "$RUN/shield_fg.bak" 2>/dev/null

    sleep 15

    # 差值还原
    if [ -n "$sf_pid" ] && [ -n "$sf_orig" ] && [ -d "/proc/$sf_pid" ]; then
      sf_cur=$(nice_of "$sf_pid")
      case "$sf_cur" in ''|*[!0-9-]*) ;;
        *) renice -n $((sf_orig - sf_cur)) -p "$sf_pid" >/dev/null 2>&1;; esac
    fi
    if [ -n "$fg_pid" ] && [ -n "$fg_orig" ]; then
      if [ -d "/proc/$fg_pid" ]; then
        fg_cur=$(nice_of "$fg_pid")
        case "$fg_cur" in ''|*[!0-9-]*) ;;
          *) renice -n $((fg_orig - fg_cur)) -p "$fg_pid" >/dev/null 2>&1;; esac
        if [ -n "$rt_tid" ] && [ -n "$rt_orig" ] && [ -d "/proc/$fg_pid/task/$rt_tid" ]; then
          rt_cur=$(nice_of "$rt_tid")
          case "$rt_cur" in ''|*[!0-9-]*) ;;
            *) renice -n $((rt_orig - rt_cur)) -p "$rt_tid" >/dev/null 2>&1;; esac
        fi
        logx I "event=shield_deactivate pkg=$fg_pkg msg=高压回落_精准还原全部特权"
      else
        logx I "event=shield_deactivate pkg=${fg_pkg:-NA} msg=进程已退出_残留已清场"
      fi
      update_module_desc
    fi
    rm -f "$RUN/shield_fg.bak" 2>/dev/null

    is_boosting=0
    _now_ts=0
    IFS='. ' read -r _now_ts _ < /proc/uptime 2>/dev/null
    case "$_now_ts" in ''|*[!0-9]*) _now_ts=$_tick_ts;; esac
    shield_cooldown_until=$((_now_ts + 30))
  fi
done

# 退出清场
shield_fg_restore
if [ "$cam_state" -eq 1 ] && [ -n "$_cam_prov_pid" ]; then
  ionice -c 2 -n 4 -p "$_cam_prov_pid" 2>/dev/null
fi
rm -f "$RUN/fluencyshield.pid" "$CAMERA_ACTIVE_FLAG" "$SCREENSHOT_ACTIVE_FLAG" "$RUN/screenshot_fg.bak" 2>/dev/null
exit 0
