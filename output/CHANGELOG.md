# RMG NetGuard 版本变更日志

---

## RMG NetGuard v3.5.1 (vc55) — AGH 跨厂商异构双主并行与 FCM 滞留蜂窝安全迁回 Wi-Fi（2026-12-31）

### 白话速览（你实际会感受到的变化）
- **AGH 上游升级为跨厂商双主并行**：`upstream_dns` 改为阿里 `223.5.5.5` + 腾讯 `119.29.29.29`（备用 `223.6.6.6`），规避单厂商并发限速/抖动导致双主同时超时需等待 `1.2s` 回退的问题。
- **FCM 滞留蜂窝精准检出与安全迁回 Wi-Fi**：第 10 项体检现可识别“默认网络为 Wi-Fi 但 GMS 推送仍停在蜂窝 `Cell(0)`”的状态；一键修复先经 `wlan0` 物理出口预检 `mtalk.google.com:5228` 可达性，确认通畅再安全迁回 Wi-Fi，受限 Wi-Fi 下自动保留蜂窝推送不断联。

### 技术细节与修复清单
- `ng_net.sh`：`net_live_dns_probe()` 阶段②物理直测改为 `223.5.5.5 -> 119.29.29.29 -> 223.6.6.6`；新增 `fcm_is_stuck_on_cell()` 与 `fcm_wifi_5228_reachable()`（严格过滤 IPv4/IPv6 token 排除 `Address 1:` 序号，`setuidgid 0:3004 busybox nc -z -w 3` 直测 `5228`）；升级 `fcm_repair_ip6_and_wake()`（IPv6 `src "[<v6>]" sport = ":<port>"` 精确语法、仅清理非 `wlan0` 蜂窝套接字、`MCS_HEARTBEAT` + `ACTION_HEARTBEAT_NOW` + `15s` 轮询）。
- `ng_agh_diag.sh`：`agh_yaml_audit_upstream()` 检测主上游是否跨厂商；`agh_yaml_repair()` 统一写入 `[223.5.5.5, 119.29.29.29]` + fallback `[223.6.6.6]`；`_restore_netguard_rules()` 上提至 `do_repair()` 顶部确保 AGH 重启后立即补回路由与豁免；`fcm_audit()` 与第 10 项补齐滞留蜂窝告警及迁移/保留明细反馈。
- 全模块 14 文件统一升至 `v3.5.1 (vc55)`（纯 LF）。
- **实机验证（SM-S9180 / KernelSU v3.3.2）**：14/14 SHA256 一致、`sh -n` 与 `node --check` 全过；修复前精准检出 `9 ok / 2 warn / 0 fail`，一键修复后 `11 ok / 0 warn / 0 fail`；`GcmService` `In-use` 迁回 `WiFi(1)`；重启后 `bin.log` 0 条上游超时；`sync_rules` 幂等 `delta=0`、`FD9=CLEAN`、`tombstones delta=0`、双路径 `204` 正常。

---

## RMG NetGuard v3.5.0 (vc54) — 11 项全栈升级为「真·一键自动修复」、双阶段 UDP 53 探活与定向轻刷新（2026-12-31）

### 白话速览（你实际会感受到的变化）
- **「一键全栈修复（11 项）」真正能自动修好问题**：告别以前碰到 Clash 没重载、系统 DNS 异常、FCM 断连、超时告警时只弹文字建议；现在自动执行无痛重载、定向轻刷新、越界规则清理、安全唤醒与自动拉起，并自动复检。
- **Clash 配置过期无痛自动重载**：通过官方 `ExternalControlActivity` 安全重载（不强杀、不抢前台），同时修复复用 `:background` 导致的假误报和混入 UI 进程/`override.json` 导致的漏报。
- **真·穿透网络探活**：新增第二阶段真实物理 UDP 53 探测，彻底告别被 AGH 12 小时乐观缓存骗过去的“假正常”。
- **精准轻刷新单一异常链路替代飞行模式**：只刷出问题的单一物理链路（Wi-Fi 或蜂窝数据，不动通话/蓝牙），不会误刷健康链路；历史超时且双阶段探活正常时不重启 AGH，也不把 `1.2s` 极速档永久降级为 `2.0s`。
- **WebUI 直显修复明细**：体检卡内直接渲染 `✅ 已自动修复 / 🔎 实测复检 / ⚠️ 仅硬限制人工项` 与修复前后对比，新增「轻刷新活动网络」独立按钮。

### 技术细节与修复清单
- `ng_clash.sh`：`clash_is_stale()` 改用 `max(service_running.lock, :background starttime)`（仅查 `pidof "${META_PKG}:background"`）对比 `max($CFG, $META_OVERRIDE)`；新增 `clash_reload_safe()`（`STOP_CLASH`/`START_CLASH` + `9>&-`）；`FLAG_FB` 恢复补校验 `is_profile_patched "$NS5591"`；`reload_meta()` 补 `9>&-`。
- `ng_net.sh`：新增 `net_active_transport()`、双阶段 `net_live_dns_probe()`（`busybox setuidgid 0:3004` 直测 `223.5.5.5`/`223.6.6.6` 绕过缓存与 `tun0`，返回 `0/1/2/3`）、`net_bounce_transport()`（`none` 回退 `mobile_data`/`wifi_on` 与严格 `[ "$cur" = "$tr" ]` 等待）及 `fcm_repair_ip6_and_wake()`（`before_cnt > 0 && remain == 0`、`MCS_HEARTBEAT` + `ACTION_HEARTBEAT_NOW` `-p com.google.android.gms` `9>&-` + 3s 轮询）。
- `ng_agh_diag.sh` / `netguard.sh`：`netd_audit()` 解析 `NETD_BAD_TR` 并按异常链路定向修复；`agh_log_audit()` 引入 `agh_log_repaired_ts` 水位线；第 11 项重启 AGH 后调用 `_restore_netguard_rules()` 消除 `tun+` 豁免竞态，历史超时双阶段探活通过时仅清水位线（不重启、不永久降级 `fast`）；`ksu_update` 热合并补 `webroot/*` `0644` 且仅 `kill_verified_ng` 停旧监听；AGH 意外离线自动拉起；新增 `net_bounce` 子命令与结构化修复 JSON。
- `webroot/index.html` / 入口脚本：新增 `#rep_box` 修复明细面板（`actRepair` 超时 `75000ms`）与「轻刷新活动网络」按钮；全模块 14 文件统一升至 `v3.5.0 (vc54)`（纯 LF）。
- **实机验证（SM-S9180 / KernelSU v3.3.2）**：12/12 `.sh` 设备 `sh -n` 全过；14/14 文件 SHA256 一致；Wi-Fi 与纯蜂窝下双阶段探活均 `RC=0`；故障注入闭环（`clash_stale` 无痛重载 + FCM 广播唤醒直连、孤立 `update` + `ip6tables` 非 53 规则清理）全部恢复 `after=11/0/0`；`FD9=CLEAN`、`tombstones=64`（`delta=0`），多路 `generate_204` 均稳定返回 `204`。

---

## RMG NetGuard v3.4.5 (vc53) — 升级 `nameserver-policy` 三层防误伤收口（`rule-set`/`geosite` 兜底未来新公共 DNS）（2026-12-25）

### 白话速览（你实际会感受到的变化）
- **堵上“未来冒出新公共 DNS 绕过 AGH”的盲区**：在 `v3.4.4` 保护机场私有 DNS 的基础上，凡是 `rule-set:` / `geosite:` 这类通用大规则集，**无论订阅未来配置的是哪家新公共 DoH/DoT，一律强制收口回 AGH**（`rcode://` 拦截规则保持不动）。
- **机场私有 DNS 依然绝对安全**：代理节点域名继续动态提取并豁免；非规则集具体域名上的私有 DoH（`<account-id>.alidns.com`）与私有端口 DNS（`<ip>:8053`）照旧原样保留，在线/离线兜底都不误伤。

