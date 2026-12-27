## RootMyGalaxy `v0.2.37-ksu332 (vc32)` —— 独立进程 24 次重试 + Release 去调试弹窗 + 更新器修复

> 专为三星 Galaxy S23 Ultra（`SM-S9180` / `S9180ZHS8FZG1` 及更早补丁）打造的免熔断临时 Root 激活端，内嵌 **KernelSU v3.3.2（32767 / UAPI v7）**。本次发布重点提升手机端临时 Root 重试可靠性、消除系统调试警告弹窗，并同步加固电脑端恢复脚本。

---

### 一、白话速览：这次改了什么？

- **保留 24 次重试，但不再“一根筋猛撞”**：以前手机端在同一个进程里连续紧循环重试 24 次，前几次没撞上容易把内核状态搞乱甚至触发重启。现在改成 **24 次独立进程 + 每次失败冷却 3 秒 + 每 4 次补做预热**，更接近实测稳定一次成功的电脑端流程。
- **彻底告别「16 KB 对齐 / 可调试应用」弹窗**：之前是调试版（`debug`）构建，所以 Android 16 每次打开都会弹系统兼容性警告。现在正式切换为 **非调试 `release` 包**，体积也从 `65.2 MiB` 瘦身到 **`48.69 MiB`**。
- **不再误报「新版本 2.0.13 可用」**：之前应用内更新器拉取了仓库的 `Latest`（实际是 `MemTonic v2.0.13`）。现在只会识别包含 `rootmygalaxy*.apk` 的正式版本，并且只有版本号真的更大才会提示更新。
- **电脑端一键恢复脚本更好用**：修复 ADB 冷启动误报未连接的 Bug，默认直接对齐 `KernelSU v3.3.2 (32767 / UAPI v7)`。

---

### 二、技术细节 Changelog

1. **Shizuku 路径 24 次独立进程隔离重试（`InstallViewModel.kt`）**
   - `MAX_ATTEMPTS = 24`（完整保留 24 次总重试上限），首次运行前执行 `400 x /system/bin/true` 预热。
   - 外层循环 `1..24`，每次拉起独立子进程执行 `EXPLOIT_ATTEMPTS=1`（精简环境变量对齐 `04-deploy-device.ps1`），失败后 `delay(3.seconds)` 冷却，且 `attempt % 4 == 0` 时补跑 `200 x /system/bin/true` 预热刷新。
   - 子进程退出后同时校验成功标记与 `runHelper("-c", "/system/bin/id")`（`uid=0(root)`）兜底确认。
   - `install()` 入口新增 `NativeProbe.isKernelSuActive()` 早期检测，已激活时直接返回完成状态。
2. **Release 非调试构建与 UI 细节（`app/build.gradle.kts` / `values-pt-rBR/strings.xml`）**
   - 保持 `namespace = "dev.busung.s25uroot"`、`applicationId = "io.github.rootmygalaxy.s23ultra"`，升级 `versionCode = 32`、`versionName = "0.2.37"`（修复右上角换行）。
   - 显式 `isDebuggable = false`、`isMinifyEnabled = false`，移除 `DEBUGGABLE` 标记并通过 `lintVitalRelease`（清理上游未使用字符串 `history_log`）。
3. **更新器修复（`AppUpdater.kt`）**
   - 切换为查询 `/releases?per_page=20`（跳过 `draft`），严格匹配 `rootmygalaxy*.apk` 且 `browser_download_url` 非空的 Release；无匹配时返回 `null`。
   - 版本比较由 `!=` 改为分段数值比较，仅当 `latest > current` 时触发更新提示。
4. **Shizuku 预检与历史记录加固（`ShizukuController.kt` / `InstallHistory.kt` / `values-zh-rCN/strings.xml`）**
   - `pingUntilRunning()` 超时由 `3s` 延长至 `5s`，细化重启后启动 Shizuku 的中文指引。
   - `writeFile()` / `shizukuStage()` 新增 `expectedSize` 字节数精确校验（结合已有 `7f454c46` ELF magic 校验防止管道截断）。
   - `closeInterruptedRuns()` 将残留 `Running` 记录标为 `Failed` 时追加 `[!] 上次运行因设备重启或进程异常中断`。
