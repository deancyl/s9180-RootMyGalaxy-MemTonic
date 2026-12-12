## RootMyGalaxy 0.2.36-ksu332 —— 内嵌 KernelSU v3.3.2（32767 / UAPI v7）增强变体（最新推荐）

基于已实测的 0.2.36 基线，**仅将内嵌 `ksud` 替换为 KernelSU v3.3.2（32767 / UAPI v7）**，exploit 链路（payload / helper / dex）与原版逐字节一致。

### ✨ 版本对比
| | v0.2.36-fzg1 | v0.2.36-ksu330 | v0.2.36-ksu331 | **本版本（ksu332）** |
|---|---|---|---|---|
| 内嵌 KernelSU | v3.2.5（32525） | v3.3.0（32601） | v3.3.1（32680） | **v3.3.2（32767 / UAPI v7）** ✅ 最新 |
| exploit 链路 | 相同（逐字节一致） | 相同 | 相同 | 相同 |
| 配套 Manager | v3.2.5 | v3.3.0 | v3.3.1 | **v3.3.2（32767）** |

### 🚀 v3.3.2 核心收益（面向临时 Root / late-load）
- **原生模块热安装（`#3901`）**：KernelSU 正式合入热安装支持，配合 `hotinstall.sh` 减少越狱模式刷模块的手动干预。
- **`late-load` 稳定性强化（`#4032` / `#4048`）**：`late-load` 期间切至 `init` mount namespace，且内核端禁用 `ksud execve` hook。
- **Manager & SELinux 改进（`#3732` / `#4057` / `#4030`）**：WebUI 新增 `File` 接口、修复进程被杀后模块列表不重载、通过 `kallsyms` 解析未导出 SELinux 符号。

### ✅ 真机实测与符号审计（2026-12-12）
- **机型与固件**：Galaxy S23 Ultra `SM-S9180`，固件 `S9180ZHS8FZG1`（One UI 8.5 / Android 16，内核 `5.15.189-android13-8-33413713-abS9180ZHS8FZG1`，SPL `2026-07-05`）。
- **本地 `vmlinux.elf` 符号硬门禁审计**：`249` 个未定义符号中 **`missing from target symbol table: 0`**，`target CRC mismatches: 0`，`vermagic` 精确匹配，`__versions` 为 `0 entries`（manual-relocation 格式）。
- **实机验证**：
  - `late-load` 成功加载 `kernelsu`（`version: 32767`，`uapi_version: 7`，`runtime_mode: late-load`）；
  - 驱动 / `/data/adb/ksud`（`ksud 3.3.2 (uapi: 7)`，`u:object_r:ksu_file:s0`）/ Manager（`v3.3.2 / 32767`）三端版本严格对齐；
  - 全部 8 个在役模块（含 `rmg_memtonic v2.0.10`、`rmg_netguard v3.2.2`、`AdGuardHome`、`Zygisk Next`、`LSPosed`、`ReKernel-X`）均 `enabled=true, update=false` 正常运行，`dumpsys rollback` 无异常。
- **源码与构建流水线公开**：`patch/KernelSU-v3.3.2-samsung-kdp-rkp-defex.patch` + GitHub Actions（run `48984616211`）。

### 🧾 产物校验和
- **`rootmygalaxy-0.2.36-ksu332.apk`**（一键临时 Root 激活端，同签名可直接覆盖 `ksu330` / `ksu331`）
  ```text
  MD5    : 5d1b6c704de9e87cec68a5ba3e790665
  SHA256 : d8db856b178537c8763435cb1661f290b150da0dc0d0bc228240fedf16c8da4b
  大小    : 68,342,066 字节
  ```
- **`ksud-dm3q-S9180ZHS8FZG1-332-kdp`**（PC 流水线用定制 `ksud`，内嵌 v3.3.2 `.ko`）
  ```text
  MD5    : 969cfdad61af62004d37477bf891c5f9
  大小    : 5,420,920 字节
  ```
- **`android13-5.15_kernelsu-dm3q-S9180ZHS8FZG1-332.ko`**（独立内核模块，供审计或 insmod fallback）
  ```text
  MD5    : 71ba8650ee7aeadfd5ea8913d75f3843
  大小    : 507,272 字节
  ```

### 📲 使用提示
- 与 `ksu330` / `ksu331` 变体同签名，**可直接覆盖安装**；从官方原版切换需先卸载。
- 配套使用官方 [KernelSU Manager v3.3.2 (32767)](https://github.com/tiann/KernelSU/releases/tag/v3.3.2)（官方同签名，可直接覆盖安装）。
- 内存态临时 Root，**不刷写任何分区、不解锁 Bootloader、不触发 Knox 熔断（0x0）**，重启即恢复原厂纯净状态。
