# 版本记录

## 调研里程碑

| 日期 | 里程碑 | 关键结论 |
|---|---|---|
| **2026-12-27** | **黑屏/临时 Root 失败 RCA + `v0.2.37-ksu332 (vc32)` Release 加固** | ① 黑屏确认面板关闭且内核/用户态存活，主因被 uptime 放大的 `5.15.189` `binder: Unexpected outstanding_txns`（`~982 行/秒`）冲刷 `last_kmsg`；澄清 `12-25`/`12-26` `PF_UR` 为主动 `SoftReboot`；② 重建并发布非调试 `release` 包 `v0.2.37-ksu332 (vc32)`（保留 24 次独立进程重试 + 3s 冷却、消除 16KB 弹窗与误报 `2.0.13` 更新）；③ 加固 `04-deploy-device.ps1` 默认 `v3.3.2` 与 ADB 冷启动判定。详见 [2026-12-27 报告](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-27-rmg-v0.2.37-blackscreen-rca-and-hardening.md) |
| **2026-12-24** | **静态审计实机复核、三模块加固与 APK 对齐** | 实测确认旧副本 `v1.9.1` 未运行，修复活跃三模块 `eval` 泄漏/`pid:starttime`/`pkill -f` 误杀/Toybox `awk RS="\0"` 兼容性/压实超时锁 `trap`/`incident` 限流/`QSpeed` 止损 `20%`；设备 `RootMyGalaxy` APK 从 `ksu331 (uapi:5)` 无痛升级至 `v0.2.36-ksu332 (uapi:7)`。详见 [2026-12-24 进度报告](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-24-static-audit-hardening-and-apk-sync.md) |
| **2026-12-19** | **One UI 9.0 (`S9180ZHS8GZK4`) 三门禁审计 + 硬重启卡死排查** | ① 定位硬重启连卡两次根因为 `sync_vibration_with_notification=1` + `MediaProvider` `external.db` 写锁阻塞 `NMS` 锁（非 KSU 故障）；② 实证 `Dirty Wrap` (`CVE-2026-145930`) 因 `# CONFIG_TLS is not set` 不可用；③ 解包官方 `GZK4` `boot.img` 证实 `GhostLock` (`43499`) 已修、`DirtyFrag` (`43284`)/`TimerRoot` (`98260`)/`1Root` (`99491`) 未修；④ `DirtyFrag v1.19 + diabl0w/KernelSU samsung-v2.2 (Enforcing)` 通过脱离实机静态/符号/BTF/主机审计（尚未本机实刷）；⑤ 勘误 `FZG1` 与 `GZK4` 均启用 `CONFIG_UH/RKP/KDP/KDP_CRED/KDP_NS=y`。详见 [2026-12-19 调研报告](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md) |

## RMG MemTonic

