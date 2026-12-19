# 安全边界与工作原理

## 一、核心安全红线（纯内存态 Zero-Knox）

- **绝不修改系统只读分区**：不触碰 `/system`、`/vendor`、`/product`；所有调优仅作用在 `/proc`、`/sys` 运行时参数与 `/data/adb/modules/` 私有目录。
- **绝不解锁 Bootloader**：Knox `0x0` 恒久保持，完整重启后自动恢复原厂纯净状态。
- **防误杀与防冲突**：所有 `kill` 前校验 `/proc/<pid>/cmdline`；通过 `oom_score_adj <= 200` 与 `/proc/<pid>/cpuset`（`/top-app`）豁免前台、音频、蓝牙及通话；内置主流调度/墓碑模块包名白名单。
- **全生命周期零 `drop_caches`（`MemTonic v2.0.1+`）**：彻底废除早期 `v1.13.x` 的盲丢缓存机制，保护应用热缓存，避免冷启动雪崩。
- **不代执行重启**：发现 `dumpsys rollback` 存在 `state: enabling` 时主动提示风险，绝不代用户执行软/硬重启。

---

## 二、RMG MemTonic `v2.0.11` 双核心架构

架构已从早期多子守护精简为两个职责清晰的独立脚本（配合公共库 `mt_lib.sh`）：

1. **`memtonic.sh`（主守护）**：
   - **息屏隐性耗电与“冻结真空”只读哨兵（`v2.0.11`）**：搭车既有息屏 `300s` 节拍（亮屏 0-fork 跳过、0 新增唤醒），监测持续 ≥10 分钟非前台未冻结单核空转（≥15%）与高频 GPS 定位，低频调用 `pm freezer query` 定性三星 + NoActive `sys_exempt` 冻结真空，结果直出 WebUI 状态行与双告警卡；
   - **UFS 闪存护航（`v2.0.9+` / `B1`）**：保留 12GB 纯内存 `zram0`，仅将 RAM Plus 闪存回写配额 `/sys/block/zram0/writeback_limit` 置 `0`（稳态 0-fork 快路径，软重启后 15s 内重锁，`stop`/卸载自动恢复原值）；
   - **后台 CFS 权重收敛（`v2.0.7`）**：绝不触碰三星动态提权的 `top-app`/`foreground-boost`（`20480`），仅温和收敛 `background=256`、`system-background=512`；
   - **高通 `vendor.cnss_diag` 静音（`v2.0.6`）**：默认停用高频调试日志写入（可逆切换）；
   - **只读温控过热护航（`v2.0.8`）**：0-fork 读取电池温度与 `SIOP`，高温/限流期避让压实并采样定位最高 CPU 元凶。
2. **`fluency_shield.sh`（前台防线）**：
   - 识别相机活跃并绑定骁龙 8 Gen 2 大核簇（`CPU 4-7`），屏幕切入息屏即刻收尾释放 `camera_active.flag`；
   - 截屏哨兵纯避让（0-fork 时间戳检测）；
   - 息屏接管三段式 `PerfHAL` Perflock 耗尽重建（冷却 `2h`，非相机/非通话安全执行）。

---

## 三、RMG NetGuard `v3.3.2` 零常驻 Shell 架构

- **事件驱动（0 常驻 Shell 轮询）**：仅靠 `inotifyd` 监听 AGH（`/data/adb/agh` + `/data/adb/agh/bin` + `history.log` + 模块 `disable` 开关）与 Clash（配置目录与 `override.json`）。
- **防倒灌路由锚点**：自建永不被 `netd` 删除的私有内核锚点 `pref 24500: from all nop`（v4/v6），配合常驻 `pref 17500 fwmark 0x0/0x3ffff uidrange 0-0 goto 24500`，彻底根治切纯 5G 后 AGH 上游倒灌 `tun0` 的死循环。
- **4 级 `agh_pid()` 验活与 `fallback` 自愈（`v3.3.2`）**：兼容 AGH `20261218` 缺失 `PID_FILE`/过期 `agh.pid` 场景；自动模式下 AGH 在线即自动清理滞留 `run/fallback` 并补挂 IPv4/IPv6 `OUTPUT` 劫持链；严格隔离 WebUI 人工 `manual_detach`。
- **Clash `sniffer + geosite:cn` 防死锁**：强制 `override-destination: false` 防 HTTP IP 直连被篡改重传；固化 `@@||interface.bilibili.com^` 与 `@@||mtalk.google.com^` 白名单；内建 `ASH_STANDALONE` 三层硬隔离与显式 `/system/bin/ip`。
- **安全清理残留连接**：限定 `ss -H -K -t -4/-6 -n`，规避 Android 16 旧版 `iproute2-ss171113` 裸 `ss -K` 触发 `AF_UNIX` 空指针 SIGSEGV。

---

## 四、KDP 勘误与 `FZG1` / `GZK4` 漏洞状态表

> **重要勘误**：早期交付报告曾误写 `FZG1` 不含 KDP 写保护。直接核查官方 `kernel.config` 与实机 `dmesg` 确认：**`FZG1` 与 `GZK4` 均启用 `CONFIG_UH=y`（530）、`CONFIG_RKP=y`（531）、`CONFIG_KDP=y`（533）、`CONFIG_KDP_CRED=y`（534）、`CONFIG_KDP_NS=y`（535）**。

| CVE | 名称 | `FZG1` (`5.15.189`) | `GZK4` (`5.15.197`) | 关键差异 |
|---|---|---|---|---|
| `CVE-2026-43499` | GhostLock | 未修（本仓主力） | **已修复** | `remove_waiter` `323→327` 指令，`ldr x20, [x23, #0x30]` |
| `CVE-2026-43284` | DirtyFrag | 未修 | **未修复** | `esp_input`/`esp6_input` 无 `SKBFL_SHARED_FRAG` 校验 |
| `CVE-2026-98260` | TimerRoot | 未修 | **未修复** | `begin_new_exec` 清理顺序未改 |
| `CVE-2026-99491` | 1Root/Wacom | 未修 | **未修复** | `wacom_remove_shared_data` 缺 `synchronize_rcu()` |
| `CVE-2026-145930` | Dirty Wrap | **不可用** | **不可用** | 两者均为 `# CONFIG_TLS is not set`（第 1031 行） |

> `GZK4` 相对于 `FZG1` 新增 `CONFIG_SECURITY_DEFEX_LINK_PROTECTION=y`（第 6413 行），实机切换前需重点关注软链接与模块权限行为。