### 技术细节与修复清单
- `scripts/ng_clash.sh`（`patch_clash()` 与 `is_profile_patched()`）：对称新增 `is_ruleset_or_geosite_key(k)`，将 `should_rewrite_nsp(k, v)` 升级为三层判定：`rcode://` 保留 → `rule-set:`/`geosite:` 键无视上游一律收口至 `$ns` → 命中 `proxies:`/`proxy-providers:` 代理节点域名豁免 → 其余具体域名键仅收口已知国内外公共/被墙 DNS 精确集合。
- 全模块 11 处版本声明与 `module.prop` 同步升至 `v3.4.5 (vc53)`（纯 LF）。
- **实机验证（SM-S9180 / KernelSU v3.3.2）**：12/12 `.sh` 通过设备 `sh -n`；双真实订阅 + 合成未来未知公共 DNS（块式/多行/流式）三组矩阵在线/离线/幂等全过；零重启热部署 14/14 SHA256 一致、`sync_rules` 二跑 `events delta=0`、`tombstones=64`（`delta=0`），`127.0.0.1:7890` 与 `tun0` 双路均返回 **`HTTP/1.1 204 No Content`**。

---

## RMG NetGuard v3.4.4 (vc52) — 修复 `nameserver-policy` 误伤机场私有 DNS 导致代理 502（2026-12-25）

### 白话速览（你实际会感受到的变化）
- **修复部分机场订阅切完/重载后“国内能开、外网 502 断连”的问题**：部分机场的节点域名在公网 DNS（如 `223.5.5.5`）返回 `NXDOMAIN`，必须走订阅自带的专属私有 DoH（`<account-id>.alidns.com`）或非标准端口私有 UDP DNS（`<ip>:8053`）。`v3.4.3` 一刀切收口会误覆盖这两类私有 DNS 导致节点解析失败；`v3.4.4` 现已精准保护代理节点域名与机场私有 DNS，同时依然把公共/被墙 DNS 严防死守收口回 AGH。
- **离线熔断与在线恢复同样零误伤**：AGH 停止切到 `223.5.5.5` 兜底时，代理节点专用私有 DNS 仍原样保留，恢复 AGH 后幂等同步不反复误改。

### 技术细节与修复清单
- `scripts/ng_clash.sh` 新增 `clash_proxy_domains()`：仅扫描 `proxies:`（严格边界匹配 `(^|[[:space:],{])server:[[:space:]]*`，避开 `servername:`）与 `proxy-providers:` `url:` 提取代理节点主机名与根域（跳过纯 IP）。
- 在 `patch_clash()` 与 `is_profile_patched()` 的流式 `{...}`、块级单行/内联列表及多行 `- val` 3 种路径中统一接入 `extract_dns_host()`、`is_proxy_host_key()`、`is_public_or_walled_dns()` 与 `should_rewrite_nsp(k, v)`（兼容 `bwk awk 20240728`，无 `{m,n}` 量词）：仅对 `system`/`dhcp://`/`127.0.0.1:5591`/目标 `$ns` 及已知国内外公共与被墙 DNS 精确集合收口，`rcode://`、代理节点域与机场私有 DNS 原样保留。
- 全模块 11 处版本声明与 `module.prop` 同步升至 `v3.4.4 (vc52)`，保持纯 LF。
- **实机验证（SM-S9180 / KernelSU v3.3.2）**：12/12 `.sh` 通过设备 `sh -n`；双真实订阅样本矩阵（私有 DoH/私有 UDP DNS 与 `rule-set:cn` 公共 DoH）在线/离线回退与二次幂等（`PATCH_CHANGED=0`）全过；零重启热部署 14/14 SHA256 一致、`tombstones=64`（`delta=0`），`127.0.0.1:7890` 与 `tun0` 双路均恢复 **`HTTP/1.1 204 No Content`**。

---

## RMG NetGuard v3.4.3 (vc51) — 堵住 Clash `nameserver-policy` 绕过、阿里双主零超时、30m 体检去噪与并发/启动全栈加固（2026-12-25）

### 白话速览（你实际会感受到的变化）
- **彻底堵住 Clash 订阅绕过 AdGuardHome 的后门**：此前部分订阅把 `cn`/`apple-cn`/`microsoft@cn`/`steam@cn` 等国内域名直接指给 `doh.pub`/`dns.alidns.com`/裸 IP，导致 `afp.alicdn.com` 等广告穿透返回真实 IP；现全量收口回 AGH 裁决（保留 `rcode://success` 与 `proxy-server-nameserver` 防死锁）。
- **联通 5G 下告别超时刷屏**：实测 `1.12.12.12:53` 在联通 5G 持续丢包超时，`119.29.29.29:53` 偶发 TCP 超时；默认极速纯 UDP 改为阿里双主 **`223.5.5.5` + `223.6.6.6`** + 备 `119.29.29.29`，连续解析零错误零超时。
- **体检不再被数小时前的漫游旧账挂黄牌**：`agh_log_health` 引入 30 分钟时间窗，区分 TUN 倒灌 / 持续多分钟超时 / 瞬时尖峰 / 历史过期。
- **不再漏报“Clash 未重载新补丁”**：修复 `clash_is_stale` 误用 `/proc/$pid` mtime 的老 bug，精准计算进程真实启动时间。
- **底层全栈加固**：修复 AGH `history.log` 吞事件、离线切订阅滞留死 `5591`、无 `flock` 击穿锁、开机脚本同步阻塞/1.5s 强杀写盘、内联 `user_rules` 破坏 YAML、WebUI 重复绑定与转义缺失及 `fcm_audit` 误查本地列。

### 技术细节与修复清单
- `ng_clash.sh` / `on_clash.sh`：`nameserver-policy`（块式+流式）非 `rcode://` 上游全量改写为 `$ns` 并同键去重；`clash_is_stale()` 改用 `btime + starttime/100`；`is_profile_patched()` 分段精确校验且离线 `override.json` 拒含 `$NS5591`；`sync_all()` 补齐离线熔断漂移分支且 `observe` 只读；`.patch_ts` 带 UUID 抑制不吞 `service.xml` 切换。
- `ng_agh_diag.sh` / `webroot/index.html`：纯 UDP 默认改 `223.5.5.5`+`223.6.6.6`（备 `119.29.29.29`）、`fastest_timeout` 联动（`fast=1s`/`relaxed=1.5s`）；修复 `dns_ind` 污染并展开内联 `user_rules` 去空项；`agh_log_audit()` 30m 纯 awk 时间窗；`do_wl_list()` `match()` 精确切片；`fcm_audit()` 改为 `ss -H -n -t -p` 匹配对端 `$5`；`do_integ_off()` 全量还原备份；`do_repair()` 补齐离线熔断漂移；全 JSON 走 `_json_esc()`；WebUI 改 `data-domain` + 单一事件委托与 `&#39;` 转义。
- `ng_core.sh` / `ng_net.sh` / `netguard.sh` / `on_agh.sh` / `service.sh` / 入口脚本：新增 `_json_esc()`（兼容 `bwk awk` 反斜杠转义）与 `cmdline_has()`（`tr '\0' '\n'`）；`with_lock()` 修复无 `flock` 回退击穿并扩至 `>=20s`；`mode_auto`/`mode_obs` 纳入锁；`on_agh.sh` 改尾缘 token 防抖并尊重 `enable_iptables=false`；`service.sh` 全量 `nohup` 异步解耦且移除 1.5s `SIGKILL`；`MODDIR` 规范化、清理非 `tun+` `extra_if` 规则。
- **实机验证（`R5CW21C5WHB`）**：14/14 SHA256 一致、零重启热部署、移除 AGH 重复 `AWAvenue` (`id: 1732747955`)；阿里双主连测 7 域名 `bin.log` `27->27` 零超时；`doctor`: `10 ok / 1 warn / 0 fail`（唯一 `warn` 为真实 `clash_reload`）；`afp.alicdn.com` 双端 `0.0.0.0`，9/9 广告全拦，`fcm_health=ok`（IPv6 `5228`），`tombstones=64`（`delta=0`）。

