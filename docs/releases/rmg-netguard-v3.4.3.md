# RMG NetGuard v3.4.3 (vc51)

发布日期：2026-12-25

## 白话速览（你实际会感受到的变化）
- **彻底堵住 Clash 订阅规则绕过 AdGuardHome 的后门**：之前部分订阅里把 `cn` / `apple-cn` / `microsoft@cn` / `steam@cn` 等国内分流域名直接指给了 `doh.pub`、`dns.alidns.com` 或裸 IP:端口，导致 `afp.alicdn.com` 这类广告域名绕开 AGH 直接放行（返回真实 IP `61.170.81.59`）。现在不管订阅怎么写（多行或单行），一律统一收口回 AGH 裁决，广告直接拦成 `0.0.0.0`，`rcode://success` 和防止节点解析死锁的 `proxy-server-nameserver` 原样保留。
- **联通 5G 下不再无谓超时刷屏，省电又干净**：真机实测 `1.12.12.12:53` 在联通 5G 下会持续 UDP 超时（56/56 条超时全指向它），`119.29.29.29:53` 也会偶发 TCP 超时。现在极速纯 UDP 默认改为阿里双主 **`223.5.5.5` + `223.6.6.6`**（2 主并行，少发 33% 废包）+ 备用 `119.29.29.29`，实测连续解析 **零错误、零超时**。
- **「体检」终于不再拿着几个小时前的漫游旧账一直报黄牌**：`agh_log_health` 改成只看最近 **30 分钟**，并区分「TUN 倒灌 / 持续多分钟超时 / 切网瞬时尖峰 / 历史过期」，日常不会再被早先一次 Wi-Fi 漫游永久挂 `warn`。
- **不再漏报“Clash 还没重载新补丁”**：修复了 `clash_is_stale` 用错文件时间戳导致几乎永远检测不到配置过期的老问题，现在能精准算出运行中 Clash 进程的真实启动时间；磁盘补丁新于进程时，`doctor` 会诚实提醒你关开一次 Clash。
- **更稳、更抗并发、更少暗坑**：修复了 AGH 启停事件被防抖吞掉、离线切订阅卡在死 `5591`、无 `flock` 环境下锁被击穿、开机脚本同步阻塞/1.5s 强杀写盘、非空内联 `user_rules` 破坏 YAML、WebUI 白名单重复绑定与转义缺失、以及 `fcm_audit` 误查本地端口等一系列隐患。

## 技术细节与修复清单

### 1. Clash 联动与防绕过（`scripts/ng_clash.sh` / `scripts/on_clash.sh`）
- **`nameserver-policy` 全量收口**：新增 `find_kv_colon` / `rewrite_inline_list` / `rewrite_nsp_kv_line` / `rewrite_nsp_flow_line` 解析器，覆盖块式多行与行内流式 `{...}`，凡非 `rcode://...` 的上游值（DoH/DoT/DoQ/UDP/TCP/裸 IP:port，含 `:853`/`#PROXY` 参数）一律改写为 `$ns` 并同键去重；严格保留 `rcode://success` 与 `proxy-server-nameserver`。
- **`clash_is_stale()` 真实进程启动时间**：弃用 `stat -c %Y /proc/$pid`（在 Android `/proc` 下返回当前时间导致永久漏报），改为读取 `/proc/stat` `btime` + `/proc/$pid/stat`（先剔除最后一个 `)` 之前内容防 `comm` 含空格/括号，再取第 20 字段即原始 `starttime`）按 `btime + starttime / 100` 计算真实启动 epoch。
- **`is_profile_patched()` 分段精确校验与 `override.json` 防假阳性**：按 YAML 段作用域校验 `dns.nameserver`、`dns.fallback`、`dns.nameserver-policy`、`dns.fake-ip-filter`（含 AGH rewrites）、`sniffer` 与 `rules`；`override.json` 校验精确匹配 `"nameserver":["${exp_ns}"`，且离线态显式拒绝 `$NS5591` 残留。
- **离线熔断漂移修复（`sync_all` & `do_repair`）**：`port_ok=0` 且 `active_profile` 存在时，只要 `[ ! -f "$FLAG_FB" ] || ! is_profile_patched "223.5.5.5"` 即重新补丁为 `223.5.5.5` 并置位 `$FLAG_FB`，消除离线切订阅滞留死 `5591` 的死角；`mode=observe` 不再改写 Clash 配置。
- **监听与抑制优化**：`ensure_listeners()` 改用 `cmdline_has` 并在重拉前 `kill_verified_ng`（保留 `9>&-`）；`on_clash.sh` `.patch_ts` 自触发抑制窗口改为 `<epoch> <uuid>`，仅抑制同订阅写入，不吞掉 `service.xml` 切换事件；`agh_rewrite_domains()` 改缩进深度判定（移除 `{0,2}`）；`do_stop()` 复用 `clear_extra_if_bypass` 清理非 `tun+` 规则。

