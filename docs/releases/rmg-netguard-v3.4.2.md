# RMG NetGuard v3.4.2 (vc50)

发布日期：2026-12-24

## 白话速览（你实际会感受到的变化）
- **开着 Clash 时，Chrome 和各类网站里的广告终于能正常被 AGH 拦住了**：以前像 `appinn` 这类中文站挂的 Google AdSense / DoubleClick 广告、甚至阿里妈妈 `tanx.com` / `mmstat.com`、Outbrain、Criteo 等国内外广告，会直接绕过 AdGuardHome 被 Clash 当成“fake-ip”走代理拉回来；现在全部交回 AGH 裁决，**命中广告规则秒变 `0.0.0.0` 直接拦掉，正常外网依然保持 `fake-ip` 秒连无污染**。
- **你在 AGH 里配的内网/认证重写域名不再被 Clash 架空**：比如招行企业 Wi-Fi 的 `cmb-oa.wifi.com -> 2.2.2.1`，以前只要经过 Chrome 或走 `tun0` 的组件就会拿到 fake-ip 被送去香港代理导致打不开；现在会自动识别 AGH `rewrites` 域名并走本地直连。
- **尊重 AGH 白名单，不误拦正常跳转**：像 AGH 自带放行的 `www.googleadservices.com` 和 `pagead.l.doubleclick.net` 以及你在 WebUI 手动加白的域名（如本次配合排查招行「招呼」加白的 `log.cmbchina.com`）都会正常放行，绝不会一刀切误杀。

## 技术细节与修复清单
- **根治 Clash `fake-ip` 穿透 AGH 广告拦截（[ng_clash.sh](../../modules/rmg_netguard/scripts/ng_clash.sh)）**：
  - 新增 `clash_has_geosite_ads()`：动态检测 Clash `geosite.dat` 存在 `CATEGORY-ADS-ALL` 时，自动向 `fake-ip-filter` 注入 `geosite:category-ads-all`（防未来精简版 `geosite.dat` 导致启动报错）。
  - 补充实测漏出 `geosite:cn` 与 `2026-08-22` 版 `geosite:category-ads-all` 的 18 个高频纯广告/追踪联盟根域（`+.tanx.com`、`+.mmstat.com`、`+.outbrain.com`、`+.criteo.com`、`+.criteo.net`、`+.pubmatic.com`、`+.rubiconproject.com`、`+.openx.net`、`+.adnxs.com`、`+.casalemedia.com`、`+.bidswitch.net`、`+.smartadserver.com`、`+.adsrvr.org`、`+.moatads.com`、`+.adsafeprotected.com`、`+.scorecardresearch.com`、`+.quantserve.com`、`+.amazon-adsystem.com`），均加入 `fake-ip-filter` 交由 AGH 裁决（不硬编码 `REJECT`）。
- **根治 AGH `rewrites` 自定义域名被 `fake-ip` 架空与代理劫持**：
  - 新增 `agh_rewrite_domains()`：从 `AdGuardHome.yaml` `filtering.rewrites` 安全提取已启用的合法域名（如 `cmb-oa.wifi.com`），自动注入 `fake-ip-filter` 并在 `rules:` 顶部生成 `DOMAIN,<domain>,DIRECT`。
- **修复 `rules:` 兜底规则位置与缺少 `,no-resolve` 的隐患**：
  - 将 `IP-CIDR,0.0.0.0/32,REJECT,no-resolve` 与 `IP-CIDR6,::/128,REJECT,no-resolve` 上移至 `rules:` 顶部并显式补齐 `,no-resolve`（杜绝前置 `RULE-SET` 放行 fake-ip 广告及未命中域名触发多余同步 DNS 解析）；使用独立 `# rmg_netguard_blk_start` / `# rmg_netguard_blk_end` 边界标记，幂等重写且兼容历史单行注释不吞噬 `GEOIP`/`MATCH`。
- **体检与版本同步**：
  - `is_profile_patched()` 同步校验 `geosite:category-ads-all`、18 个高频广告根域、`0.0.0.0/32` / `::/128` `no-resolve` 与 AGH `rewrites` 直连规则；更新 `ng_agh_diag.sh` 体检文案。
  - 全模块版本号统一升级至 `v3.4.2 (vc50)`（`module.prop`、`action.sh`、`customize.sh`、`webroot/index.html`、`scripts/netguard.sh`、`ng_core.sh`、`ng_net.sh`、`ng_clash.sh`、`ng_agh_diag.sh`）。

## 实机与离线验证（SM-S9180 / `S9180ZHS8FZG1` / KernelSU v3.3.2）
- 离线校验：9 个变更文件纯 LF、`sh -n` 全过、`patch_clash()` 真机配置副本 dry-run `diff` 精准且二次执行幂等 `PATCH_CHANGED=0`。
- 真机热部署（零重启）：`status` 返回 `v3.4.2`，`doctor` 返回 **`10 ok / 1 warn / 0 fail`**（唯一 `warn` 为 `clash_reload` 进程 mtime 提示，实测 `PROFILE_CHANGED` 已热生效），`agh_log_health` 为 `ok`（0 超时、无 TUN 倒灌），`fcm_health` 为 `ok`（GMS IPv6 直连 `5228`），`/data/tombstones/` 维持 `64`（0 新增），权限与 SELinux 上下文完好。
- **25/25 实机 `172.19.0.2:53` DNS 验收全过**：
  - 17 个广告/追踪域名全部返回 **`0.0.0.0`**（含原穿透的 `pagead2.googlesyndication.com`、`pubads.g.doubleclick.net`、`static.doubleclick.net`、`cm.g.doubleclick.net`、`securepubads.g.doubleclick.net`、`googleads.g.doubleclick.net`、`tpc.googlesyndication.com`、`app-measurement.com`、`df.tanx.com`、`mmstat.com`、`outbrain.com`、`criteo.com`、`taboola.com`、`adservice.google.com`、`afp.alicdn.com`、`xs.gdt.qq.com`、`hm.baidu.com`）；
  - `cmb-oa.wifi.com` 返回 **`2.2.2.1`**（不再是 `198.18.0.101`，且顶部 `DIRECT`）；
  - `log.cmbchina.com`（已通过 `wl_add` 加入 AGH 白名单）返回 **`210.22.252.53`**；
  - `www.googleadservices.com` / `pagead.l.doubleclick.net` 尊重 AGH 自带白名单正常解析；
  - `www.appinn.com` / `cmp.zh.cmbchina.com` 返回真实国内 IP；`www.google.com` / `www.youtube.com` 保持 `198.18.x.x` fake-ip。

> 另注：排查期间确认 `AdGuardHome` 重复订阅了两份 `AWAvenue` 过滤列表（ID `1732747955` 与 `1795758468`），建议在 AGH 后台手动保留一份即可；「招呼」主进程（UID `10799`）已在 Clash `DenySelected` 中排除 `tun0`，若加白 `log.cmbchina.com` 后仍有个别页面异常，需关注是否为 App 内拉起 Chrome 或自身检测到 `tun0` 触发的风控。
