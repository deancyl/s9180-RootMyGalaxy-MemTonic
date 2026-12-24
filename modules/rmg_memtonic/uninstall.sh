#!/system/bin/sh
# uninstall.sh —— RMG MemTonic v2.0.13 卸载清理
# 停止守护与全部子进程，统一还原所有优先级 / 亲和 / 提权改动，删除运行时文件，
# 并清理早期遗留在 /data/local/tmp 的文件。

# v1.13.19: 零 fork 写法（KernelSU 官方规范）——${0%/*} 由 shell 内建完成，不启动 dirname。
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/rmg_memtonic

# Source the runtime constants/files early so alive_pidfile / kill_verified_script
# and restore helpers can be reused before the run directory is removed.
. "$MODDIR/scripts/mt_lib.sh" 2>/dev/null

# 1. 终止守护与全部子进程（v2.0.13: pid:starttime 校验 + NUL argv 精确清场）
for _up in "memtonic.pid:memtonic" "fluencyshield.pid:fluency_shield"; do
  _up_f="$MODDIR/run/${_up%%:*}"; _up_pat="${_up#*:}"
  if command -v alive_pidfile >/dev/null 2>&1; then
    p=$(alive_pidfile "$_up_f" "$_up_pat")
  else
    p=$(cat "$_up_f" 2>/dev/null); p=${p%%:*}
  fi
  if [ -n "$p" ] && [ -d "/proc/$p" ] && grep -q "$_up_pat" "/proc/$p/cmdline" 2>/dev/null; then
    kill "$p" 2>/dev/null
    sleep 1
    [ -d "/proc/$p" ] && grep -q "$_up_pat" "/proc/$p/cmdline" 2>/dev/null && kill -9 "$p" 2>/dev/null
  fi
done
if command -v kill_verified_script >/dev/null 2>&1; then
  kill_verified_script "scripts/fluency_shield.sh" KILL
  kill_verified_script "scripts/memtonic.sh" KILL
fi

# 2. 还原清单中尚未还原的 tid（若有）——卸载不能把别的应用留在降优先级状态
RLST=/data/local/tmp/memtonic_storm_renice.lst
if [ -s "$RLST" ]; then
  while read -r tid on ap pkg; do
    case "$ap" in ''|*[!0-9-]*) continue;; esac
    [ -d /proc/$tid ] || continue
    renice -n $((on - ap)) -p "$tid" >/dev/null 2>&1
  done < "$RLST"
fi

# 3. 统一清场（已在顶部 source mt_lib.sh；必须在 rm -rf run 之前执行）
restore_all_on_exit

# 3. 删除运行时文件与历史遗留
rm -rf "$MODDIR/run"
rm -f "$RLST"
rm -f /data/local/tmp/memtonic.log /data/local/tmp/.memtonic.pid /data/local/tmp/.memtonic.trim
# v1.13.19: 清理调试残留（曾推送到模块目录的临时测试夹具）
rm -rf "$MODDIR/.t"