---

## RMG NetGuard v3.4.2 (vc50) — 修复 Clash `fake-ip` 穿透 AGH 广告拦截与 AGH 重写域名架空（2026-12-24）

### 白话速览（你实际会感受到的变化）
- **开着 Clash 时，Chrome 和各类网站里的广告终于能正常被 AGH 拦住了**：修复了 `appinn` 等站挂载的 Google AdSense / DoubleClick 及 `tanx.com` / `mmstat.com` / `outbrain.com` / `criteo.com` 等广告绕过 AGH 被 Clash `fake-ip` 代理拉回的问题；广告秒返 `0.0.0.0`，正常外网仍保持 `fake-ip` 秒连无污染。
- **AGH 自定义内网/认证重写域名不再被 Clash 架空**：动态提取 `AdGuardHome.yaml` 的 `rewrites`（如 `cmb-oa.wifi.com -> 2.2.2.1`），加入 `fake-ip-filter` 并在 `rules:` 顶部直连 `DIRECT`。
- **尊重 AGH 白名单**：保留 AGH 自带及用户手动加白域名（含本次为「招呼」排查加白的 `log.cmbchina.com`），不硬编码 `REJECT` 误伤。

### 技术细节与修复清单
- `ng_clash.sh` 新增 `clash_has_geosite_ads()` 与 `agh_rewrite_domains()`：向 `fake-ip-filter` 动态注入 `geosite:category-ads-all`、18 个高频漏网纯广告/追踪联盟根域及 AGH `filtering.rewrites` 已启用域名；`rules:` 顶部前置 `# rmg_netguard_blk_start`/`end` 块注入 `IP-CIDR,0.0.0.0/32,REJECT,no-resolve`、`IP-CIDR6,::/128,REJECT,no-resolve` 与 `DOMAIN,<rw>,DIRECT`；`is_profile_patched()` 同步校验。
- `ng_agh_diag.sh` 同步更新 `clash_patch` 体检说明；全模块统一升至 `v3.4.2 (vc50)`（9 个文件无漂移）。
- **实机验证**：零重启热部署（`doctor`: `10 ok / 1 warn / 0 fail`，`agh_log_health=ok`、`fcm_health=ok`、`tombstones=64` 无新增），`172.19.0.2:53` 25/25 域名断言全过（17 广告域名全 `0.0.0.0`、`cmb-oa.wifi.com` 为 `2.2.2.1`、`log.cmbchina.com` 为 `210.22.252.53`、`google.com`/`youtube.com` 保持 `198.18.x.x`）。

---

## RMG NetGuard v3.4.1 (vc49) — 模块化拆分 + `ps+tr` 精确防误杀 + `pid:starttime` 校验（2026-12-24）

### 白话速览（你实际会感受到的变化）
- **功能、按钮和网络规则零变化，但底层更干净、更稳、更不容易误伤**：将近 1,900 行单文件拆成 1 个轻量入口 + 4 个分工清晰的模块，后续排障和迭代更稳。
- **彻底告别宽泛 `pkill -f` 误杀**：先做一次进程快照粗筛，再逐参数核对真实 `inotifyd` / `sh` 启动路径，实测哑进程 `100%` 存活且刷新监听器只需 **`0.39 秒`**。
- **补齐 PID 启动时间防复用校验**：`inotify.pid` / `clash_inotify.pid` 现均写入 `pid:starttime`，杜绝重启后 PID 复用误判或误杀。
- **对齐 3 处遗留旧版本号兜底文案**：修正 `ng_agh_diag.sh`、`action.sh`、`webroot/index.html` 中仍残余的 `v3.4.0` 兜底/初始显示字符串。

### 技术细节与修复清单
- **无损模块化拆分**：`scripts/netguard.sh`（1,888→87 行）+ `ng_core.sh` / `ng_net.sh` / `ng_clash.sh`（`patch_clash()` 幂等回归 `c1=1 ip1=0 c2=0`）/ `ng_agh_diag.sh`（4 个子库均保留 `(return 0 2>/dev/null)` 保护）。
- **防误杀与 Android 16 Toybox 兼容性根治**：`ng_core.sh` / `service.sh` / `uninstall.sh` / `action.sh` 全面弃用裸 `pkill -f` / `pgrep -f`，统一改用 `ps -A -o PID,ARGS` 单次粗筛 + `tr '\0' '\n'` 精确校验 `argv[0]/argv[1]`（规避 Toybox `awk 'BEGIN{RS="\0"}'` 截断），跳过 `$$`/`$PPID`。
- **兜底版本号对齐与安全边界复核**：修正 `scripts/ng_agh_diag.sh:856` `do_status()`、`action.sh:20` `_VER`、`webroot/index.html:51` `#ui_ver` 为 `v3.4.1`；核实 `ss -H -K -t -4/-6 -n` 与锁句柄 `9>&-`（实机 `inotifyd` `6869`/`8163` 仅持有 fd `0..3`）无回退；确认 `agh_log_health` 的 `959 次 UDP 超时` 源自 `/data/adb/agh/bin.log`（12/22 `147`、12/23 `442`、12/24 `370`）真实蜂窝超时而非解析 bug。
- **实机验证**：零重启热部署（`update=absent`），原位覆写保留 `0755`/`0644` 与 `system_file:s0`，`refresh_clash_watch` `390 ms` 且假进程存活，`doctor` `10 ok / 1 warn / 0 fail`（`1810 ms`），`tombstones` 维持 `64`（0 新增），三端 SHA256 一致。

---

## RMG NetGuard v3.4.0 (vc48) — WebUI 全能运维升级（AGH 直控 / 1.2s·2.0s 档位 / 快捷白名单 / 日志遥测）与离线熔断误报修复（2026-12-21）

### 白话速览（你实际会感受到的变化）
- **在 NetGuard WebUI 里就能直接开关/重启 AdGuardHome**：以前临时关掉 AGH 排障后，想重新打开还得切去 AGH 模块或敲命令；现在 NetGuard 面板直接提供「启动/重启 AGH」和「停止 AGH」按钮，启动后会自动把广告过滤和 Clash 串联全部接回来，关掉时也会自动切到 `223.5.5.5` 防断网。
- **遇到误拦域名（公司 Wi-Fi / 小程序等）不用再一刀切关掉整个 AGH**：WebUI 新增「AGH 域名快捷白名单」卡片，输入域名点一下「放行」就能直接加入白名单并自动生效（B 站和 Google FCM 推送的关键白名单受内置保护防误删）。
- **弱 Wi-Fi 下可一键切到「2.0s 弱网宽容」纯 UDP 档位**：日常保持默认的 `1.2s` 极速纯 UDP；如果遇到波动较大的公共/公司 Wi-Fi，点一下即可切到 `2.0s` 宽容档（依然低于系统超时红线、坚决不用易卡死的 DoH），减少无谓超时。
- **排障不再盲盒，也消除了假红牌**：WebUI 新增第 11 项体检（自动统计近期超时和 TUN 倒灌）以及折叠式「事件与异常日志」面板，并配了「刷新连接 (清僵死)」按钮；同时修复了此前关掉 AGH 时体检会误报 Clash 补丁“漂移异常”的假警报。

### 技术细节与修复清单
- **修复 AGH 离线合法熔断态（`fallback=1`）下的体检与状态误报**：
  - `is_profile_patched [expected_ns]` 支持按期望 DNS（在线 `127.0.0.1:5591` / 离线熔断 `223.5.5.5`）校验；`do_doctor()` 第 6 项在 `port_ok=0 && -f "$FLAG_FB"` 且配置合规指向 `223.5.5.5` 时准确降级为 `warn`（“AGH 离线，已自动熔断回退 223.5.5.5 防断网”），`do_status()` 同步返回 `patched="yes"` 消除 WebUI 误显 `待注入`。
