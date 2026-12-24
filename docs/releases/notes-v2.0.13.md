# RMG MemTonic v2.0.13 (vc83)

发布日期：2026-12-24

## 白话速览（你实际会感受到的变化）
- **堵住了一个会让守护越跑越占内存的隐蔽泄漏**：之前主守护进程跑两天半后，数据段内存会膨胀到 `22.9 MB`（比同时运行的护盾多占约 `11.8 MB`）；这次改成轻量快照对账后自动清理已退出的进程记录，不再无限堆积。
- **启停更快、绝不误杀无关进程**：以前清理旧进程用的是宽泛关键词匹配，可能误伤命令行里刚好带同名脚本的其他命令，而且遇到 Android 16 精简工具集还可能变慢；现在先一次快照粗筛、再逐个核对真实启动参数，停机只要 **`0.58 秒`** 且实测零误杀。
- **防卡死、防锁残留、防日志并发风暴**：息屏内存压实加上了 15 秒硬超时和异常自动解锁；黑匣子快照加上 30 秒冷却和互斥锁，连续异常不会拖慢手机；日常功能、省电策略和零 `drop_caches` 原则完全不变。

## 技术细节与修复清单
- **根治 `scan_extreme_rogue()` 动态 `eval` 泄漏（`scripts/memtonic.sh`）**
  - 移除 `_ticks_${_p}` / `_flt_${_p}` / `_hcnt_${_p}` / `_lcnt_${_p}` / `_rogue_${_p}` 动态变量，改为单次 `awk` 合并 `$RUN/rogue_snap.tsv` 与 `$RUN/rogue_track.tsv`，每轮自动丢弃已退出的普通 PID（离线模拟 10 轮 × 1,000 短命 PID，行数恒等于活跃进程数）。
- **全链路 `pid:starttime` 校验（`mt_lib.sh` / `fluency_shield.sh` / `memtonic.sh` / `service.sh` / `uninstall.sh` / `action.sh`）**
  - `pid_starttime()` 统一改为 `awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}'`（兼容含空格/括号的 `comm`）；新增 `write_pidfile_st()` / `alive_pidfile()` 覆盖 `memtonic.pid` 与 `fluencyshield.pid`，向下兼容旧版裸 PID。
- **精确 `argv[0]/argv[1]` 清场 + Toybox 兼容（`mt_lib.sh` / `memtonic.sh` / `service.sh` / `uninstall.sh`）**
  - 实机验证 Android 16 `toybox awk` 不支持 `RS="\0"` 且逐 `/proc` 扫描耗时达 ~17s；新增 `cmdline_matches_script()` 与 `kill_verified_script()`，采用 `ps -A -o PID,ARGS` 单次粗筛（~80ms）+ `tr '\0' '\n'` 精确核验 `argv[0]`（shell）与 `argv[1]`（目标脚本后缀），跳过 `$$`/`$PPID`。
- **`maintenance()` 超时与锁 `trap`（`memtonic.sh`）**
  - `compact_memory` 写入包裹于独立子 shell：`timeout -k 3 15 sh -c 'echo 1 > /proc/sys/vm/compact_memory'` + `trap 'rm -rf "$LOCK" 2>/dev/null' EXIT INT TERM`，不污染主循环全局 trap。
- **`capture_incident()` 限流与 `rollback` 复用（`mt_lib.sh` / `memtonic.sh`）**
  - 增加 `$RUN/incident.lock` 与 30s 冷却防并发风暴；新增 `rollback_enabling_count()` 统一复用 `rollback_dump_get()`，同轮以 `_rb_checked_this_round` 去重。
- **其他**：在废弃旧脚本 `deploy_hot_sync.ps1` 顶部加 `exit 1` 禁用保护，避免误运行硬编码的旧路径。

## 实机与离线验证（SM-S9180 / `S9180ZHS8FZG1` / KernelSU v3.3.2）
- 离线校验：`sh -n` 全过、纯 LF、`drop_caches` 0 残留、版本 11/11 对齐、Mock 单测 **`16/16 PASS`**。
- 真机热部署（零重启，完整保护 2 条 `enabling` rollback）：`update=absent`、`memtonic stop` **`580 ms`**（隔离停机进程/PID/锁全清零）、`memtonic.pid` 与 `fluencyshield.pid` `starttime` 实测匹配、哑进程防误杀全通过、`VmData` 基线 **`11,148 kB`**（建议 24h 后复核）、`tombstones` 维持 `64`（0 新增）。
