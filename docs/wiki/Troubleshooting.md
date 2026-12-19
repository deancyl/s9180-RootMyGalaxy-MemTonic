# 常见问题与排障

## 1. 模块开关置灰、`[▶️]` 和 `[< >]` 按钮消失

只要 `/data/adb/modules/<id>/update` 存在，KernelSU Manager 会锁定 Switch 并隐藏执行/WebUI 按钮；模块处于禁用态（存在 `disable`）时同样会隐藏按钮。
- 使用 **KernelSU `v3.3.2+`** 刷入时原生支持热安装，正常不会残留 `update`；
- 若为旧版残留，确认已合入最新文件后移除孤儿 `update` 标记并重新打开管理器（切勿在 `/data/adb/modules/` 下放同名 `id` 的 `.bak` 备份目录，会导致管理器列表崩溃）。

## 2. 2026-12-19 硬重启后解锁连卡两次 & 软重启卡顿

**实证结论：不是 KernelSU `v3.3.2` 或 `MemTonic` 造成的。**
- **硬重启死卡根因**：三星默认 `sync_vibration_with_notification=1` 使 `system_server` 主线程持 `NotificationManagerService` 锁同步调用 `hasHapticChannels() → MediaExtractor → openTypedAssetFile()`；当 `com.google.android.providers.media.module` 在后台高负载扫盘写锁（`pwrite/fdatasync/walCheckpoint` 阻塞 37–38.5s）时，会直接拖死 `system_server`。
- **放大因素**：机身 50℃ 降频、8GB RAM Plus 高换页、`external.db` 全盘扫描（62,992 项）、`/data/media/0/DCIM/OneDrive/` 下 3 个异常未来时间戳文件（`57402/57731` 年）。
- **软重启变卡**：`IAudioFlinger::dump` 超时挂起与 `camera.provider` 非致命 `signal 35` 在升级 `KSU v3.3.2` 前已存在。
- **建议排查方向**：可按需评估关闭 `settings put system sync_vibration_with_notification 0`（零重启斩断阻塞链），并离线检查 `external.db` 与异常未来时间戳文件。

## 3. AGH `20261218` 升级/软重启后 NetGuard 滞留 `fallback` 或 `/data/tombstones` 新增崩溃

- **现象**：AGH 明明在运行，但 NetGuard 一直停在 `fallback`（绕过 AGH 走 `223.5.5.5`）并摘掉 `OUTPUT` 劫持；或切网清理连接时产生 `ss` 的 `SIGSEGV` tombstone。
- **解决**：升级至 **[RMG NetGuard `v3.3.2 (vc47)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/netguard-v3.3.2)**——已上线 4 级 `agh_pid()` 验活、`ensure_agh_attached()` 自动脱离滞留 `fallback` 并补挂 v4/v6 劫持链、`history.log` 监听，以及将 `ss -K` 限定为 `ss -H -K -t -4/-6 -n`（`tombstone` 0 新增）。

## 4. `selinux_hide` 与 `device_config_sync_disabled=1` 已知待查项

- `ksud feature list` 中 `selinux_hide` 显示启用，但在历史 `dmesg` 日志中记录过 `-14`/`-38` 错误，尚需专项核实其实际挂载状态；
- 若 `cmd device_config get_sync_disabled_for_tests` 返回 `persistent`（`device_config_sync_disabled=1`），会阻断 `PackageWatchdog` 清理异常属性，可按需使用 `cmd device_config set_sync_disabled_for_tests none` 解除。

## 5. 息屏低温异常掉电：三星 + NoActive「系统外衣冻结真空」治理指南

在三星 One UI（`Freecess` 未启用 + 原生 `CachedAppOptimizer` 未开启）配合 NoActive 墓碑的环境下，预装在 `/product/app` 或 `/system_ext/app` 下的常规应用（例如 Gmail `com.google.android.gm`）会被 NoActive 默认视为系统应用豁免，从而落入“三不管冻结真空”。

当 MemTonic WebUI 首屏出现「息屏后台空转告警」且定性为 **`sys_exempt`（系统外衣冻结真空）** 时，可按需通过以下三步收编（兼顾省电与实时推送）：
1. **加入 NoActive 用户应用纳管**：在 `/data/system/NoActive_*/config/MasterConfig.json` 的 **`userAppSet`** 中添加该包名（注意：**不是 `systemAppSet`**，`systemAppSet` 是反过来把用户应用标为系统豁免）；
2. **配好 FCM 瞬时解冻**：在 `/data/system/NoActive_*/config/AdvanceConfig.json` 的 **`fcmAppSet`** 中加入该包名（若已装 LSPosed 模块 `fcmfix` 也一并勾选）；
3. **软重启生效并实机验收**：软重启后执行 `su -c 'pm freezer query 0#<包名>'`，确认返回 `isSystem: false` 且 `isIgnore: false` 即表示已成功纳入墓碑冻结。

## 6. One UI 9.0（`S9180ZHS8GZK4`）+ `DirtyFrag v1.19` 已知兼容坑点

（基于 2026-12-19 社区 Issue 与离线审计整理，**尚未在主力机实刷**）
- **`scene_resurgence` 冲突**：`DirtyFrag` 社区已确认会引发循环重启（`#288`），升级/测试前必须禁用或卸载；
- **`Zygisk Next 1.5.2` + LSPosed/Vector `v2.2`**：One UI 9 上存在 `android.ext.services` RRO `system_server` 循环崩溃风险，需预先准备 stub APK 与 `--system-server-max-retry=0`；
- **`samsung-v2.2`（`uapi: 5`）无 `v3.3.2` 原生热安装（`#3901`）**：刷模块需注意旧版 `update` 合并流程；
- **`DirtyFrag v1.19` 稳定性与 `GZK4` 已知问题**：存在重启失败（`#213`）、偶发掉 `su`/重启（`#221`）、`GZK4` `wifi7` 异常（`#146`）；且须配合 `diablow_ksu_mgr.apk`。

## 7. 基础问题速查

- **模块显示「已停止」**：完整重启会丢失临时 root，重新激活临时 root 后执行 `su -c 'sh /data/adb/modules/rmg_memtonic/service.sh'`。
- **WebUI 空白/仍显示旧版**：从最近任务划掉 KernelSU Manager 重开，并核对 `module.prop` 版本号。
- **提示「禁止重启 / staged rollback」**：表示 `/data/rollback/*/rollback.json` 存在 `state: enabling`，勿执行重启以免诱发回滚或丢失临时 root。
- **软重启后双模块还在吗**：在。framework 软重启不会结束守护进程（`/proc/uptime` 连续）；NetGuard `v3.3.2` 启动后会在 `+2s/+10s/+20s` 自动补齐劫持链并脱离滞留 `fallback`。
- **完整审计日志**：MemTonic 见 `/data/adb/modules/rmg_memtonic/run/memtonic.log`；NetGuard 执行 `doctor` 查看实时 10 项体检结果。
