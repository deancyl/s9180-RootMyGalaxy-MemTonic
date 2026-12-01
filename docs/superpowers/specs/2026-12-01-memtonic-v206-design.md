# RMG MemTonic v2.0.6 (vc76) 设计规格：高通 Wi-Fi 诊断日志静音（`vendor.cnss_diag` 可逆开关）

- **日期**：2026-12-01
- **目标机型**：Samsung Galaxy S23 Ultra (`SM-S9180` / `S9180ZHS8FZG1` / Android 16 / KernelSU 3.3.1 临时 Root)
- **前置实证**：`2026-12-01` 6 分钟（360 秒）实机可逆对照实验
  - 停服前 10 秒：`/data/vendor/log/wifi/` 写入 `9.38 MB`（`cnss_fw_logs` `+8.99 MB` + `host_driver_logs` `+0.39 MB`，折合 **~3.3 GB/小时**），累计烧 CPU `2h49m`；
  - `stop vendor.cnss_diag` 后 360 秒：日志目录写入 **`0 字节`**、`[wlan_logging_thread]` 仅 `+0.24s`（`0.067%` CPU）、`cnss-daemon` `+0 ticks`、`wlan0` 收发正常（`0 error / 0 新增 drop`）、蓝牙 2 台设备全程不断连、`dmesg` 零报错、充电态电池与 CPU 温度反降 `0.4~1.2°C`；执行 `start vendor.cnss_diag` 可秒级复原。

---

## 一、核心设计与安全红线

1. **默认行为（经用户确认）**：
   - **默认停用 `vendor.cnss_diag`**：模块启动时若检测本机存在且正在运行 `vendor.cnss_diag`（`getprop init.svc.vendor.cnss_diag == running`），且不存在用户保留标志 `$RUN/cnss_diag.keep`，则调用标准 Android `init` 语义 `stop vendor.cnss_diag` 将其静音，并写入 `$RUN/cnss_diag.was_running` 记录原厂状态。
   - **绝不触碰 `cnss-daemon`**：只停用纯调试日志写入服务 `vendor.cnss_diag`（`init.target.rc` 中独立的 `oneshot` 服务），Wi-Fi 硬件通信守护 `cnss-daemon` 100% 保持原样。
   - **跨机型安全退化**：若设备无 `vendor.cnss_diag` 服务（`getprop` 为空），静默跳过不报错，WebUI 自动显示「当前机型无此服务」并禁用切换按钮。
2. **完整可逆闭环**：
   - **WebUI 一键切换**：提供「恢复原厂 Wi-Fi 诊断日志 / 开启 Wi-Fi 诊断日志静音」按钮，分别调用 `memtonic.sh cnss_diag_restore`（落盘 `$RUN/cnss_diag.keep` 并 `start vendor.cnss_diag`）与 `memtonic.sh cnss_diag_silence`（移除 `$RUN/cnss_diag.keep` 并 `stop vendor.cnss_diag`）。
   - **停服/卸载自动复原**：`memtonic.sh stop` 与 `uninstall.sh` 通过 `restore_all_on_exit()` 调用 `cnss_diag_restore`，凡由 MemTonic 停用的 `vendor.cnss_diag` 必然自动执行 `start vendor.cnss_diag` 复原。
   - **每小时轻巡检自愈**：若开启静音期间被系统意外拉起，每 60 分钟 `health_snap` 周期自动补停（已停时仅 1 次 `getprop`，近零开销）。
3. **绝对红线不变**：零系统分区修改、零 `drop_caches`、零杀应用进程、不动 RAM Plus、不动 NoActive 白名单、MGLRU 保持原厂 `0` 不干预。
