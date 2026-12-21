# RMG NetGuard v3.4.0 (vc48)

发布日期：2026-12-21

## 白话速览（你实际会感受到的变化）
- **WebUI 直接一键启停 / 重启 AdGuardHome**：以前临时关掉 AGH 排障后，想再打开还得切去 AGH 模块或敲命令；现在 NetGuard 面板直接有「启动/重启 AGH」和「停止 AGH」按钮，启动后会自动恢复广告过滤和 Clash 串联，关掉时自动切回 `223.5.5.5` 保网不断。
- **遇到误拦域名直接“就地放行”**：WebUI 新增「AGH 域名快捷白名单」卡片，遇到公司 Wi-Fi 或小程序打不开时，输入域名点「放行」即可写入并重载生效，不用再一刀切关掉整个 AGH（B 站与 Google FCM 关键白名单内置保护不可误删）。
- **纯 UDP 两档超时可按需切换**：默认保持 `1.2s` 极速纯 UDP；遇到弱 Wi-Fi 波动时可一键切至 `2.0s` 弱网宽容纯 UDP（仍在系统超时红线内，坚决不引入易卡死的 DoH），减少无谓超时。
- **排障可视化 & 消除假红牌**：体检升级至 11 项，新增 AGH 超时与 TUN 倒灌遥测、折叠「事件与异常日志」面板及「刷新连接 (清僵死)」按钮；同时修复了 AGH 离线熔断时体检误报 Clash 补丁“异常”的假警报。

## 技术细节与修复清单

### 1. 修复 AGH 离线熔断态（`fallback=1`）体检误报
- `is_profile_patched [expected_ns]` 升级为按目标 DNS（在线 `127.0.0.1:5591` / 离线熔断 `223.5.5.5`）校验；`do_doctor()` 在 `port_ok=0 && -f "$FLAG_FB"` 且配置合规指向 `223.5.5.5` 时准确报 `warn`（不再误报 `fail`），`do_status()` 同步返回 `patched="yes"`。

### 2. 多 VPN TUN 倒灌防御与 `flush_conn`
- 扩展 `flush_stale_agh_tun_sockets()` 覆盖 `172.19.x`（ClashMeta）与 `198.18.x`（FlClash 等多 VPN 客户端）及对应 IPv4-mapped IPv6，严格沿用 `ss -H -K -t -4/-6 -n` 防止 Android 16 `ss` 空指针 SIGSEGV；新增 `flush_conn` 指令供 WebUI 一键刷新路由与清理僵死连接。

### 3. AGH 生命周期直控与纯 UDP 档位联动
- 新增 `agh_start` / `agh_stop` / `agh_restart`，统一经 `_agh_ctl_cmd` 兼容 `AGH 20261218`（`tool.sh`）与 `aghctl`，全链路附带 `</dev/null >/dev/null 2>&1 9>&-` 防 `flock` fd 9 泄漏；启停后同锁内同步执行 `sync_all` 保障脱离 `fallback` 与 v4/v6 劫持立即一致。
- 新增 `set_upstream fast|relaxed`（持久化 `$RUN/agh_profile` 并纳入 `customize.sh` 升级迁移），与 `agh_yaml_audit_upstream()`、`agh_yaml_repair()` 100% 联动；重启 AGH 后同步 `sync_all` 消除体检瞬态闪烁。

### 4. AGH 域名快捷白名单与第 11 项健康遥测 / 日志面板
- 新增 `wl_list` / `wl_add` / `wl_del`：前后端双重字符集校验防注入、内置保护 `interface.bilibili.com` 与 `mtalk.google.com` 不可删、备份至 `/data/local/tmp/AdGuardHome.yaml.netguard.bak` 后以 `cat >` 原地覆写保留 `root:net_raw 0600`。
- 新增第 11 项体检 `agh_log_audit()`（仅扫 `bin.log` 尾 1000 行，毫秒级只读）与 `log_panel` 折叠日志接口；WebUI 纯 ES5 兼容并全按钮纳入 `setB()` 互斥锁。

## 实机验证记录（Samsung Galaxy S23 Ultra / SM-S9180 / Android 16 / KernelSU 3.3.2）
- KernelSU v3.3.2 原生热安装（`no reboot required`），`sh -n` 零错误、`UPDATE_LOCK=NONE`、`NO_BAK_IN_MODULES`；
- 离线熔断态（`agh_pid=0, fallback=1`）实测 `patched="yes"`，`doctor` 返回 `ok=8, warn=3, fail=0`（误报消除）；
- `agh_start` 一键拉起 AGH（`5591` 监听），自动清除 `fallback`、恢复 v4/v6 劫持与 Clash 串联、`LOCK_FD_LEAK=NONE`、`doctor` **11/11 全绿**；
- `set_upstream relaxed`（`2s`）↔ `fast`（`1.2s`）切换后立即 `doctor` 均 **11/11 全绿（零闪烁）**，二次 `repair` `fixed_cnt=0`；
- `wl_add` / `wl_del` 实测 `AdGuardHome.yaml` 保持 `root:net_raw 600`，`wl_add "bad;id"` 与 `wl_del mtalk.google.com` 均拦截返回 `ok=0`；
- `flush_conn` 执行后 `/data/tombstones/` 数量 `64 -> 64`（**0 新增崩溃**）。
