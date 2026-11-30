# RMG MemTonic v2.0.4 (vc74) 设计规格：顺应三星官方调度与精准排雷

- **日期**：2026-11-30
- **目标机型**：Samsung Galaxy S23 Ultra (`SM-S9180` / `S9180ZHS8FZG1` / Android 16 / KernelSU 3.3.1 临时 Root)
- **前置实证**：5 天全量运行日志与本机三星官方调度栈核查（`cpuset`/`blkio`/`MGLRU`/`procomp`/`appcompact`/`PerfHAL`/`Freecess`）

---

## 一、目标、非目标与安全红线

### 核心目标
1. **根治 `v2.0.3` 息屏滞留 Bug**：修复 `fluency_shield.sh` 息屏后 `camera_guard_off` 永远无法触发的问题，消除 `camera_active.flag` 滞留数小时并连坐阻塞 `perfhal_sentinel`、`ss_heap_probe`、`idle_compact` 与 `sleep 20` 休眠的根因。
2. **三段式零风险 `PerfHAL` 自愈**：将 `perfhal_sentinel` 独立于 `CAMERA_ACTIVE_FLAG`，5 分钟亮屏增量巡检仅打标 `perfhal_pending.flag`；屏幕切入息屏 5 秒内自动平滑重建 `perf-hal-2-3`（确认非通话、非相机，6 小时冷却）；WebUI 提供状态可见性与手动一键重建入口。
3. **顺势利用 Linux 原生 MGLRU 热页防抖**：在不关闭用户 8GB RAM Plus、不修改任何系统分区的前提下，运行时将已开启 MGLRU（`lru_gen/enabled = 0x0003`）的 `/sys/kernel/mm/lru_gen/min_ttl_ms` 设为 `1000`（原值 `0` 备份至 `$RUN/mglru_ttl.orig`），保护 1 秒内热工作集免受换页颠簸；`stop` 与卸载时 100% 还原原值，重启后自然归零。
4. **顺应三星官方调度（FR-9 极高阈值开关 + 保守 `idle_compact` 日志节流）**：
   - 将 `FR-9 前台护盾` 改为默认关闭的「极高阈值应急开关」（状态文件 `$RUN/fr9_extreme.enable`，默认关闭 = 100% 交还三星 `/top-app` + `/sf` + WALT；用户可在 WebUI 一键开启，开启后仅在 `mem PSI >= 35% (3500)` 或 `cpu PSI >= 60% (6000)` 极端卡死临界介入 `-10` 护航，并彻底修齐进程退出时的 `shield_deactivate` 闭环）；
   - 取消 `screenshot_sentinel` 对前台进程的 `renice -10`，仅保留 `$SCREENSHOT_ACTIVE_FLAG` 避让标志；
   - `idle_compact` 维持保守物理门控（`MemFree >= 256MB` & `MemAvailable >= 1.5GB`，不与高通官方 `procomp`/`appcompact` 抢活），增加单息屏周期跳过日志节流，避免夜间每 5 分钟刷屏。

### 非目标与绝对红线
- 绝对不修改 `/system`、`/vendor`、`/product` 下任何文件；
- 绝对零 `drop_caches`、零杀进程、零冻结、不关闭 RAM Plus、不修改 NoActive 高优白名单；
- 不干预已被三星 `/background (0-2)` + `blkio:/low` 管住的应用（如 `com.ss.android.ugc.lifeservices`、`com.rayneo.venus.pub`）；
- 所有运行时调整（MGLRU `min_ttl_ms`、相机 `ionice`、极高阈值护盾 `nice`）在 `stop` 与 `uninstall.sh` 均须无损还原。

---

## 二、模块级改动清单