- **多 VPN TUN 倒灌防御与僵死连接清理（`flush_conn`）**：
  - 针对实机日志中切换 FlClash 等客户端时出现的 `198.18.0.1` 源 IP 超时，扩展 `flush_stale_agh_tun_sockets()` 覆盖 `172.19.x` 与 `198.18.x`（含 IPv4-mapped IPv6），严格保持 `ss -H -K -t -4/-6 -n` 防止 Android 16 `ss` 空指针 SIGSEGV；新增 `flush_conn` 指令并在 WebUI 提供「刷新连接 (清僵死)」按钮。
- **AGH 生命周期直控与零锁泄漏（`agh_start` / `agh_stop` / `agh_restart`）**：
  - 抽象 `_agh_ctl_cmd` 统一兼容 `AGH 20261218`（`tool.sh`）与 `aghctl` 双架构，全链路强制附加 `</dev/null >/dev/null 2>&1 9>&-` 杜绝 `flock` fd 9 继承死锁；启动前校验 `/data/adb/modules/AdGuardHome/disable`，启停后在同锁内同步执行 `sync_all` 保障自动脱离 `fallback` 与 v4/v6 劫持立即一致。
- **纯 UDP 两档上游策略联动（`set_upstream fast|relaxed`）**：
  - 持久化 `$RUN/agh_profile`（`fast=1.2s` / `relaxed=2.0s`，纳入 `customize.sh` 升级迁移），与 `agh_yaml_audit_upstream()` 和 `agh_yaml_repair()` 100% 联动一致；重启 AGH 后同步执行 `sync_all`，消除 WebUI 紧接体检时的 `tun+` 瞬态闪烁。
- **AGH 域名快捷白名单（`wl_list` / `wl_add` / `wl_del`）与双重安全防御**：
  - 前后端双重正则/字符集校验（仅 `[A-Za-z0-9._-]`），阻断命令注入与非法 YAML；内置保护 `interface.bilibili.com` 与 `mtalk.google.com` 不可删除；写入前备份至 `/data/local/tmp/AdGuardHome.yaml.netguard.bak` 并采用 `cat "$tmp" > "$AGH_YAML"` 原地覆写，严格保留 `root:net_raw 0600` 属主与权限。
- **新增第 11 项体检 `agh_log_audit()` 与折叠日志面板 `log_panel`**：
  - 仅扫描 `/data/adb/agh/bin.log` 尾 1000 行（毫秒级只读），实时感知 UDP 超时爆发与 `172.19.x` / `198.18.x` TUN 倒灌；WebUI 使用原生 `<details>` 按需拉取最近 20 条 `events.log` 与 10 条 AGH 错误摘要，纯 ES5 语法并全按钮纳入 `setB()` 互斥锁。

---

## RMG NetGuard v3.3.2 (vc47) — 修复软重启/AGH `20261218` 滞留 `fallback` 与 `ss -K` 空指针 SIGSEGV 崩溃（2026-12-19）

### 白话速览（你实际会感受到的变化）
- **软重启/升级 AGH 后不再“广告过滤失效卡死”**：以前手机软重启或 AdGuardHome 升级到 `20261218` 后，NetGuard 会误以为 AGH 没启动，一直停在“绕过 AGH（fallback）”状态，导致广告过滤完全失效、必须手动折腾；现在只要 AGH 在跑，模块会自动发现它、自动重新接管 IPv4/IPv6 DNS 过滤，并把 Clash 切回 AGH，全程零干预。
- **不再在后台悄悄把系统 `ss` 进程搞崩溃**：以前切网清理 AGH 残留连接时，会触发三星 Android 16 自带 `ss` 工具的一个空指针 bug，在系统里留下崩溃转储文件（`tombstone`）；现在加上精准参数避开该 bug，清连接照常生效且 0 崩溃。

### 技术细节与修复清单
- **根治 AGH `20261218` 无 `PID_FILE` / 过期 `agh.pid` 导致的永久滞留 `fallback` 与主动摘除劫持链**：
  - `agh_pid()` 升级为 4 级验活回退（`agh.pid` → `bin/agh.pid` → `pidof AdGuardHome` → `/proc/[0-9]*` 扫描），通过 `_is_valid_agh_pid()` 校验 `comm == AdGuardHome` 且非僵尸态，彻底免疫软重启或 AGH 升级留下的过期 PID 文件。
  - 新增 `ensure_agh_attached()` 与 `manual_detach` 人工摘除隔离：`sync_all()` 在自动模式且 AGH 恢复在线时自动补挂 IPv4 `OUTPUT -> ADGUARD_REDIRECT_DNS` 与 IPv6 `OUTPUT -> ADGUARD_BLOCK_DNS`（及 `ADGUARD_REDIRECT_DNS6`），自动清除滞留 `run/fallback` 并恢复 Clash `127.0.0.1:5591`；同时严格尊重 WebUI 人工点击「手动摘除劫持」。
  - `on_agh.sh` 与 `ensure_listeners()` 移除对 `agh.pid` 的单点依赖，新增对 `/data/adb/modules/AdGuardHome:nd`（`disable` 开关）与 `/data/adb/agh/history.log`（2s 防抖）的联动监听，全面兼容 `tool.sh`（AGH `20261218`）与 `aghctl` 双架构；同步修复 `agh_restart_safe()` 按 AGH `service.sh` 准确选择 `tool.sh stop/start`（移除无效 `tool.sh restart`）。
  - `service.sh` 启动/软重启时清除 `manual_detach`，并将一次性异步补齐窗口扩展至 `+2s / +10s / +20s`（结束后仍 0 常驻 Shell）；`do_doctor()` 与 `do_repair()` 同步纳入 v6 挂载与滞留 `fallback` 检测。
- **修复 Android 16 `/system/bin/ss -K` 空指针 SIGSEGV 崩溃（`tombstone_16..18`）**：
  - `flush_stale_agh_tun_sockets()` 将裸 `ss -K src ...` 修正为显式限定 TCP 与地址族的 `ss -H -K -t -4/-6 -n src "$lip" sport = ":$lport"`，彻底避免旧版 `iproute2-ss171113` 遍历 AF_UNIX 套接字时触发空指针解引用崩溃，并兼容 `[::ffff:172.19.*]` 双栈映射地址与精确计数。

---

## RMG NetGuard v3.3.1 (vc46) — 固化 Google FCM `mtalk.google.com` 白名单与第 10 项只读 FCM/IPv6 边界体检（2026-12-17）

### 新增与加固
- **AGH 关键白名单护栏升级（`agh_whitelist`）**：将 `AdGuardHome.yaml` 的 `user_rules` 审计与一键修复从单一 B 站接口（`@@||interface.bilibili.com^`）扩展为同时覆盖 Google FCM 推送域名 **`@@||mtalk.google.com^`**，防止第三方广告过滤列表误杀导致无代理 FCM 断连；修复时完整保留用户原有全部自定义规则，且二次运行严格幂等。
- **新增第 10 项只读体检探针（`fcm_health`：FCM 5228 直连与 IPv6 边界）**：零后台常驻开销，仅在打开 WebUI 或执行 `doctor` 时按需执行：
  1. 审计 `ip6tables -t filter -S ADGUARD_BLOCK_DNS`，确认所有 `REJECT`/`DROP` 规则严格限定在 `--dport 53` 边界内，绝不误伤 GMS 或 TCP `5228:5230` 出站；
  2. 探测 GMS 实时 `5228`/`5229`/`5230` 长连接状态（自动识别 IPv6 直连 / IPv4 连接）；
  3. 检查三星 `GmsAlarmManager` 的 `isGmsNetWorkLimt` 状态，异常时在 WebUI 给出明确提醒。
- **WebUI 升级至 10 项全栈体检面板**：同步版本号 `v3.3.1` 与 10 项体检展示。

---

## RMG NetGuard v3.3.0 (vc45) — WebUI 全栈坑点体检（`doctor`）与一键修复（`repair`）（2026-12-16）

