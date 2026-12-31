# RMG NetGuard v3.5.0 (vc54)

发布日期：2026-12-31

## 白话速览（你实际会感受到的变化）
- **「一键全栈修复（11 项）」从“给文字建议”升级为“真正帮你自动修好”**：以前点一键修复时，碰到 Clash 没重载、系统 DNS 异常、FCM 断连、近期超时告警，往往只弹出“建议关开 Clash / 建议开关飞行模式”。现在全部改为**后台自动执行可验证的真修复**，并在修复完成后自动复检。
- **Clash 配置过期能无痛自动重载**：不再需要手动去关开一次 Clash，一键修复会通过官方导出入口安全重载（不强杀进程、不抢占前台、`tun0` 秒级恢复）；同时修正了此前“已经重启过 VPN 却仍一直提醒需重载”的误报和漏看 `override.json`、混入 UI 进程的假阴性。
- **真·穿透网络探活，不再被 AGH 12 小时乐观缓存骗过去**：以前只测本地 `5591` 口，断流时 AGH 靠缓存也能“秒回假地址”。现在增加第二阶段真实物理 UDP 53 穿透验证（绕过缓存与 `tun0`），一眼分清“历史超时已恢复”还是“物理链路此刻真断流”。
- **精准轻刷新单一异常链路，替代动不动开关飞行模式**：只刷新出问题的那一条物理链路（Wi-Fi 或蜂窝数据，不影响通话和蓝牙），后台蜂窝异常绝不误刷健康 Wi-Fi；如果只是历史超时残留且当前双阶段探活正常，**不会再无谓重启 AGH，也不会把你的 `1.2s` 极速档永久降级成 `2.0s`**。
- **WebUI 修复结果一目了然**：修复完直接在 11 项体检卡片内展示「`✅ 已自动修复` / `🔎 实测复检` / `⚠️ 仅硬限制人工项`」以及修复前后 `正常 / 提醒 / 异常` 数量变化，并新增带二次确认的「轻刷新活动网络」独立按钮。

## 技术细节与修复清单

### 1. Clash 真·安全重载与 `clash_is_stale()` 精度修复（`scripts/ng_clash.sh`）
- **修正 `clash_is_stale()`**：
  - 基准时间改为 `max(files/service_running.lock mtime, :background 进程真实启动时间)`，**仅查 `pidof "${META_PKG}:background"`**，彻底消除 CMFA 复用 `:background` 进程引起的永久假 stale 以及混入主 UI 进程引起的假阴性漏报；
  - 目标时间改为 `max($CFG mtime, $META_OVERRIDE mtime)`，补齐 `override.json` 变更漏报。
- **新增 `clash_reload_safe()`**：通过官方导出 `ExternalControlActivity`（`--activity-no-animation`，`STOP_CLASH` → 等待 `tun0` 卸载 → `sleep 1` → `START_CLASH` → 等待 `tun0` 恢复 → 补齐路由/`tun+` 豁免并复检 `clash_is_stale()`），全程显式关闭 `9>&-` 且不强杀进程。
- **收口 `sync_all()` 与 `reload_meta()`**：`FLAG_FB` 恢复路径增加 `&& is_profile_patched "$NS5591"` 校验后才删标志；`reload_meta()` 补全 `</dev/null >/dev/null 2>&1 9>&-`。

