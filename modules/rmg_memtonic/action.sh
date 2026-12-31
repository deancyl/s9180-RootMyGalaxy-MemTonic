#!/system/bin/sh
# RMG MemTonic KernelSU Action Script
# 点击 KernelSU 管理器卡片中的【执行】按钮时呼出

MODDIR=${0%/*}
[ -d "$MODDIR" ] || MODDIR="/data/adb/modules/rmg_memtonic"

_MT_VER=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2)
_MT_VER="${_MT_VER:-v2.0.15}"
echo "=========================================="
echo "  RMG MemTonic 内存与异常守护 ${_MT_VER}"
echo "=========================================="
echo ""

echo "[1] 守护进程状态:"
for _pair in "memtonic:memtonic.pid:memtonic.sh" "fluency_shield:fluencyshield.pid:fluency_shield.sh"; do
  _name=${_pair%%:*}
  _rest=${_pair#*:}
  _pf=${_rest%%:*}
  _pat=${_rest#*:}
  _raw=$(cat "$MODDIR/run/$_pf" 2>/dev/null)
  _p=${_raw%%:*}
  _ok=0
  if [ -n "$_p" ] && [ -d "/proc/$_p" ] && grep -q "$_pat" "/proc/$_p/cmdline" 2>/dev/null; then
    case "$_raw" in
      *:*)
        _st=${_raw#*:}
        _cst=$(awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$_p/stat" 2>/dev/null)
        [ -n "$_st" ] && [ "$_cst" = "$_st" ] && _ok=1
        ;;
      *) _ok=1 ;;
    esac
  fi
  if [ "$_ok" -eq 1 ]; then
    echo "  * $_name: 运行中 (PID $_p)"
  else
    echo "  * $_name: 未运行"
  fi
done
echo ""

echo "[2] 内存与系统指标:"
avail=$(awk '/^MemAvailable:/{print int($2/1024)}' /proc/meminfo 2>/dev/null)
swap_t=$(awk '/^SwapTotal:/{print int($2/1024)}' /proc/meminfo 2>/dev/null)
swap_f=$(awk '/^SwapFree:/{print int($2/1024)}' /proc/meminfo 2>/dev/null)
echo "  * 可用内存: ${avail:-NA} MB"
if [ -n "$swap_t" ] && [ -n "$swap_f" ]; then
  echo "  * Swap已用: $((swap_t - swap_f)) MB / ${swap_t} MB"
fi

ss_pid=$(pidof system_server); ss_pid=${ss_pid%% *}
if [ -n "$ss_pid" ]; then
  ss_heap=$(awk '
    $2 == "rw-p" || $2 == "r--p" || $2 == "r-xp" || $2 == "---p" || $2 == "rw-s" || $2 == "r--s" {
      in_j = (index($0, "[anon:dalvik-") > 0 && ($0 ~ /\[anon:dalvik-(main space|.*large object space|non moving space|zygote space)\]/))
      next
    }
    in_j {
      if ($1 == "Pss:") p += $2
      else if ($1 == "SwapPss:") s += $2
    }
    END { print int((p + s + 0)/1024) }
  ' "/proc/$ss_pid/smaps" 2>/dev/null)
  echo "  * system_server Dalvik堆: ${ss_heap:-NA} MB (PID $ss_pid)"
fi
echo ""

echo "[3] VM 与官方调度协同状态:"
echo "  * MGLRU min_ttl_ms: $(cat /sys/kernel/mm/lru_gen/min_ttl_ms 2>/dev/null) ms (原厂策略，不干预)"
_cd_svc=$(getprop init.svc.vendor.cnss_diag 2>/dev/null)
if [ "$_cd_svc" = "stopped" ]; then
  echo "  * Wi-Fi 诊断日志 (cnss_diag): 已静音 (stopped，cnss-daemon 正常运行)"
elif [ "$_cd_svc" = "running" ]; then
  echo "  * Wi-Fi 诊断日志 (cnss_diag): 原厂运行中 (running)"
else
  echo "  * Wi-Fi 诊断日志 (cnss_diag): 当前机型无此服务"
fi
echo "  * CFS 前后台权重 (cpu.shares): top-app=$(cat /dev/cpuctl/top-app/cpu.shares 2>/dev/null) / fg-boost=$(cat /dev/cpuctl/foreground-boost/cpu.shares 2>/dev/null) / bg=$(cat /dev/cpuctl/background/cpu.shares 2>/dev/null)"
[ -f "$MODDIR/run/perfhal_pending.flag" ] && echo "  * PerfHAL 请求池: 已耗尽 (锁屏5秒内自动重建)" || echo "  * PerfHAL 请求池: 正常 (PID $(pidof vendor.qti.hardware.perf-hal-service 2>/dev/null | awk '{print $1}'))"
[ -f "$MODDIR/run/fr9_extreme.enable" ] && echo "  * FR-9 极端应急护盾: 已开启 (mem>=35% / cpu>=60%)" || echo "  * FR-9 极端应急护盾: 关闭 (顺应三星官方调度)"
_bt=$(cat /sys/class/power_supply/battery/temp 2>/dev/null); _bs=$(cat /sys/class/power_supply/battery/siop_level 2>/dev/null)
case "$_bt" in ''|*[!0-9]*) _bt_s="NA";; *) _bt_s="$(( _bt / 10 )).$(( _bt % 10 ))°C";; esac
echo "  * 电池温控状态: ${_bt_s} | SIOP 限流级别: ${_bs:-NA}%"
[ -f "$MODDIR/run/thermal_alert.flag" ] && echo "  * 过热告警: 激活中 ($(cat "$MODDIR/run/thermal_alert.flag" 2>/dev/null))"
_wm=$(cat /proc/sys/vm/watermark_scale_factor 2>/dev/null)
echo "  * watermark_scale_factor: ${_wm:-NA} (原厂策略，不干预) | swappiness: $(cat /proc/sys/vm/swappiness 2>/dev/null) | page-cluster: $(cat /proc/sys/vm/page-cluster 2>/dev/null)"
_zbd=$(cat /sys/block/zram0/backing_dev 2>/dev/null)
if [ -n "$_zbd" ] && [ "$_zbd" != "none" ] && [ -r /sys/block/zram0/writeback_limit ]; then
  _zwbl=$(cat /sys/block/zram0/writeback_limit 2>/dev/null)
  _zbd_mb="NA"
  if [ -r /sys/block/zram0/bd_stat ]; then
    read -r _b1 _b2 _ < /sys/block/zram0/bd_stat 2>/dev/null
    case "$_b2" in ''|*[!0-9]*) ;; *) _zbd_mb="$((_b2 / 256))MB";; esac
  fi
  if [ "$_zwbl" = "0" ] && [ ! -f "$MODDIR/run/zram_wbl.keep" ]; then
    echo "  * UFS 闪存护航 (RAM Plus): 已限流 (writeback_limit=0，纯内存 zram 正常，闪存冷页 ${_zbd_mb})"
  else
    echo "  * UFS 闪存护航 (RAM Plus): 原厂回写中 (剩余配额 ${_zwbl:-NA} 页，闪存冷页 ${_zbd_mb})"
  fi
else
  echo "  * UFS 闪存护航 (RAM Plus): 未启用 RAM Plus（纯内存 zram 模式）"
fi
_up_s=0; IFS='. ' read -r _up_s _ < /proc/uptime 2>/dev/null
case "$_up_s" in ''|*[!0-9]*) _up_s=0;; esac
_up_d=$(( _up_s / 86400 )); _up_h=$(( (_up_s % 86400) / 3600 ))
if [ "$_up_s" -ge 259200 ]; then
  _bot=$(dmesg 2>/dev/null | awk '/Unexpected outstanding_txns/{c++; if(match($0,/-[0-9]+/)){v=substr($0,RSTART,RLENGTH)+0; if(!h||v<m){m=v;h=1}}} END{print c+0, m+0}')
  _bot_c=${_bot%% *}; _bot_m=${_bot#* }
  echo "  * 内核运行时长: ${_up_d}天${_up_h}小时 | binder下溢: ${_bot_c:-0}次 (min=${_bot_m:-0})"
else
  echo "  * 内核运行时长: ${_up_d}天${_up_h}小时"
fi
echo ""

echo "[4] 最近运行日志 (最近 6 条):"
tail -n 6 "$MODDIR/run/memtonic.log" 2>/dev/null
echo ""

echo "=========================================="
echo "如需深度图形化监控与调控，请点击卡片上的【<> WebUI】按钮进入面板"