### 新增：将历次全部真实踩坑点固化进 WebUI「9 项全栈体检 + 一键全栈修复」
- **9 项全栈体检（`netguard.sh doctor`）与 WebUI 可视化面板**：
  1. **AGH 防倒灌路由**：校验 IPv4/IPv6 `pref 24500 nop` 与 `pref 17500 fwmark 0x0/0x3ffff uidrange 0-0 goto 24500` 无 `unresolved` 及 `iproute2` 可用性；
  2. **53 端口劫持与豁免**：校验 `ADGUARD_REDIRECT_DNS` 顶部 `-o tun+ -j RETURN` 与 `CaptivePortal`/`NetworkStack` 豁免，并拦截“AGH 离线但劫持链残留”断网隐患；
  3. **双 `inotifyd` 自动联动**：检查 AGH（兼容新版 `aghctl` 双路径 `/data/adb/agh` + `/data/adb/agh/bin`）与 Clash 监听器存活；
  4. **AGH 上游防僵死（3s 红线）**：审计 `AdGuardHome.yaml` 是否存在易半开僵死的 DoH/DoT 上游、非 `parallel` 模式或超长超时（`> 1.5s` 触碰 Android 16 `netd` 3s 红线）；
  5. **B 站业务接口白名单**：检测 `user_rules` 是否放行 `@@||interface.bilibili.com^`（防止 HaGeZi 等过滤列表误拦）；
  6. **Clash 串联与防死锁补丁**：校验 `sniffer`（`override-destination: false`）、`geosite:cn`/`geosite:private`、`override.json` 与 `nameserver-policy` 无被墙 DoH；
  7. **Clash 内存配置同步告警（`clash_stale`）**：比对磁盘 `config.yaml` mtime 与运行中 Clash 进程启动时间，彻底杜绝“磁盘已修好、运行中 Clash 内存未重载旧配置”的盲区，WebUI 顶部醒目横幅提示手动关开一次 Clash 生效；
  8. **Android `netd` DNS 评分健康度**：实时读取 `dumpsys dnsresolver` 检查是否存在 `BROKEN` DNS；
  9. **KernelSU 模块状态**：检测残留 `update` 锁定标记（防锁死管理器开关与隐藏 WebUI/Action 按钮）。
- **一键全栈修复（`netguard.sh repair`）**：在 `with_lock` 下按安全顺序幂等修复上述全部异常项；修正 `AdGuardHome.yaml` 前自动备份至 `/data/local/tmp/AdGuardHome.yaml.netguard.bak` 并保留原有全部自定义规则；重启 AGH 时显式附加 `9>&-` 关闭 `flock` fd，杜绝守护进程继承锁导致的二次调用死锁；二次运行零改动幂等。

---

## RMG NetGuard v3.2.6 (vc44) — Safe `sniffer` (`override-destination: false`) & Pure-UDP `1.2s` AGH Alignment（2026-12-15）

### 修复：消除 `sniffer` 改写 HTTP 直连 IP 引发的 B 站重传，并配合 AGH 对齐 Android 16 `netd` 3 秒超时红线
- **禁止 `sniffer` 篡改直连目标地址**：`patch_clash()` 在合成与清洗已有 `sniffer:` 段时，统一将 `override-destination: true` 修正为 `override-destination: false`（`is_profile_patched()` 同步校验），避免 B 站等国内 App 对 80 端口做 IP 直连（如 `117.185.18.212:80`）时被强行改写回 `httpdns.bilivideo.com` 后遭 AGH 拦截触发 `dial tcp 0.0.0.0:80: connection refused` 重传风暴。
- **配套 AGH 上游加固（实机验证）**：Android 16 `netd` 在 5G 下 `base_timeout=3000ms`，实机 `AdGuardHome.yaml` 移除高频半开超时的 DoH、改为纯无状态并行 UDP（`223.5.5.5`、`119.29.29.29`、`223.6.6.6`，备 `1.12.12.12`）并将 `upstream_timeout` 压紧至 `1.2s`（最坏 `2.4s < netd 3.0s`），彻底杜绝 `netd` 标 `BROKEN` 引发的京东等绕过列表 App 间歇性联网失败。

---

## RMG NetGuard v3.2.5 (vc43) — `sniffer + geosite:cn` Systemic Anti-Deadlock, AGH `aghctl` Dual-Path/Atomic-Rename Linkage & Clean Offline Fallback（2026-12-14）

### 修复 1：体系化根治国内 App/金融终端/推送 SDK 的 `fake-ip` 死锁与 `0.0.0.0` 重传
- **升级为 `sniffer + geosite:cn / geosite:private` 规则化架构**：在 Clash `config.yaml` 中自动补建标准 Mihomo `sniffer:`（HTTP/TLS/QUIC 域名嗅探），并将 `fake-ip-filter` 升级为 `geosite:private`、`geosite:cn` + `+.samsungconnectivity.com`、`*.mcdn.bilivideo.cn`、`*.mcdn.bilivideo.com`、`*.szbdyd.com`、`+.wind.com.cn`、`+.windin.com`。
- 彻底消除万德投顾终端、雷鸟 AR、同花顺、阿里云推送等国内长连接 App 的过期假 IP 死锁与广告直连 `0.0.0.0` 重传风暴，同时依托 SNI 嗅探完整保留 11 组代理子域（如 `services.googleapis.cn`、`*.apple.com`）与海外 `fake-ip` 代理链路。

### 修复 2：完整适配新版 AdGuardHome (`20261212` / `aghctl`) 双 PID 路径与原子重命名事件
- 新版 AGH 模块将 PID 文件由 `/data/adb/agh/bin/agh.pid` 迁移至 `/data/adb/agh/agh.pid`，且采用原子重命名写盘（触发 Toybox `inotifyd` 的 `y` / `IN_MOVED_TO` 事件）。
- `agh_pid()` 与 `on_agh.sh` 同步兼容新旧双路径并将启动等待上限由 8s 提升至 20s；`ensure_listeners()` 将 AGH 监听扩展为 `/data/adb/agh:ndwy` + `/data/adb/agh/bin:ndwy`（Clash 监听同步补齐 `y` 事件），实测 `aghctl stop <-> start` 1 秒内双向自动联动。

### 修复 3：清除 AGH 离线回退态中被墙的海外 DoH `fallback`
- 修复此前 AGH 离线时 `override.json` 与 `config.yaml` 写入被墙的 `https://1.1.1.1/dns-query` / `https://dns.google/dns-query` 与 `fallback-filter` 冲突导致全机非 CN 解析超时的问题，离线态统一使用干净的国内直连 `["223.5.5.5","119.29.29.29"]` + `fallback: []`。

---

## RMG NetGuard v3.2.4 (vc42) — Bilibili MCDN/Domestic Direct-Block Zero-Stall, `ASH_STANDALONE` Hard Isolation & `mksh`-Safe `flock`（2026-12-13）

### 修复 1：根治“开 Clash 加载 B 站视频 5 秒黑屏”及同类国内 `fake-ip → DIRECT → 0.0.0.0` 重传风暴
- **根因定位**：AGH 广告规则拦截 `mcdn.bilivideo.cn`、`mcdn.bilivideo.com`、`szbdyd.com`、`tmead.y.qq.com`、`data.bilibili.com`、`applog-perf.uc.cn` 等域名返回 `0.0.0.0`；在 Clash `fake-ip` 模式下，App 先拿到 `198.18.x.x` 假 IP，随后命中排在 `IP-CIDR,0.0.0.0/32,REJECT` 之前的国内 `DIRECT` 规则，Clash 尝试直连 `0.0.0.0` 遭拒且 TUN 不回 RST，导致客户端 TCP SYN 反复重传 3~5 秒直至超时才切官源。
- **彻底修复**：将 `patch_clash()` 的 `fake-ip-filter` 重构为单点数组驱动，幂等注入 20 条经验证无代理子域冲突的条目（连通性探活 + `*.mcdn.bilivideo.cn` / `*.mcdn.bilivideo.com` / `*.szbdyd.com` / `*.uc.cn` / `*.qq.com.cn` + `+.qq.com` / `+.tencent.com` / `+.bilibili.com` / `+.bilivideo.com` / `+.taobao.com` / `+.alicdn.com` / `+.alipay.com` / `+.baidu.com` / `+.163.com` / `+.amap.com` / `+.meituan.com` / `+.meituan.net` / `+.dianping.com` / `+.ele.me`），严格规避 `+.cn` / `+.apple.com` / `+.icloud-content.com` / `+.itunes.apple.com` 等 11 组存在代理子域冲突的父域；实现 0ms 直拒并立即切换官方 CDN。
- **多订阅兼容补齐**：兼容无 `dns:` 段订阅（自动合成标准 `dns:` 块）、接管 `direct-nameserver:` 字段、补齐 `is_profile_patched()` 全项校验；6 份真机订阅三轮往返干跑 + `PyYAML` 校验 6/6 全通过。