| 版本 | 日期 | 白话速览与核心技术变更 |
|---|---|---|
| **v2.0.13 (vc83)** `Latest` | 2026-12-24 | 根治 `scan_extreme_rogue()` 动态 `eval` 泄漏（双 TSV 快照，消除两天半多占 ~11.8MB `VmData`）；全链路 `pid:starttime`；`ps -A + tr '\0' '\n'` 精确防误杀（`stop` `580ms`）；`compact_memory` 子 shell `timeout -k 3 15` + 锁 `trap`；`incident` 锁与 30s 冷却；复用 `rollback_enabling_count()` |
| **v2.0.12 (vc82)** | 2026-12-21 | 剔除智能眼镜死变量改为通用白名单；新增通知同步震动防死锁 WebUI 开关；蓝牙与媒体库动态观测；息屏 FGS(≥25%) 只读观测与温控日志 10 分钟节流 |
| **v2.0.11 (vc81)** | 2026-12-17 | **息屏隐性耗电与“冻结真空”只读观测哨兵**（0 新增唤醒、亮屏 0-fork 跳过）：监测息屏持续 ≥10min 的非前台空转（≥15% 单核）与高频 GPS，低频定性三星 + NoActive `sys_exempt` 冻结真空，WebUI 新增状态行与双告警卡直出 `userAppSet` + `fcmAppSet` 治理指引 |
| **v2.0.10 (vc80)** | 2026-12-09 | **UFS 闪存护航方案 B1**：`zram_wbl_apply()` 稳态 0-fork 快路径 + 软重启 15s 内即刻重锁 + 挂入主循环零额外唤醒防跨日重填 |
| **v2.0.9 (vc79)** | 2026-12-08 | **UFS 闪存护航上线**（保留 12GB 纯内存 zram，仅限流 RAM Plus 闪存回写 `writeback_limit=0`）+ 撤回 `wmark=60` 实验回归原厂 `37` + 修复 `thermal_top_culprit()` `top_pct` 溢出 |
| **v2.0.8 (vc78)** | 2026-12-06 | 只读温控过热护航（`>=42°C` 或 `SIOP<100` 避让压实并定位 CPU 元凶）+ `wmark=60` 实验（已于 `v2.0.9` 撤回）+ Dropbox `signal 35` HAL 堆栈分流 |
| **v2.0.7 (vc77)** | 2026-12-02 | 后台 CFS 权重收敛（保留三星原厂 `top-app=20480` 动态提权，仅降 `background=256`、`system-background=512`） |
| **v2.0.6 (vc76)** | 2026-12-01 | 默认停用高通 `vendor.cnss_diag` 调试日志（实测降写 ~3.3GB/h，可逆一键恢复） |
| **v2.0.5 (vc75)** | 2026-12-01 | 25h 实测纠偏：撤回 `MGLRU min_ttl_ms=1000` 回归 `0`；PerfHAL 息屏重建冷却 `6h→2h`；修复连拍截屏 `on` 日志重复 |
| **v2.0.4 (vc74)** | 2026-11-30 | 修复 `camera_guard_off` 息屏滞留（P0）；三段式零风险 PerfHAL 自愈；`FR-9` 改为默认关闭高阈值应急开关 |
| **v2.0.3 (vc73)** | 2026-11-25 | 修复 `screen_off()` 误缓存假背光节点（`panel` → `panel0-backlight`）；新增 PerfHAL Perflock 耗尽哨兵；修复息屏碎片整理死条件 |
| **v2.0.2 (vc72)** | 2026-11-21 | `get_top_app_info` 补 `oom_score_adj == 0` 校验；`fluency_shield` 0-fork 息屏省电重构 |
| **v2.0.1 (vc71)** | 2026-11-20 | KernelSU 3.3.1 深度合规、卡片 `update` 锁定自愈、修复 `mt_lib.sh` source `$0` 误算、全面零 `drop_caches` |
| **v2.0.0 (vc70)** | 2026-11-19 | 架构从多子守护收敛至双核心（`memtonic.sh` + `fluency_shield.sh`） |
| v1.13.12–v1.13.22 | 2026-11-04~12-10 | FR-4 零 fork 扫描、审计 9 项修复、FR-RN1、FR-SS 等历史架构阶段（完整条目见 `modules/rmg_memtonic/CHANGELOG.md`） |

## RMG NetGuard

> 全部 `netguard-v*` Release 均附带 `--latest=false`，保持 `MemTonic` 为仓库 `Latest`。

