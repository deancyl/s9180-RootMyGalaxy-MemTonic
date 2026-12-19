# RootMyGalaxy & MemTonic / NetGuard (Samsung Galaxy S23 Ultra)

> 🚀 **专为三星 Galaxy S23 Ultra（`SM-S9180`）打造的免熔断（Zero-Knox）临时 Root 套件与双模块守护生态**  
> 基于上游 [BuSung-dev/Root-My-Galaxy](https://github.com/BuSung-dev/Root-My-Galaxy) `v0.2.36`，针对港版/国行 `S9180ZHS8FZG1`（骁龙 8 Gen 2 for Galaxy）深度移植，内嵌 **KernelSU v3.3.2 (32767 / UAPI v7)** `late-load` 引擎，配套 **RMG MemTonic**（性能/内存/闪存/耗电守护）与 **RMG NetGuard**（零常驻 Shell DNS/路由护栏）。

> ⚠️ **【核心安全边界：纯内存态临时 Root】**  
> 本项目全部机制均为**纯内存态运行**：**绝不刷写系统只读分区**（`/system`、`/vendor`、`/product`）、**绝不解锁 Bootloader**、**保持 Knox `0x0` 不熔断**。完整重启后自动恢复原厂纯净状态。

---

## 📱 机型与固件兼容性矩阵 (Compatibility Matrix)

| 分级 | 设备 / 平台 | 固件 / SPL 基线 | 状态说明 |
|---|---|---|---|
| **Tier 1（官方深度实测）** | **Galaxy S23 Ultra**（`SM-S9180`，港版/国行） | **`S9180ZHS8FZG1`**（One UI 8.5 / Android 16，SPL **`2026-07-05`** 及更早） | **100% 实机验证与日常主力支持**。全链路通过符号硬门禁、`KernelSU v3.3.2 (32767)` 三端对齐及双模块闭环验收。 |
| **研究阶段（脱离实机验证，未实刷）** | **Galaxy S23 Ultra**（`SM-S9180` `TGY`） | **`S9180ZHS8GZK4`**（One UI 9.0 / Android 17，SPL **`2026-11-05`**，Bit 8） | 本仓库原版 `GhostLock`（`CVE-2026-43499`）**已修复**；实锤 `DirtyFrag`（`CVE-2026-43284`）未修复。社区路线 `DirtyFrag v1.19 + diabl0w/KernelSU samsung-v2.2 (Enforcing)` 已通过脱离实机的符号/BTF/vermagic/主机测试，**尚未本机实刷**。详见 [2026-12-19 调研报告](docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md)。 |
| **明确不支持 / 严禁尝试** | Exynos 机型 / 非三星设备 / **2026-12 及以后补丁** | 任意 | `Dirty Wrap`（`CVE-2026-145930`）因 `# CONFIG_TLS is not set` **不可用**；勿运行来源不明且含后门/关 SELinux 的第三方 exploit。 |

> **历史文档勘误**：早期报告曾误写 `FZG1` 无 KDP 写保护；经核对 `kernel.config` 与实机 `dmesg`，`FZG1` 与 `GZK4` 均启用 **`CONFIG_UH/RKP/KDP/KDP_CRED/KDP_NS=y`**。

---

## 📦 当前版本总览（Releases）

> ⚠️ **发版标记约定**：本仓库同时托管双模块，`MemTonic` 保持 GitHub **`Latest`** 标记，发布 `netguard-v*` 时固定附加 `--latest=false`。

| 组件 | 最新版本 | 发布日期 | 白话速览 + 核心技术亮点 |
|---|---|---|---|
| **RMG MemTonic** | [`v2.0.11 (vc81)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v2.0.11) **`Latest`** | 2026-12-17 | **息屏隐性耗电哨兵 + 双核心零 `drop_caches` 极简架构**：新增息屏空转（≥15% 单核持续 ≥10min）与高频 GPS 只读监测，自动识别三星 + NoActive“系统外衣冻结真空（`sys_exempt`）”并在 WebUI 首屏直出治理指引；同时集成 UFS 闪存护航（RAM Plus `writeback_limit=0`，0-fork 快路径）、`cpuctl cpu.shares` 梯度收敛、`vendor.cnss_diag` 静音、三段式 PerfHAL 自愈与只读温控护航。 |
| **RMG NetGuard** | [`v3.3.2 (vc47)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/netguard-v3.3.2) | 2026-12-19 | **零常驻 Shell DNS/路由护栏（10 项体检 + 一键修复）**：`v3.3.2` 根治软重启/升级 AGH `20261218` 后因过期 `agh.pid` 永久滞留 `fallback` 绕过态（4 级 `agh_pid()` 验活 + `ensure_agh_attached()` 自动补挂 v4/v6 + `manual_detach` 隔离），并修复 Android 16 裸 `ss -K` 触发的空指针 SIGSEGV 崩溃（限定 `-t -4/-6`）；集成 `pref 24500 nop` 锚点、`17500 → 24500` 防倒灌、Clash `sniffer/geosite:cn` 与 `mtalk.google.com` / `interface.bilibili.com` 白名单护栏。 |
| **RootMyGalaxy APK** | [`v0.2.36-ksu332`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.36-ksu332) | 2026-12-12 | 内嵌 **KernelSU v3.3.2 (32767 / UAPI v7)** 增强变体，支持原生模块热安装（`#3901`）、`init` mount namespace（`#4032`）与 `late-load` 稳定性强化（`#4048`）。仅适用于 `S9180ZHS8FZG1` 及更早补丁。 |

完整历史记录见：
- [`modules/rmg_memtonic/CHANGELOG.md`](modules/rmg_memtonic/CHANGELOG.md)
- [`output/CHANGELOG.md`](output/CHANGELOG.md)（RMG NetGuard）
- [Wiki · 版本记录](docs/wiki/Version-History.md) ｜ [Wiki · 常见问题](docs/wiki/Troubleshooting.md) ｜ [Wiki · 安全边界与架构](docs/wiki/Architecture.md)

---

## 🛡️ 双模块目录结构

```text
modules/
├── rmg_memtonic/                ← v2.0.11 (vc81)：双核心守护（零 drop_caches）
│   ├── module.prop / customize.sh / hotinstall.sh / service.sh / action.sh / uninstall.sh
│   ├── webroot/index.html       ← WebUI 看板（含息屏隐性耗电双告警卡）
│   └── scripts/
│       ├── mt_lib.sh            ← 0-fork 采集、zram_wbl 护航、温控/冻结真空判定
│       ├── memtonic.sh          ← 主守护（息屏耗电哨兵、PerfHAL、cnss_diag、CFS 梯度）
│       └── fluency_shield.sh    ← 前台防线（相机大核绑定、截屏避让、息屏收尾）
└── rmg_netguard/                ← v3.3.2 (vc47)：0 常驻 Shell + 事件驱动 inotifyd
    ├── module.prop / customize.sh / hotinstall.sh / service.sh / action.sh / uninstall.sh
    ├── webroot/index.html       ← WebUI 10 项全栈体检 + 一键修复面板
    └── scripts/
        ├── netguard.sh          ← 核心规则/路由/补丁/doctor/repair 引擎（ASH_STANDALONE 隔离）
        ├── on_agh.sh            ← AGH 生命周期与 history.log 防抖联动
        └── on_clash.sh          ← Clash 配置/覆写变更防死锁补丁联动
```

---

## 📲 快速使用与升级

1. （仅限 `S9180ZHS8FZG1` 及更早）安装 [`rootmygalaxy-0.2.36-ksu332.apk`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.36-ksu332) 与官方 [KernelSU Manager v3.3.2 (32767)](https://github.com/tiann/KernelSU/releases/tag/v3.3.2)；
2. 打开 RootMyGalaxy 一键激活临时 Root，确认 KernelSU 管理器显示「工作中（越狱模式）」；
3. 在管理器「模块」页按需刷入 `MemTonic-v2.0.11.zip` 与 `rmg-netguard-v3.3.2.zip`（**支持 `v3.3.2` 原生免重启热安装**）；
4. 点开各模块卡片 `[< >]` 按钮查看 WebUI：MemTonic 检查健康分与息屏哨兵，NetGuard 执行 10 项全栈体检（目标 `10/10` 正常）。

> 详细排障与 One UI 9.0 升级前注意事项见 [Wiki · 安装与升级](docs/wiki/Installation.md) 与 [2026-12-19 调研报告](docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md)。

---

## 🧾 最新产物校验指纹（SHA256）

| 产物 | 大小（字节） | SHA256 |
|---|---:|---|
| `MemTonic-v2.0.11.zip` | `132,136` | `d527482e565da1f3804d8f9f7893a608342d365214d9d159f15ffc5301cae7d3` |
| `rmg-netguard-v3.3.2.zip` | `28,622` | `7e0fad76a51edd275e8ab0638bbc4e5a1385c1b472a896a05e598fe1c2551912` |
| `rootmygalaxy-0.2.36-ksu332.apk` | `68,342,066` | `d8db856b178537c8763435cb1661f290b150da0dc0d0bc228240fedf16c8da4b` |
| `ksud-dm3q-S9180ZHS8FZG1-332-kdp` | `5,420,920` | `f8d2c09d44cc2a609a04c3885cdbfcae63587f69470077f27cd5550dd42ccb0b` |
| `android13-5.15_kernelsu-dm3q-S9180ZHS8FZG1-332.ko` | `507,272` | `6a14abfdec3f3e39bb2a1ac125721afefe5a52997adc47762a09905c2aca0253` |

---

## ⚠️ 免责声明与致谢

- 本项目基于公开安全漏洞研究与学习交流使用，请操作前备份个人数据，勿用于违法用途。
- 致谢：[BuSung-dev/Root-My-Galaxy](https://github.com/BuSung-dev/Root-My-Galaxy)、[KernelSU](https://github.com/tiann/KernelSU) / [ReSukiSU](https://github.com/ReSukiSU/KernelSU)、以及 `CVE-2026-43499` / `CVE-2026-43284` 研究者。