5. **PC 端 `scripts/04-deploy-device.ps1` 加固**
   - 新增 `-KsuTarget`（默认 `332` / `32767` / `uapi_version: 7`，保留 `330` 兼容）。
   - 在 `get-state` 前主动执行 `adb start-server` 并仅取最后一行输出，消除冷启动误报 `device not connected`。
   - 优化 `-NoApp` / `-SkipPush` 检查逻辑与 `-Verify` 探活（自动回退 `/data/adb/ksud`，校验 `version`、`uapi_version` 与 `su -c id`）。

---

### 三、已验证项与说明

- **构建与签名**：`assembleRelease` + `lintVitalRelease` 通过；沿用既有签名证书（SHA-256 `9A:17:9B:36:8A:CF:01:9E:5C:A0:82:F4:87:BB:EE:0D:81:C3:13:C2:5F:6C:0D:3C:1E:1C:8E:9D:4A:DD:7B:50`），可从 `v0.2.36-ksu332` / `ksu331` / `ksu330` **直接原地覆盖升级**，保留全部运行历史。
- **包内二进制**：`ksud-f731u-kdp`（`ksud 3.3.2`）、`cve-2026-43499-app.so`、`libcve43499root.so`、`libs25u_native.so` 与 `targets-v3.json` 全部 MD5 校验通过，与已验证基线逐字节一致。
- **实机验证**（`SM-S9180 / S9180ZHS8FZG1`）：`adb install -r` 成功、`flags=[ HAS_CODE ALLOW_CLEAR_USER_DATA ]`（无 `DEBUGGABLE`）、冷启动无崩溃、`/data/tombstones/` 无新增；`04-deploy-device.ps1 -Verify` 退出码 `0`（`version: 32767`、`uapi_version: 7`、`uid=0(root)`）。
- **待自然重启复测**：未为验证主动重启设备，新版 App 的重启后实机触发流程将在下次自然重启时复核。
- **2026-12-27 黑屏与失败排查报告**：详见 [`docs/progress/2026-12-27-rmg-v0.2.37-blackscreen-rca-and-hardening.md`](https://github.com/deancyl/s9180-RootMyGalaxy-MemTonic/blob/main/docs/progress/2026-12-27-rmg-v0.2.37-blackscreen-rca-and-hardening.md)。

---

### 四、产物校验和

- **`rootmygalaxy-0.2.37-ksu332.apk`**（推荐，一键临时 Root 激活端，非调试 Release 包）
  ```text
  大小    : 51,055,326 字节 (48.69 MiB)
  MD5    : 9e23063c4e932b7f68b7e34fa46695ba
  SHA256 : 980a0f0b1b50114f08366a1c54b2935aeb914d7e278e2b96ba9d671ed03f8c73
  ```
- **`ksud-dm3q-S9180ZHS8FZG1-332-kdp`**（PC 流水线用定制 `ksud`，内嵌 v3.3.2 `.ko`）
  ```text
  大小    : 5,420,920 字节
  MD5    : 969cfdad61af62004d37477bf891c5f9
  SHA256 : f8d2c09d44cc2a609a04c3885cdbfcae63587f69470077f27cd5550dd42ccb0b
  ```
- **`android13-5.15_kernelsu-dm3q-S9180ZHS8FZG1-332.ko`**（独立内核模块，供审计或 insmod fallback）
  ```text
  大小    : 507,272 字节
  MD5    : 71ba8650ee7aeadfd5ea8913d75f3843
  SHA256 : 6a14abfdec3f3e39bb2a1ac125721afefe5a52997adc47762a09905c2aca0253
  ```

> **提示**：本 Release 附带 `--latest=false`，仓库 `Latest` 标记保持在 `MemTonic v2.0.13`。仅适用于 `S9180ZHS8FZG1` 及更早补丁（2026-07-05 SPL），切勿在 2026-08+ 补丁上尝试。
