## RMG NetGuard v3.2.3 (vc41) — Post-Audit Hardening & Read-Only Status Hygiene

### 核心修复（闭环全量代码审计 8 项发现）
- **纯只读 `status` 与 `disable` 硬尊重**：`do_status()` 改为纯只读观测，`sync_all()` 开头检查 `disable`/`remove` 立即退出，彻底解决停用/禁用模块后刷新 WebUI 或点击【执行】悄悄复活服务与规则的问题。
- **保护机场国内 DoH/DoT URL**：`sanitize_doh()` 恢复 AGH 时保护 `https://223.5.5.5/dns-query` 与 `tls://223.5.5.5` 不被误改；`is_profile_patched()` 补全 `https://8.8.4.4/dns-query` 与 `tls://...` 漂移检测。
- **补全 `override.json` 实时监听**：`inotifyd` 监听列表新增 `files/clash:wm`，`on_clash.sh` 改为 `.lock` 防递归并交由 `is_profile_patched()` 做真实一致性判断。
- **IPv4/IPv6 双栈状态校验与完整清场**：`do_status()` 同时校验 IPv4/IPv6 的 `24500 nop` + `17500 goto 24500`；`do_stop()` 与 `uninstall.sh` 同步清理 NetCheck UID（`10173`/`1073`）绕过规则。
- **并发冷启动 `tun0` 错绑连接检测/清理**：新增 `flush_stale_agh_tun_sockets()`，仅针对 `AdGuardHome` 自身 `172.19.x` TCP 连接精准尝试 `ss -K`（内核不支持时优雅降级记录 `[WARN]`）。
- **去重精简 & 持久回归测试**：消除 4 处重复 `inotifyd` 拉起与 `hotinstall.sh` 重复清场（补齐 `action.sh` `nohup`），新增 `scripts/test_netguard_patch.py` 回归测试。

### 真机验证（Samsung S23 Ultra `SM-S9180` / Android 16 / KernelSU v3.3.1）
- `patch_clash()` 回归测试（含国内 DoH 保留与回退/恢复幂等）+ `PyYAML` 校验全部通过；
- `stop` 隔离验证：`17500/24500`（v4/v6）、`-o tun+`、`UID 10173/1073`、双 `inotifyd` 全部清零；
- `disable` 只读验证：禁用后执行 `netguard.sh status` 与 `action.sh`，`AFTER_DISABLE_STATUS_17500=0`、`AFTER_DISABLE_STATUS_INOTIFY=0`（零复活）；
- 最终交付态：`CLASH_WATCH_HAS_FILES_CLASH=1`、`FINAL_BAD_172_19_SOCKETS=0`、`FINAL_AGH_BINLOG_ERRORS=0`、`FINAL_INOTIFY=2`。