### 2. AGH 上游、YAML 安全与 11 项体检（`scripts/ng_agh_diag.sh` / `webroot/index.html`）
- **纯 UDP 上游调优（实机抽检闭环）**：`agh_yaml_repair()` 主上游收敛为 **`223.5.5.5` + `223.6.6.6`**（2 主并行，规避联通 5G 下 `1.12.12.12:53` 持续丢包超时与 `119.29.29.29:53` 偶发 TCP 超时），备用 **`119.29.29.29`**；`fastest_timeout` 随档位联动（`fast=1s` / `relaxed=1.5s`）。
- **YAML 损坏根治**：修复 `dns_ind` 被 4 空格嵌套子键污染问题（仅首次捕获）；支持展开非空内联 `user_rules: [...]` 为块列表并清理空 `""`/`''` 项；`do_wl_add()` 仅增补白名单与清理空项，不盲目覆写用户合法的纯 UDP 上游。
- **`agh_log_audit()` 30 分钟时间窗去噪**：纯 awk 整数日期转换（无 `date -d` 依赖），仅统计近 30 分钟错误，精准区分 TUN 倒灌 / 持续多分钟活跃超时（`>=3min` 或 `>=20s`）/ 瞬时尖峰 / 历史过期超时。
- **`do_wl_list()` / `fcm_audit()` / `netd_audit()` / `do_integ_off()` / `do_doctor()` 加固**：
  - `do_wl_list()` 改用 `match()` 精确切片并去行尾 `#` 注释，消除同行多 `@@||` 贪婪截断；
  - `fcm_audit()` 改用 `ss -H -n -t -p` 并匹配对端列 `$5`（修复此前误查本地列 `$4` 导致 `5228` 永不命中），准确区分 IPv4 映射 `[::ffff:...]` 与纯 IPv6；
  - `netd_audit()` 增补低分 DNS 节点（`score < 70`）`warn`；`do_integ_off()` 遍历 `$BKDIR/*.yaml.orig` 全量还原并独立还原 `override.json.orig`；
  - `do_doctor()` 增补 `ip6tables ADGUARD_BLOCK_DNS` 内部 `-o tun+`/`NetCheck` 校验及离线残留检测，`observe` 模式标为 `skip`；`agh_restart_safe()` 容忍已停状态，释放 PID 后再启；
  - 全量 JSON 输出接入 `_json_esc()`，读 `module.prop` 去 `\r`。
- **WebUI (`webroot/index.html`)**：`esc()` 补单引号转义 `&#39;`，白名单删除按钮改用 `data-domain` + `#wl_list` 唯一一处事件委托，移除未使用的 `#top_tag`。