### 修复 2：根治 KernelSU `ASH_STANDALONE=1` 劫持导致 `pref 17500` 凭空消失与冷开机建规则失败
- **根因定位**：`ksud` 在 `ASH_STANDALONE=1`（BusyBox `ash` 独立模式）下执行模块入口脚本时，裸调 `sh` 与 `ip` 会被 BusyBox applet 劫持；BusyBox `ip` 无法识别 `goto 24500` / `nop` / `uidrange`，导致 `ensure_agh_direct_route()` 误判 `17500` 异常并将其删除、随后重建静默失败（冷开机则 `24500` 与 `17500` 双双建失败）。
- **三层硬隔离**：
  1. `service.sh`（含第 56 行冷开机分支）、`action.sh`、`uninstall.sh`、`netguard.sh` 顶部增加 `unset ASH_STANDALONE` + `exec /system/bin/sh` 自举切壳；`hotinstall.sh`、`on_agh.sh`、`on_clash.sh`、`webroot/index.html` 全部改为显式 `/system/bin/sh`。
  2. `netguard.sh` 与 `uninstall.sh` 显式绑定 `IP_BIN="/system/bin/ip"`，删除 `17500` 前先校验 `ip_is_iproute2`，重建失败时捕获 stderr 写入 `[ERR]` 日志。

### 修复 3：`mksh` 安全 `flock` 并发锁与全量临时文件 PID 隔离
- 针对 Android `mksh` 特性（`exec 9>` 触发 `FD_CLOEXEC`、Toybox `flock` 无 `-w`、后台进程继承 fd 导致死锁），改用 `( flock -xn 9 ... ) 9>"$RUN/.lock.fd"` 有界轮询，并在 `ensure_listeners()` 两处 `nohup inotifyd ... &` 显式追加 `9>&-` 关闭锁 fd。
- 将 `integ_on` / `integ_off` 封装为 `do_integ_on` / `do_integ_off` 纳入互斥锁保护；`.cfg.tmp`、`.ov.tmp`、`$LOG_FILE.tmp` 全部追加 `.$$` 隔离；`service.sh` 停旧时等待旧进程退出再启动新实例；`on_clash.sh` 改用 `.patch_ts` 时间戳防递归回调。

---

## RMG NetGuard v3.2.3 (vc41) — Post-Audit Hardening & Read-Only Status Hygiene（2026-12-12）

### 修复：完整闭环 `/ponytail-audit` 全部 8 项审查发现
- **纯只读 `status` 与禁用态硬尊重（Fix #1）**：`do_status()` 移除隐式 `sync_all` 写副作用，`sync_all()` 开头检查 `disable`/`remove` 立即退出，彻底杜绝禁用模块或 `netguard.sh stop` 后点【执行】/刷新 WebUI 悄悄复活服务与规则的问题。
- **保护机场国内 DoH/DoT URL 与补全外网 DoT 漂移检测（Fix #2）**：`sanitize_doh()` 恢复 AGH 时不再无边界替换 `223.5.5.5`（保护 `https://223.5.5.5/dns-query` 与 `tls://223.5.5.5` 不被破坏为非法 URL）；`is_profile_patched()` 补全 `https://8.8.4.4/dns-query` 与 `tls://...` 检测。
- **`override.json` 实时监听与防漏修（Fix #3）**：监听列表新增 `files/clash:wm` 捕获 Clash 覆写配置变更，`on_clash.sh` 不再因旧注释标记盲目跳过，统一交由 `is_profile_patched()` 判定真实一致性。
- **IPv4/IPv6 双栈状态校验与完整卸载清场（Fix #4）**：`do_status()` 同时校验 IPv4 与 IPv6 的 `24500 nop` + `17500 goto 24500`（均无 `unresolved`）；`do_stop()` 与 `uninstall.sh` 同步清理注入的 NetCheck UID（`10173`/`1073`）绕过规则。
- **并发冷启动 `tun0` 错绑连接精准感知/清理（Fix #5）**：`ensure_agh_direct_route()` 新增 `flush_stale_agh_tun_sockets()`，仅针对 `AdGuardHome` 自身源 IP 为 `172.19.` 的 TCP 套接字尝试 `ss -K` 精准释放（内核不支持时静默降级为 `[WARN]` 日志，绝不误伤其他进程）。
- **代码精简去重与持久回归测试（Fix #6/#7/#8）**：消除 `service.sh`、`action.sh`、`hotinstall.sh` 与 `netguard.sh` 中 4 份重复的 `inotifyd` 拉起与清场代码（修复 `action.sh` 漏 `nohup`），新增 `scripts/test_netguard_patch.py` 持久回归测试套件。

---

## RMG NetGuard v3.2.2 (vc40) — Private `pref 24500 nop` Anchor & Cold-Start Zero-Race（2026-12-12）

### 修复：彻底根治“离开 Wi-Fi 切纯 5G 后 AGH 流量倒灌 `tun0` 死循环断网”
- **自建永不被 `netd` 删除的内核私有锚点 `pref 24500 nop`（v4/v6）**：
  - 根因复盘：此前 `pref 17500` 跳转目标为 `goto 25000`，而 Android `netd` 的 `25000`（`lookup wlan0_local`）仅在 Wi-Fi 下存在；切到纯 5G 后 `netd` 删除 `25000`，Linux 内核将 `17500` 标为 `[unresolved]` 并视作空操作，导致 AGH 的 UDP/DoH 上游全量跌回 `24000 (tun0)` 形成死循环（实证触发肯德基微信/支付宝小程序 `res.kfc.com.cn`、`bs2.yumchina.com`、`mobilegw.alipay.com` 批量超时）。
  - 彻底修复：自建 `pref 24500: from all nop`（v4/v6）作为私有跳转靶标，将 `pref 17500` 改为 `goto 24500`，并自动清理旧版 `goto 25000` 或 `[unresolved]` 规则；无论 Wi-Fi、纯 5G 还是切网，始终跳过 `tun0` 落入当前活跃物理网卡。
- **消除临时 Root 冷启动建链竞态**：`service.sh` 零延迟第一时间先下发 `24500 nop` + `17500 goto 24500`（抢在 AGH 启动联网之前），并在 `+2s` / `+10s` 异步补齐 `-o tun+` 规则，覆盖 AGH 7 秒冷启动建链窗口。
- **双 `inotifyd` `nohup` 托管与自愈**：`service.sh`、`refresh_clash_watch` 与 `sync_all` 统一采用 `nohup ... </dev/null >/dev/null 2>&1 &` 托管，新增 `ensure_listeners()` 自动拉起异常退出的 `on_agh.sh` / `on_clash.sh` 监听器。
- **WebUI 与状态校验增强**：`do_status()` 校验 `24500 nop` + `17500 goto 24500` 且无 `unresolved` 才判定 `uid0_route=1`。

---

## RMG NetGuard v3.2.1 (vc39) — Zero-Race Persistent `pref 17500` & Clash Profile Sanitizer（2026-12-08）

