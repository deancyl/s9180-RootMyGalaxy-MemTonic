# RMG NetGuard v3.2.4 (vc42)

**发布日期**：2026-12-13  
**适用环境**：Samsung Galaxy S23 Ultra (`SM-S9180`, Android 16, KernelSU v3.3.1+ / 临时 Root) + AdGuardHome + ClashMetaForAndroid

## 核心变更

### 1. 根治“开 Clash 加载 B 站视频 5 秒黑屏”及国内 `fake-ip → DIRECT → 0.0.0.0` 重传风暴
- **问题根因**：AGH 广告规则拦截 `mcdn.bilivideo.cn`、`mcdn.bilivideo.com`、`szbdyd.com`、`tmead.y.qq.com`、`data.bilibili.com`、`applog-perf.uc.cn` 等域名返回 `0.0.0.0`。在 Clash `fake-ip` 模式下，App 先拿到 `198.18.x.x` 假 IP，随后命中排在 `IP-CIDR,0.0.0.0/32,REJECT` 之前的国内 `DIRECT` 规则，Clash 尝试直连 `0.0.0.0` 失败且 TUN 不回 RST，导致客户端 TCP SYN 重传 3~5 秒超时才切回官源。
- **解决方案**：
  - 将 `patch_clash()` 的 `fake-ip-filter` 重构为单点数组驱动，支持多行列表、单行内联 `[...]` 及缺省补建，幂等注入 20 条无代理子域冲突的条目（连通性探活 + `*.mcdn.bilivideo.cn` / `*.mcdn.bilivideo.com` / `*.szbdyd.com` / `*.uc.cn` / `*.qq.com.cn` + 14 个国内大厂 `DIRECT` 主域），严格避开 `+.cn` / `+.apple.com` / `+.icloud-content.com` / `+.itunes.apple.com` 等存在代理子域冲突的父域。
  - 同步补齐无 `dns:` 段订阅自动合成 `dns:` 块、接管 `direct-nameserver:` 字段及 `is_profile_patched()` 全项校验。

### 2. 根治 KernelSU `ASH_STANDALONE=1` 劫持导致 `pref 17500` 消失与冷开机建规则失败
- **问题根因**：`ksud` 在 `ASH_STANDALONE=1`（BusyBox `ash` 独立模式）下执行模块脚本时，裸调 `sh` 与 `ip` 会被 BusyBox applet 劫持。BusyBox `ip` 无法识别 `goto 24500` / `nop` / `uidrange`，导致 `ensure_agh_direct_route()` 误判 `17500` 异常并将其删除，随后重建静默失败。
- **解决方案**：
  - 所有入口脚本（`service.sh` 含冷开机第 56 行、`action.sh`、`uninstall.sh`、`netguard.sh`）顶部加入 `unset ASH_STANDALONE` + `exec /system/bin/sh` 自举切壳；`hotinstall.sh`、`on_agh.sh`、`on_clash.sh`、`webroot/index.html` 显式调用 `/system/bin/sh`。
  - `netguard.sh` 与 `uninstall.sh` 显式绑定 `IP_BIN="/system/bin/ip"`，修改规则前校验 `ip_is_iproute2` 并记录失败 stderr。

### 3. `mksh` 安全 `flock` 并发锁与临时文件进程隔离
- 采用 `( flock -xn 9 ... ) 9>"$RUN/.lock.fd"` 有界轮询，规避 `mksh` 下 `exec 9>` 的 `FD_CLOEXEC` 陷阱及 Toybox `flock` 无 `-w` 限制；两处 `nohup inotifyd ... &` 显式追加 `9>&-` 杜绝永久死锁。
- `integ_on` / `integ_off` 均纳入互斥锁保护；`.cfg.tmp`、`.ov.tmp`、`$LOG_FILE.tmp` 全部追加 `.$$` 进程隔离；`service.sh` 停旧等待退出；`on_clash.sh` 改用 `.patch_ts` 时间戳防递归。

## 实机验收摘要（SM-S9180 / Android 16）
- 单元回归 `scripts/test_netguard_patch.py`（6 组测试夹具 + PyYAML）：**PASS**
- 6 份真机 Clash 订阅 3 轮往返干跑 + PyYAML 校验：**6/6 PASS**
- KernelSU 原生热安装：`KSUD_INSTALL_RC=0`，`UPDATE_LOCK=NONE`，`INOTIFY_COUNT=2`，`BAD_172_19_SOCKETS=0`
- `ASH_STANDALONE=1 /data/adb/ksu/bin/busybox sh` 模拟执行 `action.sh` 与 `service.sh`：`17500` / `24500`（v4+v6）100% 完好，`uid0_route=1`
- `flock` 非死锁校验：连续 2 次 `sync_rules` 耗时 2s，两路 `inotifyd` `FD9=NONE`
- B 站 UID (`10596`) 开 Clash 实测：`mcdn.bilivideo.cn`、`tmead.y.qq.com`、`data.bilibili.com`、`applog-perf.uc.cn` 均 0ms 返回 `127.0.0.1` 直拒，官方 CDN `upos-sz-mirrorcos.bilivideo.com` 正常解析。
