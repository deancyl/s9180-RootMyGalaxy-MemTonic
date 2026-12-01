# RMG MemTonic v2.0.5 (vc75) 设计规格与 `cnss_diag` 可逆实验方案（方案 B）

- **日期**：2026-12-01
- **目标机型**：Samsung Galaxy S23 Ultra (`SM-S9180` / `S9180ZHS8FZG1` / Android 16 / KernelSU 3.3.1 临时 Root)
- **前置实证**：`MemTonic v2.0.4` 25 小时 15 分钟全量运行审计（`2026-11-30 18:23` – `2026-12-01 19:39`）

---

## 一、目标、方案取舍与安全红线

### 选定方案：方案 B（`v2.0.5` 纯净止血 + `vendor.cnss_diag` 独立 5 分钟可逆实机实验）
- **为什么排除方案 A**：方案 A 虽零风险，但会遗漏已实锤每 1~2 分钟写入 30MB（约 1GB/小时）Wi-Fi 固件调试日志的 `vendor.cnss_diag` 暗热源；
- **为什么排除方案 C**：未经本机 Wi-Fi/蓝牙共存实测就直接默认停用原厂 `vendor` 守护违背「无 120% 把握不默认动官方服务」原则；
- **方案 B 优势**：`v2.0.5` 代码保持 100% 纯净止血（只动 3 项已实锤问题），同时用一次纯运行时、结束即复原的 5 分钟小实验科学验证停用 `vendor.cnss_diag` 是否零副作用，再由用户决定后续是否做成 WebUI 默认关闭的可选开关。

### 核心改动（`MemTonic v2.0.5 / vc75`）
1. **彻底撤回 `MGLRU min_ttl_ms=1000` 干预，回归三星原厂 `0`**：
   - 25 小时前后实证：`min_ttl_ms=1000` 在 8GB RAM Plus + 高常驻负载下反而使 `kswapd0` CPU 速率增加 **+54%**（26h 烧 87.2min）、`allocstall` 速率 **+97%**、`compact_fail` 速率 **+287%**、新增 **+6 次**内核 `oom_kill`。
   - 实现：删除 `mglru_apply()` 与 `MGLRU_TTL_TARGET`；保留 `mglru_restore()` 并在 `memtonic.sh` 启动与 `stop`/`uninstall.sh` 中执行一次升级迁移清理，确保从 `v2.0.4` 热升级上来时自动把残余的 `1000` 还原回原厂 `0` 并清理 `$RUN/mglru_ttl.orig`。
2. **`PerfHAL` 息屏自动重建冷却由 `6h` 缩为 `2h`（`7200s`）**：
   - 实证：`11:51` 自动重建后仅 4 小时（`15:55`）Perflock 池再次耗尽，因 `21600s`（6h）冷却拦住，导致 `15:55–17:51` 近 2 小时连续 10 轮报错无法自愈。
   - 实现：`mt_lib.sh` 抽出常量 `PERFHAL_RECYCLE_COOL=7200` 用于自动重建冷却（亮屏通知限频维持 6h 不扰民；由于自动重建严格限定在息屏且非相机/非通话态，2h 冷却兼顾防抖与响应速度）。
3. **修复连续截屏重复记录 `screenshot_sentinel_on` 计数瑕疵**：
   - 实证：25h 内记录 `32 on / 13 off`，连拍截屏导致 WebUI 与描述卡片中截屏计数虚高。
   - 实现：`fluency_shield.sh` 在检测到新截屏时先检查 `[ -f "$SCREENSHOT_ACTIVE_FLAG" ]`；若已在避让窗口内仅静默顺延 `SCREENSHOT_END_TS` 30 秒，仅首次进入窗口时记录 `act=screenshot_sentinel_on`，保证与 `screenshot_sentinel_off` 严格 1:1 配对。
4. **WebUI 与 `action.sh` 诚实对齐（设计决策：极简去噪）**：
   - `webroot/index.html` 移除原先的「MGLRU 热页防抖」状态行与说明文案，避免界面展示已撤回的功能；`action.sh` 将 MGLRU 行改为只读观测文案（`原厂策略，不干预`）。

### 第二阶段：`vendor.cnss_diag` 5 分钟可逆实验设计（不进入 `v2.0.5` 默认代码）
- **操作**：记录 T0 基线 → 执行纯内存态 `stop vendor.cnss_diag`（不修改任何文件）→ 持续 5 分钟观测 Wi-Fi 连通性与延迟、蓝牙外设连接状态、`[wlan_logging_thread]` 与 `cnss-daemon` CPU 增量、`/data/vendor/log/wifi/` 字节增长、`dmesg` 异常、电池与 CPU 温度变化 → 实验结束立即执行 `start vendor.cnss_diag` 完整复原，呈报前后对照数据。

### 绝对红线
- 零系统分区改动、零 `drop_caches`、零杀应用进程、不动 RAM Plus、不动用户 NoActive 列表；
- 所有代码须通过 `verify_syntax.ps1`、`verify_versions.ps1`、`verify_drop_caches.ps1` 与真机隔离 `stop/start` 闭环验证。
