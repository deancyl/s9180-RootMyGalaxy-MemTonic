# 2026-12-24 静态审计实机复核、三模块安全加固与 RootMyGalaxy APK 对齐

## 白话速览
- 对外部静态审计提出的问题先连上真机（`SM-S9180 / S9180ZHS8FZG1`）做了纯只读实证：确认旧副本 `v1.9.1` 早已停用，真正运行中的三模块存在 **PID 复用校验缺失、`pkill -f` 误杀、主守护动态变量内存泄漏（两天半多占 ~11.8 MB）、压实缺超时与锁 `trap`、以及 `QSpeed` 止损缺 `20%` 分支**。
- 在严格**零软重启 / 零硬重启**（设备检出 2 条 `state: enabling` 的 Staged Rollback）和**零文件删除**的前提下，完成 `MemTonic v2.0.13`、`NetGuard v3.4.1`、`QSpeed v0.3.1` 修复、根仓 Git 治理与真机验收。
- 顺带核查发现手机桌面上的 `RootMyGalaxy` App 本体仍停留在 **`ksud 3.3.1 (uapi: 5)`**（与已装 `KernelSU Manager v3.3.2` 的 `uapi: 7` 错配）；已先备份旧包、核对差异与证书完全一致后，原位覆盖升级为与 Release 同源同哈希的 **`v0.2.36-ksu332`**。

## 技术细节与实测记录

### 1. 版本基线与并发核查
- 设备运行基线与本地一致：`rmg_memtonic v2.0.12 (vc82)` → **`v2.0.13 (vc83)`**、`rmg_netguard v3.4.0 (vc48)` → **`v3.4.1 (vc49)`**、`rmg_qspeed v0.3.0 (vc5)` → **`v0.3.1 (vc6)`**。
- 根仓 `porting/ksu-modules/rmg_memtonic`（`v1.9.1`）已放置 `DEPRECATED.md` 标记为历史冻结副本（零删除）。
- 实机复核此前待办均已正常：`sync_vibration_with_notification=0`、`device_config_sync_disabled=none`、`selinux=Enforcing`、无 `selinux_hide` 报错、OTA 两包禁用、`zram_writeback_limit=0`。

### 2. Android 16 `toybox awk` 实机排雷
- 实机验证 `awk 'BEGIN{RS="\0"}'` 在 Android 16 `toybox awk` 下会将 `\0` 截断导致 `argv[1]` 丢失，且逐 `/proc/[0-9]*` 循环 fork 耗时高达 ~17s。
- 三模块统一升级为 **`ps -A -o PID,ARGS` 单次粗筛（~80ms）+ `tr '\0' '\n'` 精确核验 `argv[0]/argv[1]`**：
  - `memtonic stop`：`60,000+ ms` → **`580 ms`**（隔离停机进程/PID/锁清零）；
  - `qspeed stop`：**`770 ms`**（进程/PID 清零）；
  - `netguard refresh_clash_watch`：**`390 ms`**（哑进程存活零误杀）；
  - `netguard doctor`：**`1810 ms`**（`10 ok / 1 warn / 0 fail`）。

### 3. 三模块关键修复与实机基线
- **`RMG MemTonic v2.0.13 (vc83)`**：`scan_extreme_rogue()` 双 TSV 快照消除 `eval _ticks_${pid}` 泄漏（`VmData` 基线回到 **`11,148 kB`**，待 24h 后复核）、全链路 `pid:starttime`、`compact_memory` 子 shell `timeout -k 3 15` + 锁 `trap`、`capture_incident()` 锁与 30s 冷却、`rollback_enabling_count()` 复用；收尾修复并发停启导致的 `run/cpuctl_shares.orig` 误记 `512/256`，已恢复原厂 `1024/1024` 基线。
- **`RMG NetGuard v3.4.1 (vc49)`**：无损拆分 `netguard.sh`（1,888 → 87 行）+ `ng_core.sh` / `ng_net.sh` / `ng_clash.sh` / `ng_agh_diag.sh`（根仓与 `release-repo` 14/14 SHA256 一致），`patch_clash()` 离线幂等回归通过（`c1=1 ip1=0 c2=0`），`tombstones` 维持 `64` 零新增。
- **`RMG QSpeed v0.3.1 (vc6)`**（仅本地根仓，未迁入 `release-repo` 公开仓库）：修复 `adaptive.sh` 止损阈值 `max(10ms, 20%)`，补齐 `pid:starttime` 与 `ps -A + tr '\0' '\n'` 精确清场。

### 4. RootMyGalaxy APK 三方对账与无痛升级
- 旧装 `base.apk`（`68,178,226 B`，`b0bd6b5c...`，`lastUpdateTime=2026-10-27`，内嵌 `ksud 3.3.1 (uapi: 5)`）已拉取备份至根仓 `backups/on-device-0.2.36-ksu331-pre-upgrade/`。
- Diff 核实仅 `assets/ksud-f731u-kdp` 与 `assets/targets-v3.json`（`"size": 5058112 -> 5420920`）变动，证书 SHA256 完全相同（`9A:17:9B:36:...:DD:7B:50`）。
- 执行 `adb install -r` 原位覆盖为 `rootmygalaxy-0.2.36-ksu332.apk`（`68,342,066 B`，`d8db856b...`，实测内嵌 **`ksud 3.3.2 (uapi: 7)`**），与 `KernelSU Manager v3.3.2` 及 `/data/adb/ksud` 完全对齐；受 2 条 `enabling` rollback 限制未做重启提权演练。

### 5. 根仓 Git 治理与保留项
- 补写 `.gitmodules`（5 个 `160000` 子仓库映射，消除 `git submodule status` fatal），去重补全 `.gitignore`；**未删除任何历史固件/备份/日志**（`11.16 GB` `S9180ZHS8GZK4_TGY.zip` 等仍按用户指令保留）。
- 独立观测：`2026-12-24 08:29:36` 的 `tombstone_02` 为 `/data/adb/ksud module list` `Broken pipe (os error 32)` SIGABRT（非 `ss -K` SIGSEGV），后续若复现再单独跟踪。
