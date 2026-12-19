# 2026-12-19 开发进度：硬重启卡死排查、Dirty Wrap 审计与 One UI 9.0 (`S9180ZHS8GZK4`) 升级前全量验证

- **日期**：2026-12-19
- **设备**：Samsung Galaxy S23 Ultra（`SM-S9180` / `dm3qzhx` / 港版 `TGY`）
- **当前运行基线**：`S9180ZHS8FZG1`（One UI 8.5 / Android 16，内核 `5.15.189-android13-8-33413713-abS9180ZHS8FZG1`，SPL `2026-07-05`，`KernelSU v3.3.2 / 32767 / UAPI v7`，`Enforcing`）
- **目标对比固件**：`S9180ZHS8GZK4`（One UI 9.0 / Android 17，内核 `5.15.197-android13-8-34343818-abS9180ZHS8GZK4`，SPL `2026-11-05`，Bootloader **Bit 8**，`2026-12-01` 推送）

---

## 一、白话速览（你最关心的 4 个结论）

1. **今天硬重启连卡两次，不是 KernelSU 弄坏的**：核心元凶是三星“通知同步震动”（`sync_vibration_with_notification=1`）遇上 `MediaProvider` 疯狂扫盘加写锁，把系统主线程卡死了；叠加 50℃ 降频、8GB RAM Plus 高换页与未来时间戳文件（`57402/57731` 年），造成解锁后死卡。软重启变卡（`IAudioFlinger::dump` 超时、`camera.provider` 堆栈）在升 `KSU v3.3.2` 之前就存在。
2. **近期爆火的 `Dirty Wrap`（`CVE-2026-145930`）在 S23 Ultra 上完全用不了，且第三方安卓脚本有严重安全隐患**：官方 `FZG1` 与 `GZK4` 内核都**没编译 kTLS（`# CONFIG_TLS is not set`）**，漏洞根本触发不了；同时审计 `HoneyWhiteCloud/DirtyWrap-Android` 发现内含无认证 `127.0.0.1:45678` root 后门 shell 且强制关闭 SELinux，**严禁在主力机运行**。
3. **升级 One UI 9.0（严格锁死 `S9180ZHS8GZK4`，勿升更新补丁）在内核层面保留了临时 Root 路线**：我们从官方 `GZK4` `boot.img` 解出真实内核做反汇编证实——本仓库原版 `GhostLock`（`CVE-2026-43499`）**已被修复**，但 **`DirtyFrag`（`CVE-2026-43284`）、`TimerRoot`（`CVE-2026-98260`）、`1Root`（`CVE-2026-99491`）在 `GZK4` 上均未修复**。
4. **`DirtyFrag v1.19 + diabl0w/KernelSU samsung-v2.2 (Enforcing)` 已通过全部脱离实机的静态/符号/BTF/主机测试，但尚未在本机刷机实测**：升级前仍需留意 `GZK4` 新增 `CONFIG_SECURITY_DEFEX_LINK_PROTECTION=y`、`samsung-v2.2` 无 `v3.3.2` 原生热安装、One UI 9 + `Zygisk Next 1.5.2`/LSPosed `v2.2` 兼容性、`scene_resurgence` 冲突与 `wifi7` 已知问题。

> **重要勘误（历史文档修正）**：早期 `S9180_FZG1_临时Root交付报告.md` 第 14 行曾误写“FZG1 没有 KDP 写保护”。本次直接核查官方 `kernel.config` 与实机 `dmesg`（`Samsung KDP task-scoped credential install`）证实：**`FZG1` 与 `GZK4` 均开启 `CONFIG_UH=y`、`CONFIG_RKP=y`、`CONFIG_KDP=y`、`CONFIG_KDP_CRED=y`、`CONFIG_KDP_NS=y`**。

---

## 二、OTA 禁用状态与固件时间线

- 本机 OTA 核心服务已禁用：`com.wssyncmldm` 与 `com.sec.android.soagent` 均为 `enabled=3 (DISABLED_USER)`（`lastDisabledCaller: shell:2000`），`ota_disable_automatic_update=1`，`badge_for_fota=0`。
- 官方港版 `TGY` 后续固件序列：`FZH3`（`2026-08-05`）→ `FZI1`（`2026-09-05`）→ `GZIF`（One UI 9.0，`2026-10-05`）→ **`S9180ZHS8GZK4`**（One UI 9.0，`2026-11-05`，Bit 8）。

---

## 三、2026-12-19 硬重启卡死与软重启卡顿根因审计

