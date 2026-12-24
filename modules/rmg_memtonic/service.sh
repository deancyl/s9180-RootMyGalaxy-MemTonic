#!/system/bin/sh
# service.sh —— RMG MemTonic v2.0.13
# 由 ksud 在每次临时 root 会话建立时自动调用，负责拉起 memtonic 守护循环
# （护栏子进程 storm_guard.sh 由守护自身拉起，本脚本无需关心）。
# 幂等性：已存在存活实例时不重复启动。
# 陈旧 PID 防护：同时校验 pid 与 /proc/<pid>/stat 的进程启动时间，
#                重启后 PID 被复用也不会误判为"已在运行"。

# v1.13.19: 零 fork 写法（KernelSU 官方规范）——${0%/*} 由 shell 内建完成，不启动 dirname。
# ksud 始终以绝对路径调用本脚本，故 $0 必含 "/"；万一被相对路径调用则退回当前目录。
MODDIR=${0%/*}
[ "$MODDIR" = "$0" ] && MODDIR=/data/adb/modules/rmg_memtonic
[ -f "$MODDIR/module.prop" ] || MODDIR=/data/adb/modules/rmg_memtonic

# 遵循 KernelSU 模块生命周期规范：禁用/待卸载状态绝不拉起守护
if [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ]; then
  exit 0
fi

RUN=$MODDIR/run
PIDF=$RUN/memtonic.pid
mkdir -p "$RUN" 2>/dev/null
chmod 700 "$RUN" 2>/dev/null

entry=$(cat "$PIDF" 2>/dev/null)
p=${entry%%:*}
st=${entry##*:}
if [ -n "$p" ] && [ -d "/proc/$p" ] && grep -q memtonic "/proc/$p/cmdline" 2>/dev/null; then
  cst=$(awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$p/stat" 2>/dev/null)
  if [ "$cst" = "$st" ]; then
    exit 0
  fi
fi
# v2.0.13: ps 单次粗筛 + tr '\0' '\n' 精确校验 argv[0]/argv[1]（兼容 toybox awk，耗时 <100ms）
_kill_mt_script() {
  _ks_suf=$1
  _ks_cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$_ks_suf" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for _ks_p in $_ks_cands; do
    [ "$_ks_p" = "$$" ] || [ "$_ks_p" = "${PPID:-0}" ] && continue
    [ -r "/proc/$_ks_p/cmdline" ] || continue
    _ks_raw=$(tr '\0' '\n' < "/proc/$_ks_p/cmdline" 2>/dev/null) || continue
    _ks_a=""; _ks_b=""; _ks_n=0
    while IFS= read -r _ks_tok; do
      _ks_n=$((_ks_n + 1))
      if [ "$_ks_n" -eq 1 ]; then _ks_a=$_ks_tok
      elif [ "$_ks_n" -eq 2 ]; then _ks_b=$_ks_tok; break
      fi
    done <<EOF
$_ks_raw
EOF
    case "$_ks_a" in sh|*/sh|mksh|*/mksh|bash|*/bash) ;; *) continue ;; esac
    case "$_ks_b" in "$_ks_suf"|*/"$_ks_suf") kill -9 "$_ks_p" 2>/dev/null ;; esac
  done
}
if [ -n "$p" ]; then
  _kill_mt_script "scripts/fluency_shield.sh"
  _kill_mt_script "scripts/memtonic.sh"
fi
rm -f "$PIDF"
nohup sh "$MODDIR/scripts/memtonic.sh" >/dev/null 2>&1 &