### 2. 双阶段 DNS 探活、定向轻刷新与 FCM 自愈原语（`scripts/ng_net.sh`）
- **新增 `net_active_transport()`**：去 `\r` 后匹配 `dumpsys connectivity` 的 `Active default network:`，精准识别 `wifi`/`cellular`/`ethernet`（避免 `NOT_VPN` 被 `!~ /VPN/` 误排除）。
- **新增双阶段 `net_live_dns_probe()`**（兼容 BusyBox `nslookup`，无 `-type=A` 参数）：
  - **阶段①**：`busybox timeout 3 busybox nslookup <host> 127.0.0.1:5591`，用 `awk '/^Name:/{f=1} f && /^Address/'` 严格校验有效记录；
  - **阶段②**：`mode=auto` 且探 `5591` 时，使用 `busybox setuidgid 0:3004 busybox timeout 3 busybox nslookup <host> 223.5.5.5`（兜底 `223.6.6.6`），以与 AGH 相同的 `uid=0, gid=3004` 绕过 `ADGUARD_REDIRECT_DNS` 与 `tun0` 直测物理链路 UDP 53；
  - 返回码清晰区分：`0`=双阶段均通、`1`=阶段①本地 AGH 不通、`2`=仅 HTTP 3000 活、`3`=缓存假活（物理 UDP 53 已断流）。
- **新增 `net_bounce_transport()`**：支持 `auto`/`wifi`/`cellular`；`req=auto` 且物理默认网络返回 `none` 时，自动回退检测 `settings get global mobile_data`/`wifi_on` 施救；等待循环（最多 `12s`）严格判断 `[ "$cur" = "$tr" ]` 防止双开时误判恢复；恢复后自动重建路由、劫持与豁免。
- **新增 `fcm_repair_ip6_and_wake()`**：扫描 `ip6tables -t filter -S ADGUARD_BLOCK_DNS`，删除前先计 `before_cnt`，仅 `[ "$before_cnt" -gt 0 ] && [ "$remain" -eq 0 ]` 置 `LAST_FCM_DEL=1`；无活跃 `5228` 连接时严守 `ss -H -K -t -4/-6 -n` 清理半开 socket，向 `com.google.android.gms` 发送 `MCS_HEARTBEAT` 与 `com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW`（均显式 `9>&-`，替换无接收器的 `GTALK_HEARTBEAT`），并每 `0.5s` 轮询复检 `5228`（最多 `3s`）。

### 3. 11 项全栈 `do_repair()` 重构与水位线防竞态（`scripts/ng_agh_diag.sh` / `scripts/netguard.sh`）
- **`netd_audit()` 按异常 `TransportType` 定向处置**：解析 `dumpsys dnsresolver` 中出现 `BROKEN` 或低分（`<70`）的 `NetId` 段并提取 `NETD_BAD_TR`（`wifi`/`cellular`/`vpn`）；`do_repair()` 据此定向刷新异常物理链路或无痛重载 Clash（未知才回退 `auto`）。
- **`agh_log_audit()` 自愈水位线与 `_restore_netguard_rules()`**：
  - 引入 `$RUN/agh_log_repaired_ts` 水位线（仅统计 `max(now-1800, repaired_ts)` 之后的超时）；
  - TUN 倒灌分支与非 TUN 倒灌重启分支每次 `agh_restart_safe` 后立即调用 `_restore_netguard_rules()`（补回 `ensure_agh_direct_route`/`ensure_tun_bypass`/`ensure_agh_attached`），消除 `with_lock` 阻塞 `on_agh.sh` 导致的 `tun+` 豁免丢失竞态；
  - 非 TUN 倒灌历史超时**先跑双阶段探活**：通过则仅清理僵死 socket 并更新水位线（**不重启 AGH，绝不永久降级 `fast 1.2s` 档位**）；失败才依次重启 AGH → 复探 → 轻刷新物理链路 → 再复探 → 仍失败才写入 `manual[]`。
- **`ksu_update` 与 AGH 离线自愈**：孤立 `update` 直接清理；存在 `modules_update/rmg_netguard` 时按标准权限（`webroot` 目录 `0755`、`webroot/*` `0644`、`root:root`、`system_file:s0`）热合并，且**仅用 `kill_verified_ng` 终止旧 `inotifyd`（绝不调 `hotinstall.sh`/`service.sh` 误杀自身）**，交由第 3 项原位拉起新监听；AGH 意外离线（未在 KSU 禁用）时直接自动拉起 `agh_start_safe`；`listeners` 缺订阅目录监听时自动 `refresh_clash_watch`；修复 `observe` 模式下误打假修复日志。
- **结构化输出与新子命令**：`do_repair()` 返回 `{ok,fixed_cnt,need_clash_restart,before,after,fixed[],verified[],manual[]}`（全走 `_json_esc`）；`netguard.sh` 新增 `net_bounce` 子命令（带 `with_lock`）。