### 修复：彻底根治“AGH + Clash + NetGuard 同时开启时切网/开关 Clash 断网”问题
- **收紧 `ip rule pref 17500` 掩码防黑洞**：将 `pref 17500`（IPv4/IPv6）由宽掩码 `fwmark 0x0/0x30000` 收紧为精确无标掩码 `fwmark 0x0/0x3ffff`，并自动清理历史 `15900` 或宽掩码残留规则。彻底解决携带 `netId` mark 的 `uid=0` 探测包（如 `112.65.184.255`、`210.22.84.3`、`2408:8888:0:8888::8`）在 5G/Wi-Fi 下被误命中 `local_network` 导致 `Network is unreachable` 的问题。
- **`mode=auto` 下 `pref 17500` 常驻零竞态**：只要处于 `auto` 模式，无论 Clash 或 AGH 是否重启，`pref 17500` 均保持常驻（仅在 `mode_obs`、`netguard.sh stop` 或卸载时摘除），彻底消除 AGH 重启瞬间套接字绑定到 `172.19.0.1` (`tun0`) 引发 `Send-Q` 阻塞与 `Client.Timeout` 的竞态窗口。
- **强化 `patch_clash()` 兼容性与去漂移**：
  - 支持单/双引号规则（如 `'GEOIP,CN,DIRECT'`、`'MATCH,...'`），并在顶层键切换时重置 `in_rules`/`in_dns` 状态（修复 `rules:` 之后的 `rule-providers:` 误判）；
  - 动态捕获 `fake-ip-filter` 多行缩进并兼容单行内联 `fake-ip-filter: [...]`；
  - 自动清洗 `nameserver-policy` 中被墙直连的海外 DoH/DoT（如 `dns.cloudflare.com`）为 `127.0.0.1:5591`（回退态 `223.5.5.5`）并支持无损还原，同时保留机场自有国内 DoH（如 `*.bestvmr.com`）；
  - 对齐 `is_profile_patched()` 与 `PATCH_CHANGED` 标记（`rmg_netguard_v321`），彻底消除 `events.log` 每秒连刷 `drift detected -> re-patched` 的循环。
- **新增 `refresh_clash_watch`**：`on_clash.sh` 检测到 `files/imported/` 新增订阅目录时异步触发监听刷新。
- **配套 AGH 加固（真机实测）**：`AdGuardHome.yaml` 调整为 `upstream_mode: parallel`、`upstream_timeout: 3s`（低于 Android `netd` 5s 超时），主上游 `223.5.5.5` DoH + `1.12.12.12` DoH + `223.6.6.6` UDP，`fallback_dns` 与 `bootstrap_dns` 改为无状态纯 UDP IP，根治 HTTP/2 长连接半开僵死。

---

## RMG NetGuard v3.2.0 — Zero-Shell Kernel DNS Guard（2026-12-06）
- 重构为 0 常驻 Shell 进程架构：通过 Linux 内核 `-o tun+` 双轨分流、`ip rule pref 17500` 防 AGH 倒灌与双 `inotifyd` 事件驱动联动 AGH 与 Clash 订阅覆写。

---

## [v1.9.1] - 2026-10-01
### Added
- 网络假死底层救援：注入激进的 TCP Keepalive (120s) 与 FIN 快速回收参数，缓解代理软件僵尸连接。
- MTU 分片自愈：开启内核 TCP MTU 探测 (\	cp_mtu_probing=1\)，适配 VPN 巨型帧。
- 进程防护：将 FlClash/Clash Meta 加入豁免白名单，杜绝其被降权。

# RMG MemTonic 版本变更日志

---

## v1.9.0 — Reclaim Liberator, Dual-PID Fix & Suggestion Mutex（2026-10-01）

### 废除：彻底废除 Kswapd 物理隔离（解放大核，终结 Direct Reclaim 停机）
- **真机实测定论**：设备底层 Power HAL 会周期性自动将 kswapd 打回原生掩码 `7f`（CPU 0-6），模块执行的 48 次 `taskset 0f` 不仅全被内核覆写，且在局部生效期间将 CPU 3-6 大核剥离，诱发直接回收（Direct Reclaim）与 Allocstall 激增。
- **零干预彻底止血**：完全移除 `mt_lib.sh`、`memtonic.sh`、`fluency_shield.sh` 中的 `isolate_kswapd`、`restore_kswapd` 及状态锁，kswapd 亲和性彻底交由内核原生管理，消除无效 taskset churn 与潜在掉帧负优化。

### 修复：双 PID 提权与还原崩溃（三星应用分身/微信前台护盾真正生效）
- **根本原因**：`com.tencent.mm` 在双开（User 95）环境下，`pidof` 返回 `"17577 17976"`。原脚本直接传给 `toybox renice -p` 导致报 `bad pid` 语法错误，导致微信前台护盾与截屏预提权 100% 空跑。
- **重构实现**：
  - **Screenshot Sentinel 焦点预护航**：改为 `for _sc_p in $sc_fg_pids` 逐 PID 检验 cmdline 后操作；备份文件改为多行键值记录；还原时采用 `while IFS=: read` 循环差值还原；严禁对已高优线程反向降级。
  - **FR-9 前台护盾**：遍历 `pidof` 返回列表，校验 cmdline 后锁定主进程 PID 与对应 RenderThread 提权，彻底修复三星多开微信提权失效。

### 修复：消除 do_not_reboot 与 suggest=soft_reboot 矛盾建议
- 在 `memtonic.sh` 的 `kswapd_growth` 告警建议中接入 staged rollback 检测：若当前存在 `state: enabling` 的挂起回滚任务，**严禁输出 `suggest=soft_reboot`**，改为输出 `note=soft_reboot_suppressed`，消除运维建议内部打架，杜绝误导用户软重启而诱发 APEX 回滚导致 Root 丢失。

### 修复：CPU 护栏 ticks 基线更新时序倒置与 eval 变量泄露
- **基线前移**：将 `cpu_guard.sh` 中 `_ticks_${pid}` 基线更新逻辑移动至白名单/前台豁免判断之前，确保应用前台运行期间 ticks 始终跟随刷新，消除前台切后台瞬间 delta 虚高误触发 FR-12 极值降权的问题。
- **状态防污染**：在 `rogue_restore_one` 完成还原后执行 `unset _ticks_${pid} _hcnt_${pid}`，杜绝动态 eval 变量累积导致的 `VmData` 内存膨胀，并防止 PID 复用时的状态污染。

---

## v1.8.0 — Anti-Orphan, Screenshot Sentinel & Smart Cgroup Fusion（2026-09-30）

### 新增：FR-S Screenshot Sentinel（截屏感知护航与焦点预提权）
- **O(1) 零延迟感知**：监控截图目录文件数变化，毫秒级响应截屏事件，无 pgrep/dumpsys 常驻开销。
- **动态算力扩展**：截屏生成后 30 秒内，自动将 `kswapd0` 扩展至中核（mask `3f`），加速内存回收，防截屏瞬间打穿内存水位导致的 Direct Reclaim / Allocstall 卡顿。
- **截屏焦点预护航 (Proactive Boost)**：截屏瞬间精准抓取前台焦点应用（如微信），主动提权至 `nice=-10`，免疫三星 SmartCapture AI OCR 后台计算造成的 CPU/渲染抢占；30 秒后差值无缝还原。
- **双哨兵状态机协同**：Camera Sentinel 与 Screenshot Sentinel 互斥检查状态锁，退出时交叉校验，避免互相撤销 `kswapd` 掩码。

### 新增：FR-11 Top-App Cgroup 智能豁免
- 在 `cpu_guard.sh` 扫描中接入 `is_in_top_app_cgroup`，直接读取 `/proc/<pid>/cpuset` 判断 `/top-app*` 分组。
- 继承与信任内核调度意图，豁免微信后台截屏后合法高负载（AI 图形解码、二维码扫描），彻底解决误伤降权导致的切回卡顿。