| 版本 | 日期 | 白话速览与核心技术变更 |
|---|---|---|
| **v3.4.1 (vc49)** | 2026-12-24 | 无损拆分 `netguard.sh`（1,888→87 行）为 4 个子库（`ng_core`/`ng_net`/`ng_clash`/`ng_agh_diag`）；补齐 `pid:starttime` 与 `ps -A + tr '\0' '\n'` 精确校验防误杀（`refresh_clash_watch` `390ms`，`doctor` `10 ok / 1 warn / 0 fail`） |
| **v3.4.0 (vc48)** | 2026-12-21 | WebUI 新增 AGH 一键启停/重启、纯 UDP `1.2s`/`2.0s` 两档联动、域名快捷白名单、僵死连接清理与第 11 项日志遥测；修复 AGH 离线熔断误报 |
| **v3.3.2 (vc47)** | 2026-12-19 | 根治软重启/AGH `20261218` 过期 `agh.pid` 导致永久滞留 `fallback`（4 级 `agh_pid()` 验活 + `ensure_agh_attached()` + `manual_detach` 隔离 + `history.log` 监听）；修复 Android 16 裸 `ss -K` 空指针 SIGSEGV（限定 `-t -4/-6`） |
| **v3.3.1 (vc46)** | 2026-12-17 | 白名单护栏新增 `@@||mtalk.google.com^`；新增第 10 项只读体检探针 `fcm_health`（IPv6 `53` 边界 / `5228` 连接 / `GmsAlarmManager`） |
| **v3.3.0 (vc45)** | 2026-12-16 | 上线 WebUI 9 项全栈坑点体检（`doctor`）与一键修复（`repair`），含 `clash_stale` 内存未重载告警与 `9>&-` 锁句柄防死锁 |
| **v3.2.6 (vc44)** | 2026-12-15 | 强制 `sniffer.override-destination: false` 防止 HTTP IP 直连被篡改触发 B 站重传；配合 AGH 纯 UDP `1.2s` 对齐 `netd` 3s 红线 |
| **v3.2.5 (vc43)** | 2026-12-14 | 升级为 `sniffer + geosite:cn / geosite:private` 防死锁架构；适配 AGH `aghctl` 双路径与原子重命名（`:ndwy`）；清除离线态被墙 DoH |
| **v3.2.4 (vc42)** | 2026-12-13 | 解决 B 站 MCDN / 国内直连 `0.0.0.0` 黑屏重传；`ASH_STANDALONE` 三层硬隔离 + 显式 `/system/bin/ip`；`mksh` 安全 `flock` |
| **v3.2.3 (vc41)** | 2026-12-12 | 审计 8 项加固：纯只读 `status`、`disable`/`remove` 硬尊重、保护国内 DoH URL、`override.json` 监听、回归测试套件 |
| **v3.2.2 (vc40)** | 2026-12-12 | 自建永不被 `netd` 删除的私有锚点 `pref 24500 nop`（`17500 → 24500`），根治切纯 5G 倒灌 `tun0` 死循环 |
| **v3.2.1 (vc39)** | 2026-12-08 | `pref 17500` 收紧掩码 `fwmark 0x0/0x3ffff` 且 `mode=auto` 常驻零竞态 |

## RootMyGalaxy APK

| 版本 | 日期 | 内嵌驱动 | 说明 |
|---|---|---|---|
| **v0.2.37-ksu332 (vc32)** | 2026-12-27 | KernelSU `v3.3.2 (32767 / UAPI v7)` | 推荐；非调试 Release（`48.69 MiB`，无 16KB 警告弹窗）、24 次独立进程重试 + 3s 冷却 + 周期预热、修复误报 `2.0.13` 更新、单行版本展示、PC `04-deploy-device.ps1` 加固 |
| v0.2.36-ksu332 | 2026-12-12 | KernelSU `v3.3.2 (32767 / UAPI v7)` | 原生热安装（`#3901`）、`init` mount namespace（`#4032`）、禁用 `ksud execve` hook（`#4048`） |
| v0.2.36-ksu331 | 2026-11 | KernelSU `v3.3.1 (32680)` | 历史变体 |
| v0.2.36-ksu330 | 2026-11 | KernelSU `v3.3.0 (32601)` | 历史变体 |
| v0.2.36-fzg1 | 2026-10 | KernelSU `v3.2.5 (32525)` | 原版基线 |