### 4. WebUI 与版本同步（`webroot/index.html` / `action.sh` / `customize.sh` / `module.prop`）
- 体检卡片内新增 `#rep_box` 结构化修复结果面板（`✅ 已自动修复` / `🔎 实测复检` / `⚠️ 仅硬限制人工项` + 修复前后 `ok/warn/fail` 对比），`actRepair()` 超时提升至 `75000ms`。
- 新增「轻刷新活动网络」独立按钮（带二次确认，仅刷新单一物理链路约 2~3 秒，不影响通话/蓝牙）。
- 全模块 14 文件统一升至 `v3.5.0 (vc54)`（纯 LF）。

## 实机与离线验证（SM-S9180 / KernelSU v3.3.2）
- **静态与语法门禁**：14/14 文件纯 LF、12/12 `.sh` 通过本地与设备 `/system/bin/sh -n`、无 GNU awk 扩展、无 `grep -P`、无裸 `ss -K`、无 `force-stop`、无 `nslookup -type=`、WebUI 内联 JS 通过 `node --check`（`addEventListener=1`）。
- **零重启热部署与一致性**：14/14 文件本地↔设备 SHA256 100% 一致；权限与 `u:object_r:system_file:s0` 完好；连跑两次 `sync_rules` `events.log` **`delta=0`**；双 `inotifyd` 单实例在线且 **`FD9=CLEAN`**（零锁句柄泄漏）。
- **双网络双阶段探活实测**：
  - Wi-Fi + Clash VPN：`net_active_transport=wifi`，`net_live_dns_probe` **`RC=0`**；
  - 纯蜂窝 + Clash VPN（临时切换后已恢复 Wi-Fi）：`net_active_transport=cellular`，`net_live_dns_probe` **`RC=0`**（`setuidgid 0:3004` 穿透 UDP 53 实证生效），`204` 正常；
  - 恢复 Wi-Fi 后 2s 回到 `wifi`；`agh_profile` 保持 `fast (1.2s)` 未被误降级。
- **故障注入闭环与定向解析**：
  - 模拟 `clash_stale=1`（`touch` 活跃订阅配置）：`repair` 自动触发无痛重载并返回 `before=10/1/0 -> after=11/0/0, need_clash_restart=0`；同次复检发现切网瞬态 FCM 未直连，自动清理半开 `5228` 并发送 `MCS_HEARTBEAT`/`ACTION_HEARTBEAT_NOW`，3s 内恢复 `ESTAB` 直连；
  - 模拟孤立 `update` 锁定 + `ip6tables ADGUARD_BLOCK_DNS` 非 53 越界哑规则：`doctor` 精确报 `fail=2`，`repair` 精确清除两项并回到 `after=11/0/0`；
  - 设备 `bwk awk` 验证 `NETD_BAD_TR`：模拟 `CELLULAR BROKEN + WIFI OK` 输出 `cellular`，模拟 `WIFI|VPN BROKEN` 输出 `vpn`。
- **终态健康与红线**：`status` / `doctor` / `wl_list` 全部通过 `json.loads()`，`doctor` **`ok=11, warn=0, fail=0`**；广告拦截测试域名返回 `0.0.0.0`，自定义内网重写域名正常返回目标地址；代理与直连多路 `generate_204` 均稳定返回 **`204`**（`0.14s~0.17s`）；`/data/adb/modules/` 零 `.bak` 零 `update`；`/data/tombstones/` 保持 **`64`（`delta=0`）**。
