# RMG NetGuard v3.5.1 (vc55)

发布日期：2026-12-31

## 白话速览（你实际会感受到的变化）
- **AGH 上游升级为跨厂商双主并行，避免单家限速拖慢整机解析**：此前双主上游（`223.5.5.5` + `223.6.6.6`）同属单一厂商，亮屏并发 burst 时可能触发瞬时限速导致双主同时超时、被迫等待 `1.2s` 才回退备用 DNS。现调整为**阿里 `223.5.5.5` + 腾讯 `119.29.29.29` 跨厂商双主并行**，备用 `223.6.6.6`，单厂商瞬时抖动可零等待无感扛过。
- **双栈 Wi-Fi 切网后 FCM 滞留蜂窝，现可精准检出并安全迁回 Wi-Fi**：在 IPv6 先于 IPv4 DHCP 就绪的双栈 Wi-Fi 切网场景中，GMS 可能短暂撞上 `ERR_UNKNOWN_HOST` 并将推送通道滞留在蜂窝网络（无谓消耗蜂窝基带电量）。现在第 10 项体检会自动识别此状态，点「一键全栈修复」时会**先用 `wlan0` 物理出口预检 `mtalk.google.com:5228` 可达性**，确认通畅后才清理旧蜂窝连接并安全迁回 Wi-Fi；若身处受限公共 Wi-Fi，则**自动保留现有蜂窝推送不断联**。

## 技术细节与修复清单

### 1. 跨厂商纯 UDP 异构双主与物理直测加固（`scripts/ng_net.sh` / `scripts/ng_agh_diag.sh`）
- **`agh_yaml_audit_upstream()`**：在 `upstream_dns` 遍历中新增厂商分类统计（阿里系 / 腾讯 DNSPod 系 / 其他）；当主上游同属单一厂商时精准报 `warn`（提示易并发限速齐超时），全部合规时报告 `跨厂商纯UDP并行`。
- **`agh_yaml_repair()`**：两处默认/原位生成逻辑统一写入 `upstream_dns: [223.5.5.5, 119.29.29.29]`、`fallback_dns: [223.6.6.6]`（保留 `upstream_mode: parallel`、`upstream_timeout: 1.2s` / `2.0s` 档位联动）。
- **`net_live_dns_probe()`**：阶段②真实物理 UDP 53 穿透探测顺序由阿里双 IP 改为 `223.5.5.5 -> 119.29.29.29 -> 223.6.6.6`，防止单厂商瞬时限速引发误判断网。
- **修复顺序加固**：将 `_restore_netguard_rules()` 定义上提至 `do_repair()` 顶部，并在第 4/5 项 `agh_restart_safe` 成功后立即调用，确保 AGH 重启后第一时间补回 `17500->24500` 防倒灌路由与 `tun+`/NetCheck 豁免。

### 2. FCM 滞留蜂窝精准检测与带预检安全迁回 Wi-Fi（`scripts/ng_net.sh` / `scripts/ng_agh_diag.sh`）
- **新增 `fcm_is_stuck_on_cell()`**：仅在 `net_active_transport() == wifi` 时解析 `dumpsys activity service com.google.android.gms/.gcm.GcmService`，当同时满足 `Is client connected: true`、`Preferred: ... WiFi(...)` 且 `In-use by client: ... Cell(...)` 时判定滞留蜂窝（蜂窝环境下零额外解析开销）。
- **新增 `fcm_wifi_5228_reachable()`**：通过 `busybox nslookup` 解析 `mtalk.google.com`（严格过滤 IPv4 / 合法 IPv6 token，排除 `Address 1:` 中的序号 `1:` 误匹配），并借常驻 `17500->24500` 路由以 `busybox setuidgid 0:3004 busybox nc -z -w 3` 直接验证 `wlan0` 物理出口对 TCP `5228` 的连通性（不受 `tun0` 干扰）。
- **升级 `fcm_repair_ip6_and_wake()`**：
  - 按实机验证的 Android 16 `iproute2-ss171113` 语法，IPv6 过滤统一采用带方括号 **`src "[<v6>]" sport = ":<port>"`**（消除不带方括号报 `Cannot parse dst/src address` 的问题）；
  - 检测到滞留蜂窝时先执行 `fcm_wifi_5228_reachable()`：不通则置 `LAST_FCM_SKIP_UNREACH=1` 并**保留现有蜂窝推送不断连**；
  - 确认可达后，比对 `wlan0` 本地 IP 集合，仅对非 `wlan0` 的蜂窝 `5228|5229|5230` 套接字执行 `ss -H -K -t -4/-6 -n`，随后发送 `MCS_HEARTBEAT` + `ACTION_HEARTBEAT_NOW`（显式关闭 `9>&-`），最多轮询 `15s`（覆盖 `PT12S` Wi-Fi backoff）直至迁回 Wi-Fi。
- **`fcm_audit()` 与 `do_repair()` 第 10 项**：接入滞留蜂窝 `warn` 告警及 `LAST_FCM_MIGRATED` / `LAST_FCM_SKIP_UNREACH` / `LAST_FCM_WOKE` 细粒度结果反馈。

### 3. 版本同步
- 全模块 14 个文件统一升至 `v3.5.1 (versionCode=55)`（纯 LF）。

## 实机与离线验证（SM-S9180 / KernelSU v3.3.2）
- **静态与部署一致性**：全部 `.sh` 与 `module.prop` 纯 LF、`webroot/index.html` 内联 JS 通过 `node --check`、设备上全部 `.sh` 通过 `/system/bin/sh -n`、14/14 文件 SHA256 完全一致。
- **修复前精准检出**：热部署后首轮 `doctor` 精准报 `9 ok / 2 warn / 0 fail`（检出 `agh_upstream` 单厂商告警与 `fcm_health` 滞留蜂窝告警）。
- **安全闸门实证**：首轮调试中因预检返回非零，模块按设计保留现有蜂窝连接未误断；修正 IPv6 token 过滤后，`repair` 耗时 `14.87s` 完成迁移（`before: 10/1/0 -> after: 11/0/0`），`GcmService` `In-use by client` 切换为 `WiFi(1)`，最终仅保留 1 条 `wlan0` 上的 `5228` 长连接。
- **AGH 与回归基线**：`AdGuardHome.yaml` 已生效 `[223.5.5.5, 119.29.29.29]` + fallback `[223.6.6.6]`（`parallel`, `1.2s`），重启后 `bin.log` 0 条上游超时；`doctor` **`11 ok / 0 warn / 0 fail`**；双阶段 DNS 探活 `RC=0`、广告拦截生效、直连与代理 `generate_204` 均正常；`sync_rules` 幂等 `delta=0`、双 `inotifyd` `FD9=CLEAN`、`/data/tombstones/` `delta=0`、`/data/adb/modules/` 零 `.bak` / 零 `update` 残留。