- 临时 Root 复测激活：`run_330_20261219_114435.log` 一次成功，驱动上报 `version: 32767`、`uapi_version: 7`、`flags: 0x5`、`features: 0x7`、`lkm: true`、`late_load: true`、`runtime_mode: late-load`。
- **卡死时间轴（`10:43–10:55`）**：
  - `10:44:41` 因模块待更新标记触发 `ksud SoftReboot`，`10:44:48` `rmg_netguard` 滞留 `run/fallback`（已在今日发布的 **`RMG NetGuard v3.3.2`** 根治）。
  - 随后出现 3 次 `system_server_started`（`10:49:09` / `10:51:51` / `10:54:09`），`SYSTEM_LAST_KMSG_129` 确认 `PonReason.HARD_RESET = 1`，**无 kernel panic / Oops / pstore**。
- **直接阻塞链**：
  - `com.google.android.providers.media.module` 占 92% CPU，`fg` 线程在 `pwrite/fdatasync/walCheckpoint` 持锁 37–38.5s；
  - `system_server` 主线程持 `NotificationManagerService` 锁同步调用 `hasHapticChannels() → MediaExtractor → openTypedAssetFile()`，被 `MediaProvider` 写锁级联阻塞；
  - 放大器：机身 `49.5–50.7°C` 触发降频、8GB RAM Plus 高换页（`9857/12287 MB`、`kswapd0 96.8%`）、`external.db` 全盘扫描（`62,992` 项 / `421.5s`）、`/data/media/0/DCIM/OneDrive/` 下 3 个异常未来时间戳（`57402/57731` 年）文件及 `com.microsoft.appmanager` 主动扫描。
- **发现的 4 项本机潜在问题**：
  1. `rmg_netguard` 滞留 `run/fallback` → **已由 `v3.3.2 (vc47)` 根治**（详见 [rmg-netguard-v3.3.2.md](../releases/rmg-netguard-v3.3.2.md)）；
  2. `netguard.sh` 裸 `ss -K` 引发 `tombstone_16..18` SIGSEGV → **已由 `v3.3.2 (vc47)` 根治**；
  3. `selinux_hide` 虽在 `ksud feature list` 启用，但历史 `dmesg` 记录 `-14`/`-38` 失败（待后续真机专项复查）；
  4. `device_config_sync_disabled=1`（`defaultSysSet="true"`，阻断 `PackageWatchdog` 清理属性，待后续评估解除）。

---

## 四、`CVE-2026-145930`（Dirty Wrap）与 `DirtyWrap-Android` 安全性结论

- 上游信息：2026-12-16 公开，`tls: set the copy cursor before cloning plaintext`，影响 `v4.20–v7.4-rc6`（修复于 `6.1.195/6.6.165/6.12.122/6.18.68/7.3.9`）。
- 本机与 `GZK4` 均**不含 kTLS**：`kernel.config` 第 1031 行明确 `# CONFIG_TLS is not set`，无 `tls.ko`，关键符号（`tls_sw_sendmsg` / `tls_clone_plaintext_msg` / `splice_to_socket` / `tls_init`）缺失 → **完全免疫/不可利用**。
- `awesome-android-root/awesome-android-root` 与 `fynks/awesome-temporary-root` 均未收录 DirtyWrap。
- `HoneyWhiteCloud/DirtyWrap-Android` 源码审计：存在未认证 `127.0.0.1:45678` root shell 后门、强制 SELinux Permissive + `--allow-shell`、缺少 `<6.5` 竞态路径、页缓存回滚不完整与 `0777`/`0666` 宽松权限，且内嵌 `com.sukisu.nova` `ksud` → **判定不可用于 S23 Ultra 且高风险**。

---

## 五、One UI 9.0（`S9180ZHS8GZK4`）三门禁与脱离实机验证

### 1. 官方 `GZK4` 内核二进制指纹与配置差异
- `1_boot.img.lz4` SHA256：`9AD9A5FACD095D4EAE0383872E6FCEC0FD0E0BF697214655EE71097629C6648F`
- `kernel` SHA256：`DE429B4D6F1A26C18AD8F7212CC8201BA862B8B5529705841F189C553AD6A103`
- 相对于 `FZG1` `kernel.config` 仅 4 项功能性变更：
  - 新增 **`CONFIG_SECURITY_DEFEX_LINK_PROTECTION=y`**（需在实机阶段观察软链接与模块操作是否受限）；
  - `CONFIG_SECURITY_SAFESETID` 由 `not set` 变为 `y`；
  - 新增 `# CONFIG_QCOM_LMH is not set`；
  - 移除 `CONFIG_FIVE_CERT_USER="x509_five_user.der"`。

### 2. 五大 CVE 在真实 `GZK4` 内核上的反汇编结论