### 3. 核心库、锁、防抖与生命周期（`ng_core.sh` / `ng_net.sh` / `netguard.sh` / `on_agh.sh` / `service.sh` / `action.sh` / `uninstall.sh` / `hotinstall.sh` / `customize.sh`）
- **公共契约**：`ng_core.sh` 新增 `_json_esc()`（兼容 Android `bwk awk 20240728` 反斜杠二次反转义）与 `cmdline_has()`（`tr '\0' '\n' | grep -Fq --`）；全模块 `/proc/$p/cmdline` 检测统一消除 NUL 截断风险。
- **`with_lock()` 修复**：将 `rmdir "$LOCK_DIR"` 移入 `flock` 分支内，消除无 `flock` 回退路径击穿互斥锁；锁等待上限提升至 `>=20s`；`netguard.sh` 中 `mode_auto` / `mode_obs` 纳入 `with_lock`。
- **`on_agh.sh` 尾缘防抖**：`history.log` 移除前缘 `<2s` 早退，改为写唯一 token 到 `$RUN/.agh_hist_tok` + `sleep 1` 尾缘防抖，避免 `tool.sh` `stop; sleep 1; start` 吞掉 `start` 事件；`wait_agh_ready()` 在 `enable_iptables=false` 时跳过 iptables 链等待。
- **`service.sh` 异步解耦**：严守 `disable`/`remove` 门禁，移除 `1.5s` `SIGKILL` 强杀正在写 YAML 的旧 `netguard.sh`，将 `sync_rules` 与重试全量改为 `nohup /system/bin/sh -c ... </dev/null >/dev/null 2>&1 &` 异步解耦（无后台化 shell 函数），移除死函数 `_ng_has_proc()`。
- **可移植性与清理**：全部入口脚本 `MODDIR` 经 `CDPATH= cd -- && pwd` 规范化绝对路径；`ng_net.sh` 新增 `clear_extra_if_bypass()` 并与 `uninstall.sh` 共同补齐非 `tun+` 规则清理；清理冗余变量 `attached`/`RUN`；严守 `ss -H -K -t "$fam_flag" -n` 与 `9>&-` 红线。
- **版本号统一**：全模块 14 文件统一升至 `v3.4.3 (vc51)`。

## 实机与离线验证（SM-S9180 / `R5CW21C5WHB` / KernelSU v3.3.2）
- **离线门禁**：14/14 文件纯 LF、全 12 个 `.sh` 通过 `sh -n`、无 GNU awk 专属函数、无 `grep -P`、内联 JS 通过 `node` 语法校验；6 个真实订阅 + 合成边界样本（`tls://1.1.1.1:853`、`#PROXY`、混合内联列表）全部通过 `patch_clash` + 幂等二跑 `p2=0` + PyYAML `safe_load` + 离线 `223.5.5.5` 回退断言。
- **真机热部署（零重启 / 零软重启）**：14/14 文件本地↔设备 SHA256 100% 一致，权限（`0755`/`0644`）与 `u:object_r:system_file:s0` 完好，`/data/adb/modules/` 零 `.bak`、无 `update` 锁。
- **AGH 去重与零超时验证**：移除重复 `AWAvenue` 订阅 `id: 1732747955`（保留官方 `1795758468`）；主上游改为阿里双主 `223.5.5.5` + `223.6.6.6`（备 `119.29.29.29`）后连续解析 7 域名全部瞬时返回且 `bin.log` 保持 `27 -> 27`（零 error、零超时）。
- **状态、体检与双端 DNS 矩阵**：
  - `status` / `doctor` / `wl_list` 全部通过 `json.loads()`；`doctor` 为 **`10 ok / 1 warn / 0 fail`**（唯一提醒为真实 `clash_reload`，提示手动关开一次 Clash 彻底对齐内存态）；
  - `fcm_health`: `ok`（GMS IPv6 `[2404:6800:4008:c13::bc]:5228` 直连）；`agh_log_health`: `ok`（近 30m 零超时、无 TUN 倒灌）；
  - 双 `inotifyd` 单实例在线（`on_agh.sh` / `on_clash.sh`），`/data/tombstones/` 维持 `64`（**`delta=0`**）；
  - `afp.alicdn.com` 双端均返回 **`0.0.0.0`**（不再穿透为 `61.170.81.59`），9/9 广告域名全拦，`cmb-oa.wifi.com` 为 **`2.2.2.1`**，`log.cmbchina.com` 为 **`210.22.252.53`**，`www.google.com` / `www.youtube.com` 保持 `198.18.x.x`。