1. **`scripts/mt_lib.sh`**（`MT_VERSION="v2.0.4"`）：
   - 新增常量：`PERFHAL_PENDING_FLAG=$RUN/perfhal_pending.flag`、`FR9_EXTREME_FLAG=$RUN/fr9_extreme.enable`、`MGLRU_TTL_NODE=/sys/kernel/mm/lru_gen/min_ttl_ms`、`MGLRU_ENABLED_NODE=/sys/kernel/mm/lru_gen/enabled`、`MGLRU_TTL_ORIG=$RUN/mglru_ttl.orig`、`MGLRU_TTL_TARGET=1000`；
   - 新增辅助函数：
     - `mglru_apply()`：检查 `enabled != 0` 且可写，仅当原值未备份时记录原值至 `$MGLRU_TTL_ORIG`，若当前值 `< 1000` 则写入 `1000` 并落 `act=mglru_ttl_set`；
     - `mglru_restore()`：若 `$MGLRU_TTL_ORIG` 存在则按原值还原 `min_ttl_ms` 并删除记录文件，落 `act=mglru_ttl_restore`；
     - `in_voice_call()`：轻量检测是否处于通话中（检查 `dumpsys telephony.registry` `mCallState` 非 0，防止通话切音频瞬间重启 PerfHAL）；
     - `perfhal_recycle_now <ctx> [force]`：统一平滑重建 `perf-hal-2-3`（尊重 6h 冷却除非 `force=1`，`stop perf-hal-2-3 && sleep 1 && start perf-hal-2-3` + `killall` 兜底，核验新 PID 存活后更新 `PERFHAL_RECYCLE_TS`、`PERFHAL_TS_FILE`、清理 `PERFHAL_PENDING_FLAG`，并落 `act=perfhal_recycled`）；
   - 更新 `restore_all_on_exit()`：调用 `mglru_restore`，并清理 `PERFHAL_PENDING_FLAG` 等临时运行态标志（保留用户持久化开关 `FR9_EXTREME_FLAG`）；
   - 更新 `collect_stats()`：补充输出 `mglru_ttl=<val>`、`perfhal_pending=<0|1>`、`fr9_extreme=<0|1>`、`perfhal_recycled=<cnt>`。

2. **`scripts/memtonic.sh`**：
   - 启动初始化调用 `mglru_apply`；`boot_id` 变更时一并清理 `PERFHAL_PENDING_FLAG`；
   - 新增 CLI 子命令 `recycle_perfhal`（供 WebUI 手动一键清池调用，走 `perfhal_recycle_now manual 1`）；
   - 重写 `perfhal_sentinel()`：不再在亮屏或 30min 块中被 `CAMERA_ACTIVE_FLAG` 阻塞；在主循环中独立按 **5 分钟（`300s`）** 周期运行：
     - 增量命中 `>= 3` 条时记录 `warn=perflock_exhausted`、创建 `$PERFHAL_PENDING_FLAG`、发送 6h 限频通知；
     - 若当前已息屏且非相机/非通话，直接尝试 `perfhal_recycle_now daemon_idle 0`；否则留待 `fluency_shield.sh` 在用户锁屏 5 秒内自动接管；
   - `idle_compact_maybe()` 增加 `_compact_skip_logged` 息屏周期节流：同一轮连续息屏期间仅记录 1 次 `跳过息屏压实`，亮屏重置，消除每 5 分钟刷屏；
   - `30 分钟` 块修复：先检查 `[ ! -f "$CAMERA_ACTIVE_FLAG" ]` 再执行 `ss_heap_probe` 并更新 `last_ss_probe_ts`（若撞上相机则延后 1 分钟再探，不再整轮丢弃 30 分钟）。