| CVE | 代号 | `GZK4` 状态 | 关键证据 |
|---|---|---|---|
| `CVE-2026-43499` | GhostLock | **已修复** | `remove_waiter` `323→327` 条指令，改用 `ldr x20, [x23, #0x30]; cbz x20, ...` |
| `CVE-2026-43284` | DirtyFrag | **未修复（可用）** | `udp_sendpage` / `skb_cow_data` / `skb_to_sgvec` / `crypto_aead_decrypt` 等价，`esp_input` / `esp6_input` 无 `SKBFL_SHARED_FRAG` 校验 |
| `CVE-2026-98260` | TimerRoot | **未修复** | `begin_new_exec` 仍在 `unshare_files`/`exec_mmap` 后调用 `posix_cpu_timers_exit`/`exit_itimers` |
| `CVE-2026-99491` | 1Root/Wacom | **未修复** | `wacom_remove_shared_data` 缺少 `synchronize_rcu()`，`wacom_intuos_irq` 等价；注意 `S9110` 与 `S9180` `creds_hash` 偏移差 `-0x40000` |
| `CVE-2026-145930` | Dirty Wrap | **不可用** | `# CONFIG_TLS is not set`（第 1031 行），4 关键符号缺失 |

### 3. `DirtyFrag v1.19 + diabl0w/KernelSU samsung-v2.2` 脱离实机审计
- 审计样本 SHA256：
  - `DirtyFrag-v1.19.apk`：`C764FC7E653B0A3FD770A6F42E6363650B4AA1F5E1F09702F25AB18B087972F4`
  - `diablow_ksu_mgr.apk`：`761DFFAD54AE080A4977971DB7B04E2FC65C2D9B5E2336ACCCA4A85661290A69`
  - 内嵌 `df_v119_515.ko`：`027A2C6E68B8FAE38EE2F6F7ED0CBCCB0838D78187E086E1C62AF0C4E1A0BE79`
- 验证结果：
  - **主机测试**：`df_v119_ko_select.h` GCC 编译运行 **4/4 PASS**（命中 `android13-5.15`）；
  - **符号硬门禁**：`df_v119_515.ko`（`undef=7, missing=0`）、`diablow_515_ksu.ko`（`undef=239, missing=0`）、`rekernel_x-android13-5.15-20260313.ko`（`undef=64, missing=0`）；
  - **模块加载器与 BTF**：`check_modinfo` / `simplify_symbols` / `load_module` 与 `FZG1` 一致，三颗 `.ko` 均为空 `__versions`（仅校验 suffix `' SMP preempt mod_unload modversions aarch64'`）；`cred` / `task_struct` / `selinux_state` / `subprocess_info` / `sk_buff` 等核心结构体偏移与 `FZG1` 一致；
  - **SELinux**：`diabl0w/KernelSU samsung-v2.2` 在 `late-load`（`kernel/core/init.c:179-182`）显式调用 `setenforce(true)` 恢复 `Enforcing`。
- **已知边界与限制**：
  - 本机无 `qemu-system-aarch64` 且标准 QEMU 无法仿真三星私有 EL2 `hypvm.mbn`，因此未做端到端启动仿真；
  - 社区已报告 `SM-S9180 BRI S9180ZHS8GZK4`（同 `OZS` 多地区包）可运行 `ksud samsung-v2.2 (uapi: 5) + Enforcing`，但存在重启失败（`#213`）、偶发掉 `su`/重启（`#221`）、`GZK4` `wifi7` 异常（`#146`）、`scene_resurgence` 冲突（`#288`）、One UI 9 + `Zygisk Next 1.5.2`/LSPosed `v2.2` 的 `android.ext.services` RRO 循环崩溃风险（需 stub APK + `--system-server-max-retry=0`），且 `samsung-v2.2` 缺少 `v3.3.2` 原生热安装（`#3901`）。

---

## 六、本仓库模块现状（截至 2026-12-19）

| 组件 | 最新版本 | 发布状态 | 说明 |
|---|---|---|---|
| **RMG MemTonic** | **`v2.0.11 (vc81)`** | GitHub `Latest`（`2026-12-17`） | 息屏隐性耗电与“冻结真空”只读观测哨兵，双核心零 `drop_caches` |
| **RMG NetGuard** | **`v3.3.2 (vc47)`** | `--latest=false`（`2026-12-19`） | 自动脱离滞留 `fallback` + 兼容 AGH `20261218` + 修复 `ss -K` SIGSEGV |
| **RootMyGalaxy APK** | **`v0.2.36-ksu332`** | 已发布（`2026-12-12`） | 内嵌 `KernelSU v3.3.2 (32767 / UAPI v7)`（仅限 `FZG1` 及更早补丁） |
