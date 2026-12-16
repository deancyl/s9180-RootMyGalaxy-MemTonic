# RMG NetGuard v3.3.0 (vc45)

## 本次更新：WebUI 全栈坑点体检（`doctor`）与一键全栈修复（`repair`）

将此前在三星 S23 Ultra（Android 16 + KernelSU + AdGuardHome + ClashMetaForAndroid）上经历的全部 9 类高频断网/卡顿坑点沉淀为 WebUI 内的实时可视化体检与一键幂等修复能力：

### 9 项全栈体检与一键修复覆盖范围
1. **AGH 防倒灌路由**：校验 IPv4/IPv6 `pref 24500 nop` 与 `pref 17500 (0x0/0x3ffff uid 0 -> goto 24500)` 无 `unresolved`，异常时通过 `/system/bin/ip`（iproute2）重建并清理错绑 `172.19.x` 僵死连接。
2. **53 端口劫持与豁免**：校验 `ADGUARD_REDIRECT_DNS` 顶部 `-o tun+ -j RETURN` 及 `CaptivePortal`/`NetworkStack` 豁免；AGH 离线时自动摘除残留劫持链防断网。
3. **双 `inotifyd` 自动联动**：自愈 AGH（兼容新版 `aghctl` 双路径 `/data/adb/agh:ndwy` + `/data/adb/agh/bin:ndwy`）与 Clash 监听器。
4. **AGH 上游防僵死（对齐 Android 16 `netd` 3s 红线）**：检测并自动修正含 DoH/DoT 或超长超时的 `AdGuardHome.yaml` 为纯无状态并行 UDP（`223.5.5.5`、`119.29.29.29`、`223.6.6.6`，备 `1.12.12.12`，`upstream_timeout: 1.2s`），改动前备份至 `/data/local/tmp/AdGuardHome.yaml.netguard.bak` 并安全重启 AGH（显式 `9>&-` 杜绝 `flock` fd 继承死锁）。
5. **B 站业务接口白名单**：自动幂等放行 `@@||interface.bilibili.com^`，防止 HaGeZi 等过滤列表误拦，且完整保留用户既有 `user_rules`。
6. **Clash 串联与防死锁补丁**：检测并修复 `sniffer`（`override-destination: false`）、`geosite:cn`/`geosite:private` 放行、及 `override.json` / `nameserver-policy` 被墙 DoH 漂移。
7. **Clash 内存配置同步告警（`clash_stale`）**：自动比对 `config.yaml` 修改时间与运行中 Clash 进程启动时间，若发现“磁盘已补丁但内存未重载”，在 WebUI 顶部横幅与状态徽章醒目提醒手动关开一次 Clash 生效。
8. **Android `netd` DNS 健康度**：检测 `dumpsys dnsresolver` 是否出现 `BROKEN` DNS。
9. **KernelSU 模块状态**：清理无待合并目录的残留 `update` 锁定标记，防止管理器开关锁死与按钮隐藏。

### 实机验证（SM-S9180 / Android 16 / KernelSU v3.3.2）
- `/system/bin/sh -n netguard.sh`：`SYNTAX_OK`
- `netguard.sh doctor`（修复前）：`8 ok / 1 warn / 0 fail`（精准检出缺 B 站白名单）
- `netguard.sh repair`（首轮）：自动修正 AGH 配置并放行 `interface.bilibili.com`、安全重启 AGH、补齐劫持豁免
- `netguard.sh doctor`（修复后）：**`9 ok / 0 warn / 0 fail`**
- `netguard.sh repair`（二次幂等）：`fixed_cnt=0`，零重复重启；`/proc/<agh_pid>/fd` 零 `flock` 锁泄漏
