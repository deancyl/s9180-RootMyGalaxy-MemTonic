# RMG NetGuard v3.3.2 (vc47)

发布日期：2026-12-19

## 白话速览（你实际会感受到的变化）
- **软重启/升级 AGH 后不再“广告过滤失效卡死”**：以前手机软重启或 AdGuardHome 升级到 `20261218` 后，NetGuard 读到过期 PID 文件会误以为 AGH 离线，一直停在“绕过 AGH（fallback）”状态并把劫持规则摘掉；现在只要 AGH 实际在运行，模块会自动识别它、自动补挂 IPv4/IPv6 DNS 过滤并把 Clash 切回 AGH，全程无需手动处理。
- **消除系统后台 `ss` 工具隐性崩溃**：以前在切网清理 AGH 残留连接时，会触发三星 Android 16 内置 `ss` 命令的空指针缺陷，在 `/data/tombstones/` 里留下崩溃记录；现在限定只扫描 TCP/IP 连接，清连接照常生效且 0 崩溃。

## 技术细节与修复清单

### 1. 根治软重启与 AGH `20261218` 下永久滞留 `fallback` 旁路态及 `OUTPUT` 重定向未生效
- **4 级 `agh_pid()` 验活回退**：依次校验 `/data/adb/agh/agh.pid` → `/data/adb/agh/bin/agh.pid` → `pidof AdGuardHome` → `/proc/[0-9]*` 扫描（验证 `comm == AdGuardHome` 且非 `Z` 态），彻底消除因 AGH `20261218` 保留旧 `settings.conf` 缺失 `PID_FILE`、残留过期 `agh.pid` 导致的误判离线与反手摘除 `OUTPUT` 劫持链问题。
- **v4/v6 自动恢复挂载与人工摘除隔离**：新增 `ensure_agh_attached()` 与 `run/manual_detach` 标记，自动模式下 AGH 恢复在线自动补挂 IPv4 `OUTPUT -> ADGUARD_REDIRECT_DNS` 与 IPv6 `OUTPUT -> ADGUARD_BLOCK_DNS` 并自动脱离 `run/fallback` 恢复 Clash `127.0.0.1:5591`；同时严格尊重 WebUI 人工「手动摘除劫持」。
- **全面兼容 AGH `20261218` (`tool.sh`) 与 `aghctl` 双架构**：`ensure_listeners()` 与 `on_agh.sh` 扩展监听 `/data/adb/modules/AdGuardHome:nd`（`disable`）与防抖 `history.log`，实现无 `agh.pid` 场景下的秒级自动启停联动；`agh_restart_safe()` 按 AGH `service.sh` 精准调用 `tool.sh stop` / `start`（移除无效 `tool.sh restart`）。
- **`service.sh` 与体检增强**：启动/软重启自动清理 `manual_detach` 并将一次性异步同步窗口扩展至 `+2s / +10s / +20s`；`doctor` / `repair` 同步校验 IPv6 挂载与滞留 `fallback` 状态。

### 2. 修复 `netguard.sh` 中 `ss -K` 触发 `/system/bin/ss` 空指针 SIGSEGV 崩溃
- Android 16 内置 `iproute2-ss171113` 在未显式指定 `-t` 时执行 `ss -K` 会遍历 AF_UNIX 套接字并触发空指针解引用（`SEGV_MAPERR`，`tombstone_16..18`）。
- `flush_stale_agh_tun_sockets()` 改为显式执行 `ss -H -K -t -4/-6 -n src "$lip" sport = ":$lport"`，彻底避开 AF_UNIX 遍历，同时兼容 `[::ffff:172.19.*]` 映射地址并仅统计实际销毁的套接字。

## 实机验证记录（Samsung Galaxy S23 Ultra / SM-S9180 / Android 16 / KernelSU 3.3.2）
- KernelSU v3.3.2 原生热安装（`no reboot required`）后零人工干预自动脱离滞留 `fallback`（即使过期 `agh.pid=6534` 仍在磁盘），自动挂载 v4/v6 劫持链并恢复 Clash `127.0.0.1:5591`，`doctor` **10/10 全部正常**；
- 人工 `detach` + `sync_rules` 保持摘除（`manual_flag=1`），`attach` 恢复 v4/v6 挂载（`manual_flag=0`）；
- AGH `20261218` 实机 `tool.sh stop` → `tool.sh start` 全自动触发 `on_agh.sh` 完成 `fallback=1 (223.5.5.5)` → `fallback=0 (127.0.0.1:5591)` 闭环，二次 `repair` 严格幂等（`fixed_cnt: 0`）；
- 实机回环 `ESTAB` TCP 套接字执行 `ss -H -K -t -4 -n`：`rc=0`、连接立即销毁、`/data/tombstones/` 数量 `64 -> 64`（0 新增崩溃）。
