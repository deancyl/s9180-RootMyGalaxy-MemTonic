# RMG MemTonic v2.0.7 (vc77) 设计规格：`cpuctl` 前后台 CFS 权重梯度（`cpu.shares`）

- **日期**：2026-12-02
- **目标机型**：Samsung Galaxy S23 Ultra (`SM-S9180` / `S9180ZHS8FZG1` / Android 16 / KernelSU 3.3.1 临时 Root)
- **前置实机压测与安全审计**：
  - 内核配置确认：`CONFIG_CGROUP_SCHED=y`、`CONFIG_FAIR_GROUP_SCHED=y`；
  - 同核（CPU 1）2 秒实机竞争压测：
    - 原厂 `1024 : 1024`：`top-app=118 ticks (56.7%)` vs `background=90 ticks (43.3%)`（比例 `1.31 : 1`）；
    - 梯度 `2048 : 256`：`top-app=185 ticks (87.7%)` vs `background=26 ticks (12.3%)`（比例 **`7.12 : 1`**，前台抢占 CPU 提升 **+57%**，后台仍保有 12.3% 推进防饥饿）；
  - 安全名单核验：`audioserver`、`com.android.bluetooth`、`watch6plugin`、`li.songe.gkd`、`Clash`、`Launcher` 均位于 `/foreground`（保留 `1024`，仍为后台的 4 倍），`bluetooth@1.1-hal` 位于 `/`；`/background` 仅承载后台应用与低优后台线程。

---

## 核心改动与可逆闭环

1. **`scripts/mt_lib.sh`**：
   - 新增常量 `CPUCTL_SHARES_ORIG=$RUN/cpuctl_shares.orig`；
   - 新增 `cpuctl_shares_apply()`：真机核验发现三星会动态将 `top-app` / `foreground-boost` 提权至 `20480`，因此**绝不触碰** `top-app`、`foreground-boost`、`foreground`；首次执行时备份原值至 `$CPUCTL_SHARES_ORIG`，仅温和下调三星未接管的 `system-background=512`、`background=256`（幂等无冗余日志，不碰 `uclamp`）；
   - 新增 `cpuctl_shares_restore()`：依据 `$CPUCTL_SHARES_ORIG` 逐组还原原厂 `1024` 并清理记录文件，接入 `restore_all_on_exit()`（覆盖 `memtonic.sh stop` 与 `uninstall.sh`）；
   - `collect_stats()` 新增只读字段 `cpuctl_top` 与 `cpuctl_bg`（实时读取 `top-app/cpu.shares` 与 `background/cpu.shares`）。
2. **`scripts/memtonic.sh`**：
   - 启动初始化及每小时 `health_snap` 周期调用 `cpuctl_shares_apply`（幂等极轻），`boot_id` 变更时清理 `$CPUCTL_SHARES_ORIG`。
3. **`webroot/index.html` & `action.sh`**：
   - WebUI「内存与保护」与 `action.sh` 展示「CFS 前后台权重」实时状态（如 `已优化 · 2048/256` 或 `原厂 1024/1024`）。
4. **绝对红线**：零系统分区改动、零后台轮询增加、零额外耗电、零杀进程、零 `drop_caches`，停服/卸载 100% 还原原厂 `1024`。
