# RMG NetGuard v3.2.6 (vc44)

**发布日期**：2026-12-15  
**适用环境**：Samsung Galaxy S23 Ultra (`SM-S9180`, Android 16, KernelSU v3.3.1+ / 临时 Root) + AdGuardHome (`20261212` `aghctl`) + ClashMetaForAndroid (`2.11.33.Meta`)

## 核心变更

1. **禁止 `sniffer` 篡改 HTTP 直连 IP 目标（`override-destination: false`）**：
   - `patch_clash()` 在合成 `sniffer:` 与处理订阅已有 `sniffer:` 段时，统一将 `override-destination: true` 修正为 `override-destination: false`（仅用于域名分流识别、不篡改客户端原本的 IP 连接目标），同步在 `is_profile_patched()` 中加入检测。
   - 彻底消除 B 站等 App 对 80 端口做 IP 直连时被嗅探改写为 `httpdns.bilivideo.com` 进而触发 100+ 次 `dial tcp 0.0.0.0:80: connection refused` 的重传风暴。
2. **配套实机 AGH 对齐 Android 16 `netd` 3 秒超时红线**：
   - 实机 `AdGuardHome.yaml` 调整为纯无状态并行 UDP（`223.5.5.5`、`119.29.29.29`、`223.6.6.6`，备 `1.12.12.12`）与 `upstream_timeout: 1.2s`（最坏 `2.4s < netd 3.0s`），彻底消除 DoH 半开僵死（原占 AGH 报错 62%）与 `netd` 标 `BROKEN` 导致的京东等国内 App 间歇性联网失败。
