# 安装与升级

## 一、前提核对（务必先看）

| 项目 | 当前官方支持（`FZG1`） | One UI 9.0 研究线（`GZK4`，未实刷） |
|---|---|---|
| 机型 | Samsung Galaxy S23 Ultra `SM-S9180` | 同左（港版 `TGY` / `OZS`） |
| 固件 | **`S9180ZHS8FZG1`**（One UI 8.5 / Android 16，SPL `2026-07-05` 及更早） | **`S9180ZHS8GZK4`**（One UI 9.0 / Android 17，SPL `2026-11-05`，Bit 8） |
| 可用临时 Root 入口 | 本仓库 **`v0.2.36-ksu332`**（`GhostLock` / `CVE-2026-43499`） | **原版 `GhostLock` 已失效**；社区 `DirtyFrag v1.19 + diabl0w/KernelSU samsung-v2.2` 已通过脱离实机静态审计，**尚未本机实刷** |
| 状态 | 未解锁 Bootloader、Knox `0x0` | 同左 |

> ⚠️ **防踩坑红线**：
> - 若仍在 `FZG1`：请保持禁用 OTA（`com.wssyncmldm` / `com.sec.android.soagent`），切勿直接升至 `2026-12` 及以后安全补丁或 Bit 9 固件。
> - 若计划升级 One UI 9.0：**仅可考虑锁死 `S9180ZHS8GZK4`（`HOME_CSC`，Bit 8）**，升级前必须完整备份数据，先禁用 `scene_resurgence` 与 `zygisk_lsposed`，并预先准备 `android.ext.services` stub APK 防 RRO 循环崩溃。详情见 [2026-12-19 调研报告](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-19-gzk4-audit-and-freeze-rca.md)。

---

## 二、`S9180ZHS8FZG1` 四步安装

1. **下载前置 APK 与管理器**：从 Release 下载 [`rootmygalaxy-0.2.36-ksu332.apk`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/releases/tag/v0.2.36-ksu332)（内嵌 `KernelSU v3.3.2 / 32767 / UAPI v7`，核对 `SHA256: d8db856b…8da4b`）及官方 [KernelSU Manager v3.3.2 (32767)](https://github.com/tiann/KernelSU/releases/tag/v3.3.2)。
2. **激活临时 Root**：打开 RootMyGalaxy，一键触发 `late-load`；完成后 KernelSU 管理器应显示「工作中（越狱模式）」。
3. **安装配套模块**（按需）：
   - **RMG MemTonic**：刷入 `MemTonic-v2.0.11.zip`（`Latest`）
   - **RMG NetGuard**：刷入 `rmg-netguard-v3.3.2.zip`（如同时使用 AdGuardHome / Clash）
4. **验收**：点开各模块卡片 `[< >]` 进入 WebUI。MemTonic 确认双守护运行且无 `update` 锁定；NetGuard 运行「10 项全栈体检」确认 `10/10` 正常。

---

## 三、升级与免重启热安装

- 在 **KernelSU `v3.3.2+`** 越狱模式下，`ksud module install <zip>` 已原生支持 **`MODULE_HOT_INSTALL_REQUEST=true` 热安装**：刷入新版 ZIP 后会直接合并至 `/data/adb/modules/<id>` 并调用 `hotinstall.sh`，**不会残留 `update` 锁定标记，无需重启手机**。
- 在旧版 `ksud <= 3.3.1` 环境下，需确认 `/data/adb/modules/<id>/update` 已被清理，否则管理器会将开关置灰并隐藏 `[▶️]` 与 `[< >]` 按钮。
- 若仅手动替换脚本，须执行对应 `stop` + `service.sh` 使其生效（**不要**使用软重启来加载脚本更新）：

```sh
# MemTonic 重载（stop 会全量还原 CFS 梯度、cnss_diag、zram writeback_limit）
su -c 'sh /data/adb/modules/rmg_memtonic/scripts/memtonic.sh stop'
su -c 'sh /data/adb/modules/rmg_memtonic/service.sh'

# NetGuard 重载
su -c '/system/bin/sh /data/adb/modules/rmg_netguard/scripts/netguard.sh stop'
su -c '/system/bin/sh /data/adb/modules/rmg_netguard/service.sh'
```

---

## 四、卸载

在 KernelSU 管理器 →「模块」点击对应模块「卸载」。两个模块的 `uninstall.sh` 均会先清场并还原所有运行时改动（MemTonic 还原 `cpuctl` / `zram_wbl` / `cnss_diag` / 线程优先级；NetGuard 清理 `iptables`/`ip6tables` 链、`pref 17500/24500` 路由规则与 UID 绕过项）。
