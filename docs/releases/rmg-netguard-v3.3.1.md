# RMG NetGuard v3.3.1 (vc46)

发布日期：2026-12-17

## 本次更新

### 1. 固化 AGH 关键白名单（B 站接口 + Google FCM `mtalk.google.com`）
- `netguard.sh doctor` 与 `repair` 将 `AdGuardHome.yaml` 的 `user_rules` 保护扩展为同时校验与幂等补齐：
  - `@@||interface.bilibili.com^`（防止 HaGeZi 等过滤列表误拦 B 站核心接口）
  - `@@||mtalk.google.com^`（防止第三方过滤列表误杀 Google FCM 推送服务器）
- 一键修复前自动备份原配置至 `/data/local/tmp/AdGuardHome.yaml.netguard.bak`，完整保留用户已有自定义规则，重启 AGH 时显式关闭 `flock` fd (`9>&-`) 防锁泄漏。

### 2. 新增第 10 项只读体检探针：`FCM 5228 直连与 IPv6 边界`（零后台开销）
- 仅在打开 WebUI 或调用 `netguard.sh doctor` 时按需执行，不增加任何后台唤醒：
  - 校验 `ip6tables -t filter -S ADGUARD_BLOCK_DNS` 所有 `REJECT`/`DROP` 规则均严格限定于 `--dport 53`；
  - 探测 GMS 实时 `5228`/`5229`/`5230` `ESTAB` 长连接（区分 IPv6 / IPv4）；
  - 顺带核查三星 `GmsAlarmManager` 的 `isGmsNetWorkLimt` 状态。

### 3. 实机验证记录（Samsung Galaxy S23 Ultra / SM-S9180 / Android 16 / KernelSU 3.3.2）
- `/system/bin/sh -n netguard.sh` 语法检查通过；
- `doctor` 检出缺 `mtalk.google.com`（9 ok / 1 warn / 0 fail）→ `repair` 自动补齐并安全重启 AGH → 二次 `doctor` **10/10 全部正常** → 二次 `repair` 幂等（`fixed_cnt: 0`）；
- `/proc/<agh_pid>/fd` 确认无 `.lock.fd` 泄漏，`user_rules` 完整保留原有自定义规则；
- `ip6tables` 仅限 53 端口，GMS IPv6 直连 `5228` 保持 `ESTAB`，无 `update` 锁定残留。
