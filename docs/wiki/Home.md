# RootMyGalaxy · RMG MemTonic & NetGuard Wiki

本 Wiki 配套 **Samsung Galaxy S23 Ultra（`SM-S9180`）免熔断临时 Root 套件**，覆盖：
- **RootMyGalaxy `v0.2.36-ksu332`**：内嵌 KernelSU `v3.3.2 (32767 / UAPI v7)` 临时 Root 激活端；
- **RMG MemTonic `v2.0.13 (vc83)`**：双核心、零 `drop_caches` 的性能 / 温控 / UFS 闪存 / 息屏隐性耗电守护模块；
- **RMG NetGuard `v3.4.1 (vc49)`**：零常驻 Shell 的模块化 DNS / 路由防倒灌 / AGH + Clash 协同护栏模块。

## 快速导航

| 页面 | 内容 |
|---|---|
| [安装与升级](Installation) | `FZG1` 四步安装、`v3.3.2` 原生热升级与 One UI 9.0 (`GZK4`) 升级前警告 |
| [常见问题与排障](Troubleshooting) | 2026-12-19 硬重启卡死/软重启卡顿、AGH `fallback`/`ss -K`、冻结真空、One UI 9 模块冲突 |
| [版本记录](Version-History) | `MemTonic`、`NetGuard`、`RootMyGalaxy` 与 `GZK4` 调研完整时间线 |
| [安全边界与工作原理](Architecture) | 双核心零 `drop_caches`、UFS 护航、NetGuard 路由架构、KDP 勘误与 CVE 状态表 |

## 当前发布基线（2026-12-24）

- **RMG MemTonic**：[`v2.0.13 (vc83)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v2.0.13)（`Latest`）— 根治动态 `eval` 泄漏 + `pid:starttime` + `ps+tr` 精确防误杀 + 压实超时锁 `trap` + `incident` 限流
- **RMG NetGuard**：[`v3.4.1 (vc49)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/netguard-v3.4.1)（`--latest=false`）— 无损拆分 4 子库 + `pid:starttime` + `ps+tr` 精确防误杀 + 11 项体检
- **RootMyGalaxy APK**：[`v0.2.36-ksu332`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.36-ksu332) — 内嵌 `KernelSU v3.3.2 (32767 / UAPI v7)`（仅限 `S9180ZHS8FZG1` 及更早；设备端已于 `2026-12-24` 从 `ksu331` 无痛升级对齐）
- **最新进度报告**：[`2026-12-24` 静态审计实机复核、三模块安全加固与 RootMyGalaxy APK 对齐](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-24-static-audit-hardening-and-apk-sync.md) ｜ [`2026-12-19` `GZK4` 调研报告](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md)

## 一分钟状态自检

```sh
# 1. MemTonic 守护状态
su -c 'sh /data/adb/modules/rmg_memtonic/scripts/memtonic.sh status'

# 2. NetGuard 10 项全栈体检（只读）
su -c '/system/bin/sh /data/adb/modules/rmg_netguard/scripts/netguard.sh doctor'
```

或在 KernelSU 管理器 →「模块」→ 点击对应卡片 `[< >]` 打开 WebUI 查看实时面板。