### 新增：FR-12 脉冲毒瘤即时干预通道
- 针对单窗口 CPU > 300% 的瞬发极高突发毒瘤进程（如 5000%+ 脉冲），无需等待连续 3 个窗口，直接在首个窗口触发干预，解决脉冲式漏网问题。

### 修复：外部审计全部 5 项缺陷闭环
1. **彻底消除重复守护进程实例 (Singleton & Orphan Cleanup)**：
   - `memtonic.sh` 补齐 `restart` 控制分支（先执行 `stop`，等待 2 秒后再重启）；
   - 守护入口增加单例自检（PID + cmdline 校验），检测到存活实例直接拒绝启动；
   - `stop` 逻辑增加 `pkill -9 -f` 针对 `storm_guard`、`cpu_guard`、`fluency_shield` 的全量兜底清场，杜绝脱管孤儿进程。
2. **Kswapd 掩码幂等判断与备份值污染修复**：
   - 掩码比较采用 `sed 's/^0//'` 归一化，消除 `0f` 与 `f` 字符串不匹配引起的反复 `taskset` churn；
   - 过滤 `f` 和 `3f` 中间值，确保仅备份系统原生默认掩码（`7f`），避免 stop 时还原错误。
3. **前台护盾防抖与冷却机制 (Shield Cooldown)**：
   - 退出护盾后设置 5 秒静默冷却 `shield_cooldown_until`，彻底消除 PSI 持续高企时的 4 秒内抖动重复触发。
4. **系统级告警去重**：
   - `check_staged_rollback` 与 `kswapd_growth` 告警增加 6 小时时间戳去重，避免每小时刷屏污染日志。
5. **版本与元数据全量对齐**：
   - 同步更新 `module.prop`（`v1.8.0`, `versionCode=14`）、各脚本版本号与日志输出。

---

## v1.7.0 — Camera Sentinel Fusion（2026-09-30）

### 新增：FR-C Camera Sentinel（相机神圣护航）
- **统一感知**：通过轮询 `dumpsys media.camera` 的 `Active Camera Clients`，无论是用户直接打开三星相机，还是微信/支付宝/钉钉等应用内部调起相机，均 100% 覆盖。
- **激活时（相机打开）**：
  - 将 `kswapd0` 从效能小核（mask `0f`）扩展至中核（mask `3f`），防止高通 CamX 图形管线超时崩溃（有 `tombstone_11` 实证）。
  - 将 `cameraserver` 与 `vendor.samsung.hardware.camera.provider-service_64` 提权至 `nice=-10`，保障快门时延与录像帧率。
  - 写入 `camera_active.flag` 状态锁。
- **退出时（相机关闭）**：
  - 读取备份的原始 nice 值，计算数学差值精确还原，杜绝优先级反转。
  - 立即将 `kswapd0` 精准封印回效能小核（mask `0f`），不等 1 小时周期巡检，瞬间恢复桌面大核独享。
  - 删除 `camera_active.flag`。

### 修复：审计排查 5 项问题（全部解决）

**P0 — `isolate_kswapd()` 与 Camera Sentinel 冲突**
- 问题：`storm_window` 每 15 秒调用 `isolate_kswapd` 强行缩小 kswapd 掩码，会在相机录像时切断 CamX 的内存换页通道。
- 修复：函数头增加 `[ -f "$CAMERA_ACTIVE_FLAG" ] && return 0` 协同避让。

**P0 — `maintenance()` 与 Camera Sentinel 冲突**
- 问题：相机拍摄时内存 PSI 飙高，可能恰好触发 `compact_memory`，导致录像掉帧或快门卡顿。
- 修复：函数头增加 `camera_active.flag` 检查，相机活跃期绝对拒绝执行内存压实。

**P1 — Camera Sentinel 检测位置错误**
- 问题：若嵌套在 `is_boosting=1` 的代码块内，相机状态变化会在 15 秒护盾等待期间完全漏检。
- 修复：独立放置于 `fluency_shield.sh` while 循环的最顶部（`sleep 5` 之后），每 5 秒无条件运行。

**P2 — `fluency_shield.sh` renice 还原语义错误（经典 Bug）**
- 问题：还原时直接将保存的原始 nice 值（如 `-2`）作为 `renice -n` 的增量参数，导致每次护盾退出后 SurfaceFlinger/前台 App 优先级持续累积降低。
- 修复：还原时实时读取当前 nice 值，计算 `$((orig - cur))` 差值作为增量，数学精确，无论系统并发修改均能正确还原。

**P2 — `stop` 命令未清理 Camera Sentinel 残留文件**
- 问题：模块停止后 `camera_active.flag` 残留，导致下次启动时 `isolate_kswapd` 永久跳过。
- 修复：`stop` 分支增加 `rm -f camera_active.flag camera_vip.bak`。

---

## v1.6.2 — Toybox tr Hotfix（2026-09-29）

### 紧急修复：`tr -d '\0'` 死循环 CPU 泄漏
- 问题：`mt_lib.sh` 中 `pkg_of()` 使用 `tr -d '\0' < /proc/$pid/cmdline` 解析包名，在 Android Toybox 环境下遇到特殊内核线程或冻结进程时会触发死循环，多个 `tr` 进程同时占用大核 80%+ CPU，这是桌面滑动卡顿的根本原因。
- 修复：替换为 `strings /proc/$pid/cmdline | head -n 1 | cut -d: -f1`，彻底消除死循环风险。

---

## v1.6.1 — Kswapd Self-Healing（2026-09-29）

### 修复：kswapd 亲和性漂移自愈闭环
- 发现 Android Power HAL 在每次亮屏解锁后会强制重置所有系统进程的 CPU 亲和性，将 `kswapd0` 从 `0f`（效能小核）重置回 `7f`（全核）。
- 修复：在 `storm_window` 的 15 秒扫描循环内注入 `isolate_kswapd`，确保风暴窗口期内每 15 秒高频巡检并强制锁回。

---

## v1.6.0 — Sentinel P1 Fusion（2026-09-29）

### 新增：R2 Kswapd 效能小核物理隔离
- 利用 `taskset` 将 `kswapd0` 绑定至效能小核（CPU 0-3，mask `0f`），彻底隔离内核内存压缩任务对大核 UI 渲染算力的抢占。

### 新增：R3 息屏按需内存碎片整理
- 严格遵守双重安全条件（息屏 + PSI 内存高压），才触发 `compact_memory`，并配合 3600 秒冷却防抖，杜绝负优化。

### 新增：FR-4 CPU 失常护栏（`cpu_guard.sh`）
- 连续 3 个 60 秒窗口内 CPU > 50% 的用户应用 → `renice +10` 温和降权；CPU 回落后自动还原；高优线程/前台服务豁免。

### 新增：FR-5 崩溃雷达
- 旁路监听 `/data/system/dropbox`，检测 SYSTEM_TOMBSTONE、system_app_crash、ANR 事件。

### 新增：FR-7 结构性健康追踪
- 每小时打点内存健康指标，kswapd CPU 增量 > 90s/h 触发内存颠簸告警。

### 新增：FR-8 Vulkan 护盾（`vk_injector.sh`）
- 延时注入全局 Vulkan 渲染后端，并实现无障碍服务假死自愈。

### 新增：FR-9 前台绝对护盾（`fluency_shield.sh`）
- PSI 内存压力飙升时精准提权前台 SurfaceFlinger + 主线程 + RenderThread。

### 新增：应用内压力测试脚本（`in_app_stress_test.sh`）

---

## v1.5.x — Sentinel P0 Fusion（历史版本）

- Sentinel P0：`check_staged_rollback`（防硬重启丢 Root）、`capture_incident`（黑匣子快照）、`check_root_liveness`（KernelSU 驱动自检）。
- v1.5.0：还原批量极速重构（185s → <2s），启动风暴 PSI 平滑冷却，动态前台服务豁免（`oom_score_adj <= 200`）。
- v1.5.1：修复 Launcher 优先级错乱、stop 还原失效、高优线程降级、快照覆盖竞争等热修复。

