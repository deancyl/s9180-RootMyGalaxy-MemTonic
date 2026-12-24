# RMG NetGuard v3.4.1 (vc49)

发布日期：2026-12-24

## 白话速览（你实际会感受到的变化）
- **功能、按钮和网络规则零变化，但底层更干净、更稳、更不容易误伤**：把原本近 1,900 行的单文件大脚本拆成 1 个轻量入口 + 4 个分工清晰的模块，后续排障和升级更安全。
- **彻底告别宽泛 `pkill -f` 误杀**：以前刷监听器或停服务时，如果恰好有别的命令参数里包含 `on_clash.sh` / `on_agh.sh`，可能会被一起误杀；现在先做一次进程快照粗筛，再逐参数核对真实 `inotifyd` / `sh` 启动路径，实测哑进程 `100%` 存活且刷新只要 **`0.39 秒`**。
- **补齐 PID 启动时间防复用校验**：`inotify.pid` / `clash_inotify.pid` 现在也记录 `pid:starttime`，即使系统重启后 PID 被复用也不会误判或误杀。

## 技术细节与修复清单
- **无损模块化拆分（零契约破坏）**：
  - `scripts/netguard.sh`（1,888 行 → 87 行）：唯一 CLI 入口、常量定义与 `case` 路由；
  - `scripts/ng_core.sh`：日志轮转、锁、`mode/integ/profile`、`ng_pid_starttime()` / `ng_write_pidfile()` / `ng_alive_pidfile()`、`ng_matches_listener()` / `ng_has_listener()` / `kill_verified_ng()` 与 AGH 多级探测；
  - `scripts/ng_net.sh`：UID 0 防倒灌策略路由（`17500→24500 nop`）、僵死 socket 清理（限定 `ss -H -K -t -4/-6 -n`）、`-o tun+` 旁路与挂载/摘除；
  - `scripts/ng_clash.sh`：Clash 配置补丁（`patch_clash()` 幂等回归 `c1=1 ip1=0 c2=0`）、`override.json` 同步、漂移检测、双 `inotifyd` 自愈与 `sync_all`/`do_stop`；
  - `scripts/ng_agh_diag.sh`：AGH YAML 审计修复、域名白名单管理、11 项全栈 `doctor`/`repair`/`status`。
- **防误杀与 Android 16 Toybox 兼容性根治**：
  - `ng_core.sh` / `service.sh` / `uninstall.sh` / `action.sh` 全面弃用裸 `pkill -f` / `pgrep -f`，统一改用 **`ps -A -o PID,ARGS` 单次粗筛 + `tr '\0' '\n'` 精确解析 `argv[0]/argv[1]`**（规避 Toybox `awk 'BEGIN{RS="\0"}'` 截断缺陷），并跳过 `$$`/`$PPID`。
- **升级与打包同步**：`module.prop` 升至 `v3.4.1 (vc49)`，根仓 `modules/rmg_netguard` 与 `release-repo/modules/rmg_netguard` **14/14 文件 SHA256 一致**。

## 实机与离线验证（SM-S9180 / `S9180ZHS8FZG1` / KernelSU v3.3.2）
- 离线校验：`sh -n` 全过、纯 LF、`ng_clash.sh` `patch_clash()` 离线 YAML + `override.json` 幂等回归通过（`c1=1 ip1=0 c2=0`）。
- 真机热部署（零重启）：`update=absent`、`inotify.pid` / `clash_inotify.pid` `starttime` 实测匹配、`refresh_clash_watch` 耗时 **`390 ms`** 且假进程 `D2` 存活未被误杀、`doctor` 返回 **`10 ok / 1 warn / 0 fail`**（`1810 ms`，`warn` 为近期 959 次上游 UDP 超时遥测）、`/data/tombstones/` 维持 `64`（0 新增）。
