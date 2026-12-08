# RMG MemTonic v2.0.8 (vc78) 设计规格：温控过热护航 + `watermark_scale_factor` 温和实验版 + Dropbox HAL 堆栈分流

- **日期**：2026-12-06
- **目标机型**：Samsung Galaxy S23 Ultra (`SM-S9180` / `S9180ZHS8FZG1` / Android 16 / KernelSU 3.3.1 临时 Root)
- **前置真机取证（2026-12-06 16:00–17:48 只读审计与 45 秒 A/B 实测）**：
  1. **16:10–17:03 过热断充复盘**：亮屏/息屏充电期间非白名单高耗 CPU 进程（如 `app.morphe.android.youtube` 最高达 800% 口径下 `243%`）在息屏阶段完全绕过仅限亮屏每 3 分钟执行的 `scan_extreme_rogue`，导致电池升至 `45°C`（AP `66°C` / CHG `60°C` / LRP `47°C`），触发三星 `SIOP 5` 切断充电。旧版无电池温控观测，且 `idle_compact_maybe()` 未拦截高温阶段压实；
  2. **`vm.watermark_scale_factor` 45 秒可逆对照实测**（保留三星原厂 `swappiness=145`、`page-cluster=0` 不动）：
     - 原厂 `37`（Normal `min=11.3MB` / `low=50.3MB` / `high=89.3MB`）：稳态 20s `kswapd0` `+0.30s`、`allocstall=0`，但 `MemFree (~125MB)` 距离 `low` 缓冲仅 `39MB`；
     - 温和 `60`（Normal `min=11.3MB` / `low=74.6MB` / `high=137.8MB`）：`low` 缓冲加深 **+48%**（`+24.3MB`），5s 收敛后稳态 `pages free = 35,962 (> high)`、`allocstall = 0`、`kswapd0` 仅 `+0.47s/20s`、`MemAvailable` 几乎零损耗（`3.80GB vs 3.74GB`）；
  3. **Dropbox HAL 假崩溃降噪**：`camera.provider` 遇卡顿产生的 `SYSTEM_TOMBSTONE*.txt.gz` 为 `signal 35 (<debuggerd signal>)` 非致命堆栈转储（进程未重启），此前一律按 `event=crash_detected` 计入崩溃计数。

---

## 一、核心改动

### 1. 只读温控过热护航与高温暂停压实（`thermal_sentinel`）
- **0-fork 硬件采集**：每轮主循环唤醒（亮屏 60s / 息屏 300s）直接 `IFS= read -r` 读取 `/sys/class/power_supply/battery/{temp,lrp,siop_level,status,current_now}`，零额外周期唤醒、零 `dumpsys` 开销；
- **过热触发门槛与防抖**：
  - 触发条件：`temp >= 420`（`>=42.0°C`）或「`siop_level < 100` 且 `temp >= 390`」（三星 SIOP 已开始限流）；亮屏需连续 2 轮（`>=2 分钟`）或瞬时 `>=43.5°C`，息屏（300s 节拍）命中即触发；
  - 仅在过热触发时执行一次 1 秒 `/proc/[0-9]*/stat` 增量采样，精准定位当前最高 CPU 占用进程（无论亮屏还是息屏）；
  - 写入 `$RUN/thermal_alert.flag`、落盘 `$RUN/thermal-YYYYMMDD_HHMMSS.log`（最多保留 5 份并纳入 `incident_cleanup`），记录 `warn=thermal_alert`，并按 **30 分钟冷却（`1800s`）**推送通知提示发热量最高进程及 SIOP 限充状态；
  - **绝对不杀进程、不冻结应用、不强行绕过三星 SIOP 充电限流**；
  - 电池回落 `< 39.5°C` 且 `siop_level == 100` 时自动清除 `$RUN/thermal_alert.flag` 并记录 `act=thermal_cleared`。
- **高温自动避让 `idle_compact`**：`idle_compact_maybe()` 增加温度底线校验，当 `temp >= 410`（`>=41.0°C`）或 `siop_level < 100` 时跳过本次 `compact_memory`，避免在机身蓄热或充电温控期叠加内存规整负载。

### 2. `vm.watermark_scale_factor` 温和实验开关（`37 → 60`，完全可逆）
- **最小化内核干预**：保持三星原厂 `vm.swappiness=145`、`vm.page-cluster=0` 与 8GB RAM Plus 原封不动，仅在未设置保留原厂标志 `$RUN/vm_wmark.keep` 时将 `/proc/sys/vm/watermark_scale_factor` 温和提升至 **`60`**；
- **完整可逆与退出还原闭环**：
  - `vm_wmark_apply()`：首次修改前读取并保存原值（`37`）至 `$RUN/vm_wmark.orig`，幂等写入 `60`；
  - `vm_wmark_restore()`：依据 `$RUN/vm_wmark.orig` 还原原值并清理记录文件，接入 `restore_all_on_exit()`（覆盖 `memtonic.sh stop`、`root_lost_exit` 与 `uninstall.sh`）；`boot_id` 变更时自动清理旧 `.orig`；
  - `memtonic.sh` 新增 `vm_wmark_exp_on` / `vm_wmark_exp_off` 子命令；WebUI「内存与保护」与「更多操作」提供实时状态与一键恢复原厂 `37` 开关（持久化 `$RUN/vm_wmark.keep`）。

### 3. Dropbox `signal 35` HAL 非致命堆栈分流
- 检查新落盘的 `SYSTEM_TOMBSTONE*.txt.gz` 前 45 行：若命中 `signal 35 (<debuggerd signal>)` 且无 `Fatal signal` / `SIGABRT` / `SIGSEGV` / `SIGBUS` / `SIGILL` / `SIGFPE` 等致命信号，降级记为 `logx W "warn=hal_dump msg=Dropbox非致命HAL堆栈_${_hit_file}"`，不再污染 `event=crash_detected` 严重崩溃计数。

---

## 二、绝对红线
- 零 `/system` `/vendor` `/product` 分区修改、零 `drop_caches`、零杀应用进程、零冻结、零强行绕过 SIOP 充电保护；
- 所有代码须通过 `verify_syntax.ps1`、`verify_versions.ps1`、`verify_drop_caches.ps1` 及真机 `stop`/`start` 隔离验收。
