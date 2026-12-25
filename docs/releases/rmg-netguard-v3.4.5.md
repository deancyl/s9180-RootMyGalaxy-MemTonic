# RMG NetGuard v3.4.5 (vc53)

发布日期：2026-12-25

## 白话速览（你实际会感受到的变化）
- **补齐“未来新冒出来的公共 DNS”这一最后盲区**：在 `v3.4.4` 保护机场私有 DNS 的基础上，进一步把 `nameserver-policy` 升级为**三层防误伤收口**——凡是 `rule-set:` 或 `geosite:` 这种通用大规则集，**不管订阅未来填的是哪家新公共 DoH/DoT，一律收口回 AdGuardHome**（`rcode://` 拦截规则原样保留）。
- **机场私有 DNS 与节点域名依然绝对安全**：代理节点域名继续从 `proxies:` / `proxy-providers:` 动态提取并豁免；非规则集的具体域名如果配置了私有 DoH（如 `<account-id>.alidns.com`）或私有端口 DNS（如 `<ip>:8053`），依然原样放行，不误伤不断网。
- **离线兜底与在线恢复保持零误伤且幂等**：AGH 停止切到 `223.5.5.5` 兜底时，通用规则集同步切换到兜底 DNS，代理节点专用私有 DNS 仍完整保留。

## 技术细节与修复清单

### 1. `nameserver-policy` 三层防误伤判定（`scripts/ng_clash.sh`）
在 `patch_clash()` 与 `is_profile_patched()` 的 awk 解析器中（兼容 Android `bwk awk 20240728`，无 `{m,n}` 区间量词）对称新增 `is_ruleset_or_geosite_key(k)` 并升级 `should_rewrite_nsp(k, v)`：
- **第 0 层（永远保留）**：`is_rcode_val(v)` 为真（如 `rcode://success`）→ 原样保留；
- **第 1 层（通用规则集全收口）**：Key 剥离引号并转小写后匹配 `/^(rule-set|geosite):/` → 无视上游是已知还是未来新增的未知公共 DNS（DoH/DoT/UDP/TCP），一律收口回目标 `$ns`；
- **第 2 层（代理节点域名豁免）**：Key 命中动态提取自 `proxies:` / `proxy-providers:` 的代理节点域名或其子域 → 原样保留；
- **第 3 层（其余具体域名精准收口）**：仅对 `system`、`dhcp://`、`127.0.0.1:5591`、目标 `$ns` 及已知国内外公共/被墙 DNS 精确集合（含 `onedns.net`/`openbld.net` 后缀）收口；陌生或机场私有 DNS 一律原样保留。

### 2. 版本号同步
- `module.prop` 及模块内 10 处版本声明统一由 `v3.4.4 (vc52)` 升至 `v3.4.5 (vc53)`，保持纯 LF，零触碰其他模块。

## 实机与离线验证（SM-S9180 / KernelSU v3.3.2）
- **语法与格式门禁**：14/14 文件纯 LF；12/12 `.sh` 通过设备 `/system/bin/sh -n`。
- **三组样本矩阵回归（设备真实 `bwk awk` 隔离测试）**：
  - **样本 A（含私有 DoH / 私有 UDP DNS 的真实流式订阅）**：在线 `127.0.0.1:5591` 与离线 `223.5.5.5` 均完整保留两条机场私有 DNS，原 Cloudflare DoH 全量收口无泄漏，`is_profile_patched` 通过，二次补丁 `PATCH_CHANGED=0`。
  - **样本 B（含 `rule-set:cn` 公共 DoH 的真实块式订阅）**：`rcode://success` 保留，`rule-set:cn` 收口为单行 `- 127.0.0.1:5591`，`is_profile_patched` 通过，二次补丁 `PATCH_CHANGED=0`。
  - **样本 C（合成未来未知公共 DNS：块式+流式）**：覆盖 `rule-set:cn` 单值、`'geosite:cn'` 混合列表（含 `rcode://success`）、`geosite:geolocation-cn` 多行 `tls://...:853` 及流式 `{...}`；补丁前正确检出未合规，补丁后所有 `rule-set:`/`geosite:` 未知上游全量收口（离线态切换为 `223.5.5.5`），同时 `rcode://success`、`*.airport-priv.example` 私有 UDP 及 `*.node-host.example` 私有 DoH 全部原样保留，`is_profile_patched` 通过，二次补丁 `PATCH_CHANGED=0`。
- **零重启热部署与连通性实测**：14/14 文件本地↔设备 SHA256 一致，`sync_rules` 二次执行 `events delta=0`，`/data/adb/modules/` 零 `.bak`、无 `update` 锁，`/data/tombstones/` 维持 `64`（`delta=0`）；`127.0.0.1:7890` 与 `tun0` 双路均返回 **`HTTP/1.1 204 No Content`**。
