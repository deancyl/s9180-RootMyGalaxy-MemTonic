# RMG NetGuard v3.4.4 (vc52)

发布日期：2026-12-25

## 白话速览（你实际会感受到的变化）
- **修复部分机场订阅切完/重载后“国内能开、外网 502 断连”的问题**：有些机场的节点域名在公网 DNS（例如 `223.5.5.5`）根本查不到（直接返回 `NXDOMAIN`），必须依赖订阅自带的专属私有 DoH 或非标准端口私有 UDP DNS 才能解析。`v3.4.3` 对 `nameserver-policy` 做了一刀切全量收口，把这类机场私有 DNS 也改成了 `127.0.0.1:5591`，导致节点解析失败、外网代理返回 `502 Bad Gateway`。
- **精准保护机场私有 DNS，同时照样堵死公共 DNS 绕过**：`v3.4.4` 改用「代理节点域名豁免 + 已知公共/被墙 DNS 精确集合收口」双重防误伤策略——只要是机场节点专用域、私有 DoH（如 `<account-id>.alidns.com`）或私有端口 DNS（如 `<ip>:8053`），一律原样放行保留；而 `doh.pub`、`dns.alidns.com`、`dns.cloudflare.com`、`dns.google`、`223.5.5.5`、`1.1.1.1` 等公共/被墙 DNS 依然全部收口回 AdGuardHome，广告拦截与防污染不打折。
- **离线兜底与在线恢复同样零误伤**：即使 AdGuardHome 临时停止、Clash 自动熔断到 `223.5.5.5` 兜底，代理节点专用私有 DNS 依然完整保留，恢复 AGH 后也自动幂等同步，不再反复误改。

## 技术细节与修复清单

### 1. `nameserver-policy` 精准收口与代理节点域名豁免（`scripts/ng_clash.sh`）
- **新增 `clash_proxy_domains()`**：
  - 仅扫描 `$CFG` 中 `^proxies:` 到下一个顶级键之间的行（严格匹配边界 `(^|[[:space:],{])server:[[:space:]]*`，避免误匹配 TLS `servername:`），以及 `^proxy-providers:` 下的 `url:` 主机名；
  - 跳过纯 IPv4/IPv6，提取去重后的小写完整主机名及其末两段根域名传入 awk。
- **新增 4 个纯 POSIX/bwk awk 辅助函数**（兼容 Android `bwk awk 20240728`，无 `{m,n}` 区间量词）：
  - `extract_dns_host(v)`：剥离引号、行内注释、`#节点标签`、协议前缀（`https://`/`http://`/`tls://`/`quic://`/`h3://`/`udp://`/`tcp://`/`sdns://`）、路径与 `:port`（兼容 `[ipv6]:port`）；
  - `is_proxy_host_key(k)`：忽略 `rule-set:` 与 `geosite:` 键，对其余键剥离前导 `*.`/`+.`/`.` 后与 `proxy_doms` 做精确或子域匹配；
  - `is_public_or_walled_dns(v)`：仅当值为 `system`、`dhcp://`、`127.0.0.1:5591`、目标 `$ns`，或主机名精确命中已知国内/海外公共与被墙 DNS 集合（含 `onedns.net`/`openbld.net` 后缀）时返回 `1`；机场私有子域 DoH（如 `<account-id>.alidns.com`）与私有 IP:port（如 `<ip>:8053`）均返回 `0` 原样保留；
  - `should_rewrite_nsp(k, v)`：`!is_rcode_val(v) && !is_proxy_host_key(k) && is_public_or_walled_dns(v)`。
- **3 种 YAML 语法路径统一接入**：`patch_clash()` 与 `is_profile_patched()` 的流式 `{ k: v, ... }`、块级单行/内联列表 `k: [...]` 以及块级多行列表 `- val`（记录 `nsp_cur_key`）全部镜像接入 `should_rewrite_nsp(k, v)`，确保补丁写入与漂移检测严格一致。

### 2. 版本号同步
- `module.prop` 及模块内 10 处版本声明统一由 `v3.4.3 (vc51)` 升至 `v3.4.4 (vc52)`，保持纯 LF 与原有目录结构，零触碰其他模块。

## 实机与离线验证（SM-S9180 / KernelSU v3.3.2）
- **语法与格式门禁**：14/14 文件纯 LF；12/12 `.sh` 通过设备 `/system/bin/sh -n`。
- **双订阅真实样本矩阵回归（隔离目录，真实 `bwk awk`）**：
  - **含私有 DoH / 私有 UDP DNS 的流式订阅**：在线 `127.0.0.1:5591` 补丁态与离线 `223.5.5.5` fallback 态均完整保留两条机场私有 DNS，同时 `+.google.com` 等原 Cloudflare DoH 全部收口且零泄漏；`is_profile_patched` 均返回 `0`，二次补丁幂等 `PATCH_CHANGED=0`。
  - **含 `rule-set:cn` 公共 DoH 的块式订阅**：`rcode://success` 完整保留，`doh.pub`/`dns.alidns.com` 收口为单行 `- 127.0.0.1:5591`，`is_profile_patched` 返回 `0`，二次补丁幂等 `PATCH_CHANGED=0`。
- **零重启热部署与恢复实测**：
  - 14/14 文件热部署后本地↔设备 SHA256 100% 一致，`/data/adb/modules/` 零 `.bak`、无 `update` 锁，`/data/tombstones/` 维持 `64`（`delta=0`）。
  - 使用 `cat .yaml.orig > config.yaml` 无损恢复受影响订阅（完整保留 `u0_a374:u0_a374`、`0600` 与原 SELinux 标签），重打 `v3.4.4` 补丁后 `sync_rules` 二次执行 `events delta=0`；`status` 显示 `version=v3.4.4`、`patched=yes`、`fallback=0`、`agh_port=1`、`vpn=1`；`doctor` 为 `9 ok / 2 warn / 0 fail`（`clash_patch=ok`；`agh_log_health=warn` 为切网期历史超时，`clash_reload=warn` 仅因磁盘 mtime 新于进程启动时间）。
  - 连通性复测：`127.0.0.1:7890`（`cp.cloudflare.com/generate_204`）与 `tun0`（`connectivitycheck.gstatic.com/generate_204`）双路均从修复前的 `502 Bad Gateway` / `Empty reply` 恢复为 **`HTTP/1.1 204 No Content`**。
