# RMG NetGuard v3.2.5 (vc43)

**发布日期**：2026-12-14  
**适用环境**：Samsung Galaxy S23 Ultra (`SM-S9180`, Android 16, KernelSU v3.3.1+ / 临时 Root) + AdGuardHome (`20261212` `aghctl` / 旧版双兼容) + ClashMetaForAndroid (`2.11.33.Meta`)

## 核心变更

### 1. 体系化根治国内 App / 金融终端 / 推送 SDK 的 `fake-ip` 死锁
- **问题根因**：仅靠硬编码 20 条 `fake-ip-filter` 无法覆盖长尾国内金融/办公/推送 SDK（如万德投顾终端 `wx.wind.com.cn` / `news.windin.com`、雷鸟 AR、阿里云推送等）；且未配置 `sniffer:` 时，长连接缓存的过期 `198.18.x.x` 无法嗅探 SNI 导致死锁。
- **解决方案**：
  - `patch_clash()` 自动检测并在缺失时合成标准 Mihomo `sniffer:` 块（HTTP/TLS/QUIC）；
  - 将 `fake-ip-filter` 升级为 `geosite:private`、`geosite:cn` + `+.samsungconnectivity.com`、`*.mcdn.bilivideo.cn`、`*.mcdn.bilivideo.com`、`*.szbdyd.com`、`+.wind.com.cn`、`+.windin.com`；全部国内域名直出真实 IP，海外域名正常走 `fake-ip`，11 组代理子域由 `sniffer` 无损兜底。

### 2. 完整适配新版 AdGuardHome (`20261212` / `aghctl`) 架构变更
- 新版 AGH 模块改由 `/data/adb/agh/bin/aghctl` 托管，PID 文件迁移至 `/data/adb/agh/agh.pid`，且通过原子重命名写盘（触发 Toybox `inotifyd` 的 `y` / `IN_MOVED_TO` 事件）。
- `agh_pid()` 与 `on_agh.sh` 兼容 `/data/adb/agh/agh.pid` 与 `/data/adb/agh/bin/agh.pid` 双路径，启动等待窗口扩展至 20s；`ensure_listeners()` 监听掩码升级为 `:ndwy`（Clash 监听同步补齐 `y` 事件），实现 `aghctl stop <-> start` 双向秒级自动联动。

### 3. 清除离线回退态被墙的海外 DoH `fallback`
- 修复 AGH 离线时 `override.json` 写入被墙 `https://1.1.1.1/dns-query` / `https://dns.google/dns-query` 并与 `fallback-filter` 冲突的问题，离线态统一使用国内无状态 DNS（`["223.5.5.5","119.29.29.29"]`）+ `fallback: []`。

## 实机验收摘要（SM-S9180 / Android 16）
- 回归测试 `scripts/test_netguard_patch.py`（6 夹具 + PyYAML）：**PASS**；6 份真机 Clash 订阅 3 轮干跑：**6/6 PASS**
- KernelSU 原生热安装：`KSUD_INSTALL_RC=0`，`UPDATE_LOCK=NONE`，7 个 `.sh` 全部 `SYNTAX_OK`
- `aghctl stop -> start` 双向自动联动：停止后自动切国内无被墙 `fallback: []`，启动后 1 秒内自动重注 `-o tun+` 并恢复 `127.0.0.1:5591`（`hijack=1, tun_bypass=1, uid0_route=1, patched=yes, fallback=0`）
- 实机 DNS 实测：`wx.wind.com.cn` / `news.windin.com` → `180.96.8.44`（真 IP）；`mcdn.bilivideo.cn` / `tmead.y.qq.com` / `applog-perf.uc.cn` → `127.0.0.1`（0ms 直拒）；`upos-sz-mirrorcos.bilivideo.com` → 官方 CDN 真 IP；`www.google.com` → `198.18.0.4`（海外代理正常）
- 健康度：`INOTIFY_COUNT=2`，两路 `inotifyd` `FD9=NONE`，`BAD_172_19_SOCKETS=0`，CMFA 零配置解析报错。
