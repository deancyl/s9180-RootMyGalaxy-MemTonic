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
| **RMG MemTonic** | [`v2.0.13 (vc83)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v2.0.13) **`Latest`** | 2026-12-24 | **动态 `eval` 泄漏根治 + `pid:starttime` + `ps+tr` 精确防误杀**：消除 `scan_extreme_rogue()` 两天半多占 ~11.8MB `VmData` 的泄漏（双 TSV 快照），`compact_memory` 加 15s 超时与锁 `trap`，`incident` 加锁与 30s 冷却，`stop` 降至 **`580 ms`**；继承 `v2.0.12` 通知同步震动防死锁开关与蓝牙/媒体库动态观测。 |
| **RMG NetGuard** | [`v3.4.1 (vc49)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/netguard-v3.4.1) | 2026-12-24 | **无损模块化拆分 + `ps+tr` 精确防误杀（11 项体检）**：`netguard.sh`（1,888→87 行）拆为 4 个分工子库，全链路 `pid:starttime` 与 `argv[0]/argv[1]` 精确核验消除 `pkill -f` 误杀（`refresh_clash_watch` `390 ms`、`doctor` `10 ok / 1 warn / 0 fail`）；继承 `v3.4.0` AGH 一键启停/白名单/1.2s·2.0s 两档纯 UDP。 |
| **RootMyGalaxy APK** | [`v0.2.37-ksu332 (vc32)`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.37-ksu332) | 2026-12-27 | **24 次独立进程重试 + Release 去调试弹窗 + 更新器修复**：保留 24 次重试并改为独立进程 `EXPLOIT_ATTEMPTS=1` + 3s 冷却 + 周期预热；切换非调试 `release` 包消除 Android 16 16KB 弹窗（`48.69 MiB`）；修复误报 `MemTonic v2.0.13` 更新；内嵌 **KernelSU v3.3.2 (32767 / UAPI v7)**。 |

完整历史记录见：
- [`modules/rmg_memtonic/CHANGELOG.md`](modules/rmg_memtonic/CHANGELOG.md)
- [`output/CHANGELOG.md`](output/CHANGELOG.md)（RMG NetGuard）
- [Wiki · 版本记录](docs/wiki/Version-History.md) ｜ [Wiki · 常见问题](docs/wiki/Troubleshooting.md) ｜ [Wiki · 安全边界与架构](docs/wiki/Architecture.md)

---

## 🛡️ 双模块目录结构

```text
modules/
├── rmg_memtonic/                ← v2.0.13 (vc83)：双核心守护（零 drop_caches）
│   ├── module.prop / customize.sh / hotinstall.sh / service.sh / action.sh / uninstall.sh
│   ├── webroot/index.html       ← WebUI 看板（含息屏耗电双告警卡、蓝牙/媒体库动态观测、通知同步震动开关）
│   └── scripts/
│       ├── mt_lib.sh            ← pid:starttime、ps+tr 精确清场、zram_wbl 护航、incident 锁限流
│       ├── memtonic.sh          ← 主守护（双 TSV 极端熔断、timeout+trap 压实、PerfHAL/温控/CFS）
│       └── fluency_shield.sh    ← 前台防线（相机大核绑定、截屏避让、息屏收尾）
└── rmg_netguard/                ← v3.4.1 (vc49)：0 常驻 Shell + 模块化 4 子库 + 双 inotifyd
    ├── module.prop / customize.sh / hotinstall.sh / service.sh / action.sh / uninstall.sh
    ├── webroot/index.html       ← WebUI 11 项全栈体检 + AGH 直控/白名单/一键修复
    └── scripts/
        ├── netguard.sh          ← 薄入口与 CLI 路由（87 行）
        ├── ng_core.sh           ← 日志/锁/模式、pid:starttime、ps+tr 精确校验与 AGH 多级探测
        ├── ng_net.sh            ← UID 0 防倒灌路由（17500→24500 nop）、ss -K 僵死清理与 tun+ 旁路
        ├── ng_clash.sh          ← Clash YAML/override 补丁、双 inotifyd 自愈与 sync_all/do_stop
        ├── ng_agh_diag.sh       ← AGH YAML 审计修复、白名单 CRUD 与 11 项 doctor/repair/status
        ├── on_agh.sh            ← AGH 生命周期与 history.log 防抖联动
        └── on_clash.sh          ← Clash 配置/覆写变更防死锁补丁联动
```

---

## 📲 快速使用与升级

1. （仅限 `S9180ZHS8FZG1` 及更早）安装 [`rootmygalaxy-0.2.37-ksu332.apk`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.37-ksu332) 与官方 [KernelSU Manager v3.3.2 (32767)](https://github.com/tiann/KernelSU/releases/tag/v3.3.2)；
2. 打开 RootMyGalaxy 一键激活临时 Root，确认 KernelSU 管理器显示「工作中（越狱模式）」；
3. 在管理器「模块」页按需刷入 `MemTonic-v2.0.13.zip` 与 `rmg-netguard-v3.4.1.zip`（**支持 `v3.3.2` 原生免重启热安装**）；
4. 点开各模块卡片 `[< >]` 按钮查看 WebUI：MemTonic 检查健康分与息屏哨兵，NetGuard 执行 11 项全栈体检（目标 `fail=0`）。

> 详细排障与 One UI 9.0 升级前注意事项见 [Wiki · 安装与升级](docs/wiki/Installation.md) 与 [2026-12-19 调研报告](docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md)。

---

## 🧾 最新产物校验指纹（SHA256）

| 产物 | 大小（字节） | SHA256 |
|---|---:|---|
| `MemTonic-v2.0.13.zip` | `140,084` | `23bdaac4dfb04055b2370bd9743b73a65a3951e0fc38e4723cd33553423fd1fe` |
| `rmg-netguard-v3.4.1.zip` | `38,582` | `4f81507bd71d737aa8a2d59dfafb79003704c7c5577a51eb0276cfb86b31eb58` |
| `rootmygalaxy-0.2.37-ksu332.apk` | `51,055,326` | `980a0f0b1b50114f08366a1c54b2935aeb914d7e278e2b96ba9d671ed03f8c73` |
| `ksud-dm3q-S9180ZHS8FZG1-332-kdp` | `5,420,920` | `f8d2c09d44cc2a609a04c3885cdbfcae63587f69470077f27cd5550dd42ccb0b` |
| `android13-5.15_kernelsu-dm3q-S9180ZHS8FZG1-332.ko` | `507,272` | `6a14abfdec3f3e39bb2a1ac125721afefe5a52997adc47762a09905c2aca0253` |

---

## ⚠️ 免责声明与致谢

- 本项目基于公开安全漏洞研究与学习交流使用，请操作前备份个人数据，勿用于违法用途。
- 致谢：[BuSung-dev/Root-My-Galaxy](https://github.com/BuSung-dev/Root-My-Galaxy)、[KernelSU](https://github.com/tiann/KernelSU) / [ReSukiSU](https://github.com/ReSukiSU/KernelSU)、以及 `CVE-2026-43499` / `CVE-2026-43284` 研究者。