3. **`scripts/fluency_shield.sh`**：
   - **息屏相机自动收尾（P0）**：当 `_idle_screen -eq 1` 且 `cam_state -eq 1` 时，立即执行 `camera_guard_off`（还原 `ionice -c 2 -n 4`、删除 `$CAMERA_ACTIVE_FLAG`、`cam_state=0`、`_cam_idle_rounds=0`、落盘日志并刷新描述），彻底根除息屏卡死；
   - **息屏 5 秒内 PerfHAL 无感秒修（P1）**：当 `_idle_screen -eq 1` 且 `[ -f "$PERFHAL_PENDING_FLAG" ]` 时，等 2 秒防误触复核仍为 `screen_off`、非相机、非通话，即刻调用 `perfhal_recycle_now screen_off_fast 0`；
   - **Screenshot Sentinel 减法**：仅维护 `$SCREENSHOT_ACTIVE_FLAG` 避让窗口，不再 `renice` 前台进程；
   - **FR-9 改为极高阈值可选开关**：仅当 `[ -f "$FR9_EXTREME_FLAG" ]` 存在时才读取 PSI 并检查极高阈值（`psi_mem_int >= 3500` 或 `psi_cpu_int >= 6000`）；还原段无论 `$fg_pid` 是否仍存活都必然记录 `event=shield_deactivate`（进程已退时标注 `msg=进程已退出_残留已清场`），杜绝配对缺失。

4. **`webroot/index.html` & `action.sh` & 版本同步**：
   - `action.sh` 展示 `v2.0.4`、`MGLRU min_ttl_ms`、`PerfHAL` 状态与 `FR-9 极高阈值开关` 状态；
   - `webroot/index.html` 在状态面板展示 `MGLRU 防抖`、`PerfHAL 请求池`（待修时弹出告警卡片+一键重建按钮）以及「极端卡顿应急护盾（FR-9 极高阈值）」开关按钮；更新卡片与 `INFO_DEFS` 说明；
   - 同步 `module.prop`（`v2.0.4` / `versionCode=74`）、`service.sh`、`customize.sh`、`hotinstall.sh`、`uninstall.sh`、`README.md`、`CHANGELOG.md`。

---

## 三、验证标准（必须实机闭环）

1. 本地静态校验：`verify_syntax.ps1`、`verify_versions.ps1`、`verify_drop_caches.ps1` 全部 100% 通过；
2. 打包与热部署：`MemTonic-v2.0.4.zip` 打包（LF 换行）并按热合并流程部署至 `/data/adb/modules/rmg_memtonic`；
3. **5 项真机实测铁证**：
   - **铁证 1（MGLRU 生效与 `stop` 隔离还原）**：`start` 后实测 `/sys/kernel/mm/lru_gen/min_ttl_ms == 1000`；单独执行 `memtonic.sh stop` 后实测 `min_ttl_ms == 0` 且双守护进程数为 0、无孤儿残留；再 `service.sh` 恢复；
   - **铁证 2（息屏相机自动收尾 P0 验证）**：打开相机触发 `camera_guard_on`，随后息屏，验证 10 秒内自动输出 `camera_guard_off` 且 `$CAMERA_ACTIVE_FLAG` 清除；
   - **铁证 3（三段式 PerfHAL 自愈现场实测）**：利用当前已耗尽的 `perf-hal-2-3`（PID `1793`）真实环境，验证亮屏检测打标 `perfhal_pending.flag` → 息屏 5 秒内自动平滑重建出新 PID（`!= 1793`）→ 清除标志且 `ANDR-PERF-MPCTL:E` 报错归零；
   - **铁证 4（FR-9 极高阈值开关默认关闭 + 切换持久化）**：确认默认 `$FR9_EXTREME_FLAG` 不存在、`collect_stats` 输出 `fr9_extreme=0 mglru_ttl=1000 perfhal_pending=0`；
   - **铁证 5（`ksud module list` + `action.sh` + 版本一致性）**：`version=v2.0.4`、`versionCode=74`、`enabled=true`、`update=false`，`module.prop` 与 `memtonic.log` 启动版本一致；
4. 提交至 `deancyl/s9180-RootMyGalaxy-MemTonic` 仓库 `main` 分支、打 `v2.0.4` 标签，并发布包含 `MemTonic-v2.0.4.zip` + `rootmygalaxy-0.2.36-ksu331.apk` 的 GitHub Release。
