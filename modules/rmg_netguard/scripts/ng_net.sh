#!/system/bin/sh
# ng_net.sh — RMG NetGuard v3.5.1 策略路由/Socket清理/iptables旁路/传输层轻刷新/FCM自愈 (sourced by netguard.sh)

# 核心 1A：AGH 上游防倒灌策略路由（自建私有锚点 pref 24500 nop，位于 24000 (tun0) 之后、所有物理网卡默认路由之前；
# pref 17500 使用精确掩码 0x0/0x3ffff 仅匹配未绑定 netId 的 uid=0 套接字并跳转至 24500，绝不黑洞带 netId 的系统 5G/Wi-Fi DNS 探测；
# 因 24500 为私有锚点永不被 netd 删除，彻底根治离开 Wi-Fi 切纯 5G 后 goto 25000 变 [unresolved] 导致 AGH 倒灌 tun0 的断网问题；
# 只要 mode=auto 即保持内核常驻，彻底消除 AGH 刚启动瞬间源 IP 错绑 172.19.0.1 的竞态）
ip_is_iproute2() {
  case "$("$IP_BIN" -V 2>&1)" in
    *iproute2*) return 0 ;;
    *) return 1 ;;
  esac
}

ensure_agh_direct_route() {
  [ "$(mode_get)" = "auto" ] || return 0
  if ! ip_is_iproute2; then
    log_ev "ERR" "non-iproute2 ip binary ($IP_BIN); refusing to modify pref 17500/24500"
    return 1
  fi
  local c=0 err=""
  while "$IP_BIN" rule show 2>/dev/null | grep -q "^15900:"; do
    "$IP_BIN" rule del pref 15900 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 10 ] && break
  done
  while "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^15900:"; do
    "$IP_BIN" -6 rule del pref 15900 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 20 ] && break
  done

  if ! "$IP_BIN" rule show 2>/dev/null | grep -q "^24500:.*nop"; then
    if err=$("$IP_BIN" rule add pref 24500 nop 2>&1); then
      log_ev "RULE" "added ip rule pref 24500 (nop anchor, v4)"
    else
      log_ev "ERR" "add ip rule pref 24500 (v4) failed: $err"
    fi
  fi
  if ! "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^24500:.*nop"; then
    if err=$("$IP_BIN" -6 rule add pref 24500 nop 2>&1); then
      log_ev "RULE" "added ip6 rule pref 24500 (nop anchor, v6)"
    else
      log_ev "ERR" "add ip6 rule pref 24500 (v6) failed: $err"
    fi
  fi

  local r4 r6
  r4=$("$IP_BIN" rule show 2>/dev/null | grep "^17500:")
  if [ -n "$r4" ] && { ! echo "$r4" | grep -qE "fwmark (0x0|0)/0x3ffff.*goto 24500" || echo "$r4" | grep -q "unresolved"; }; then
    c=0
    while "$IP_BIN" rule show 2>/dev/null | grep -q "^17500:"; do
      "$IP_BIN" rule del pref 17500 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 10 ] && break
    done
    r4=""
  fi
  r6=$("$IP_BIN" -6 rule show 2>/dev/null | grep "^17500:")
  if [ -n "$r6" ] && { ! echo "$r6" | grep -qE "fwmark (0x0|0)/0x3ffff.*goto 24500" || echo "$r6" | grep -q "unresolved"; }; then
    c=0
    while "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^17500:"; do
      "$IP_BIN" -6 rule del pref 17500 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 10 ] && break
    done
    r6=""
  fi

  local changed=0
  if [ -z "$r4" ]; then
    if err=$("$IP_BIN" rule add pref 17500 from all fwmark 0x0/0x3ffff iif lo uidrange 0-0 goto 24500 2>&1); then
      changed=1
      log_ev "RULE" "added ip rule pref 17500 (fwmark 0x0/0x3ffff uid 0 -> goto 24500, v4)"
    else
      log_ev "ERR" "add ip rule pref 17500 (v4) failed: $err"
    fi
  fi
  if [ -z "$r6" ]; then
    if err=$("$IP_BIN" -6 rule add pref 17500 from all fwmark 0x0/0x3ffff iif lo uidrange 0-0 goto 24500 2>&1); then
      changed=1
      log_ev "RULE" "added ip6 rule pref 17500 (fwmark 0x0/0x3ffff uid 0 -> goto 24500, v6)"
    else
      log_ev "ERR" "add ip6 rule pref 17500 (v6) failed: $err"
    fi
  fi
  [ "$changed" = "1" ] && flush_stale_agh_tun_sockets
}

# 精准清理 AGH 在并发冷启动或多 VPN 切换窗口内错绑到 172.19.x / 198.18.x (tun0) 的旧 TCP 长连接（绝不误伤其他进程）
# 必须显式限定 -t -4/-6 -n：Android 内置 iproute2-ss171113 在缺省 -t 时会遍历 AF_UNIX 套接字并对 -K 触发空指针 SIGSEGV
LAST_FLUSH_KILLED=0
LAST_FLUSH_FAILED=0
flush_stale_agh_tun_sockets() {
  LAST_FLUSH_KILLED=0
  LAST_FLUSH_FAILED=0
  command -v ss >/dev/null 2>&1 || return 0
  local p pairs pair lip lport fam_flag out killed=0 failed=0
  p=$(agh_pid)
  [ "$p" != "0" ] || return 0
  pairs=$(ss -Htnp 2>/dev/null | grep "pid=${p}," | awk '$4 ~ /^((172\.19\.|198\.18\.)|\[?::ffff:(172\.19\.|198\.18\.))/ {print $4}')
  [ -n "$pairs" ] || return 0
  for pair in $pairs; do
    lport="${pair##*:}"
    lip="${pair%:*}"
    case "$lport" in ''|*[!0-9]*) continue ;; esac
    case "$lip" in
      172.19.*|198.18.*)
        fam_flag="-4"
        ;;
      \[::ffff:172.19.*\]|::ffff:172.19.*|\[::ffff:198.18.*\]|::ffff:198.18.*)
        lip="${lip#\[}"
        lip="${lip%\]}"
        lip="[$lip]"
        fam_flag="-6"
        ;;
      *)
        continue
        ;;
    esac
    out=$(ss -H -K -t "$fam_flag" -n src "$lip" sport = ":$lport" 2>/dev/null)
    if [ $? -eq 0 ]; then
      [ -n "$out" ] && killed=$(( killed + 1 ))
    else
      failed=$(( failed + 1 ))
    fi
  done
  LAST_FLUSH_KILLED="$killed"
  LAST_FLUSH_FAILED="$failed"
  if [ "$killed" -gt 0 ]; then
    log_ev "RULE" "flushed $killed stale AGH tun0 TCP socket(s) (PID $p)"
  elif [ "$failed" -gt 0 ]; then
    log_ev "WARN" "detected stale AGH tun0 TCP socket(s) (PID $p); ss -K -t failed"
  fi
}

clear_agh_direct_route() {
  local c=0
  for _pr in 15900 17500 24500; do
    while "$IP_BIN" rule show 2>/dev/null | grep -q "^${_pr}:"; do
      "$IP_BIN" rule del pref "$_pr" 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 15 ] && break
    done
    while "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^${_pr}:"; do
      "$IP_BIN" -6 rule del pref "$_pr" 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 30 ] && break
    done
  done
  [ "$c" -gt 0 ] && log_ev "RULE" "cleared ip rule pref 17500/24500 (count=$c)"
}

# 清理非 tun+ 的 extra_if -j RETURN 残留规则（传入 $1 时保留当前活跃的非 tun+ 接口）
clear_extra_if_bypass() {
  local keep="${1:-}" iface=""
  if iptables -w -t nat -L "$AGH_CHAIN" >/dev/null 2>&1; then
    for iface in $(iptables -w -t nat -S "$AGH_CHAIN" 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
      [ -n "$keep" ] && [ "$iface" = "$keep" ] && continue
      iptables -w -t nat -D "$AGH_CHAIN" -o "$iface" -j RETURN 2>/dev/null
    done
  fi
  if ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    for iface in $(ip6tables -w -t filter -S "$AGH_BLOCK6" 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
      [ -n "$keep" ] && [ "$iface" = "$keep" ] && continue
      ip6tables -w -t filter -D "$AGH_BLOCK6" -o "$iface" -j RETURN 2>/dev/null
    done
  fi
  if ip6tables -w -t nat -L "$AGH_CHAIN6" >/dev/null 2>&1; then
    for iface in $(ip6tables -w -t nat -S "$AGH_CHAIN6" 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
      [ -n "$keep" ] && [ "$iface" = "$keep" ] && continue
      ip6tables -w -t nat -D "$AGH_CHAIN6" -o "$iface" -j RETURN 2>/dev/null
    done
  fi
}

# 核心 1B：向 AGH 规则链顶部幂等注入 -o tun+ -j RETURN 及 CaptivePortal/NetworkStack 豁免
ensure_tun_bypass() {
  [ "$(mode_get)" = "auto" ] || return 0
  local uids uid
  uids=$(grep -E 'com\.google\.android\.captiveportallogin |com\.google\.android\.networkstack ' /data/system/packages.list 2>/dev/null | cut -d' ' -f2)
  [ -z "$uids" ] && uids="10173 1073"

  local extra_if=""
  if vpn_up; then
    case "$VPN_IF" in tun[0-9]*) ;; *) extra_if="$VPN_IF" ;; esac
  fi
  clear_extra_if_bypass "$extra_if"

  if iptables -w -t nat -L "$AGH_CHAIN" >/dev/null 2>&1; then
    if ! iptables -w -t nat -C "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null; then
      iptables -w -t nat -I "$AGH_CHAIN" 1 -o tun+ -j RETURN 2>/dev/null && \
        log_ev "RULE" "injected -o tun+ -j RETURN at top of $AGH_CHAIN"
    fi
    if [ -n "$extra_if" ]; then
      iptables -w -t nat -C "$AGH_CHAIN" -o "$extra_if" -j RETURN 2>/dev/null || \
        iptables -w -t nat -I "$AGH_CHAIN" 1 -o "$extra_if" -j RETURN 2>/dev/null
    fi
    for uid in $uids; do
      case "$uid" in ''|*[!0-9]*) continue ;; esac
      if ! iptables -w -t nat -C "$AGH_CHAIN" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null; then
        iptables -w -t nat -I "$AGH_CHAIN" 1 -m owner --uid-owner "$uid" -j RETURN 2>/dev/null && \
          log_ev "RULE" "injected NetCheck bypass (UID $uid) into $AGH_CHAIN"
      fi
    done
  fi

  if ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    if ! ip6tables -w -t filter -C "$AGH_BLOCK6" -o tun+ -j RETURN 2>/dev/null; then
      ip6tables -w -t filter -I "$AGH_BLOCK6" 1 -o tun+ -j RETURN 2>/dev/null && \
        log_ev "RULE" "injected -o tun+ -j RETURN at top of $AGH_BLOCK6"
    fi
    if [ -n "$extra_if" ]; then
      ip6tables -w -t filter -C "$AGH_BLOCK6" -o "$extra_if" -j RETURN 2>/dev/null || \
        ip6tables -w -t filter -I "$AGH_BLOCK6" 1 -o "$extra_if" -j RETURN 2>/dev/null
    fi
    for uid in $uids; do
      case "$uid" in ''|*[!0-9]*) continue ;; esac
      ip6tables -w -t filter -C "$AGH_BLOCK6" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null || \
        ip6tables -w -t filter -I "$AGH_BLOCK6" 1 -m owner --uid-owner "$uid" -j RETURN 2>/dev/null
    done
  fi

  if ip6tables -w -t nat -L "$AGH_CHAIN6" >/dev/null 2>&1; then
    ip6tables -w -t nat -C "$AGH_CHAIN6" -o tun+ -j RETURN 2>/dev/null || \
      ip6tables -w -t nat -I "$AGH_CHAIN6" 1 -o tun+ -j RETURN 2>/dev/null
    if [ -n "$extra_if" ]; then
      ip6tables -w -t nat -C "$AGH_CHAIN6" -o "$extra_if" -j RETURN 2>/dev/null || \
        ip6tables -w -t nat -I "$AGH_CHAIN6" 1 -o "$extra_if" -j RETURN 2>/dev/null
    fi
    for uid in $uids; do
      case "$uid" in ''|*[!0-9]*) continue ;; esac
      ip6tables -w -t nat -C "$AGH_CHAIN6" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null || \
        ip6tables -w -t nat -I "$AGH_CHAIN6" 1 -m owner --uid-owner "$uid" -j RETURN 2>/dev/null
    done
  fi
}

agh_ipt_enabled() {
  local v="true"
  if [ -r "$AGH_SETTINGS" ]; then
    v=$(grep '^enable_iptables=' "$AGH_SETTINGS" 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '"\r ')
  fi
  [ "${v:-true}" = "true" ]
}

agh_block_v6_enabled() {
  local v="true"
  if [ -r "$AGH_SETTINGS" ]; then
    v=$(grep '^block_ipv6_dns=' "$AGH_SETTINGS" 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '"\r ')
  fi
  [ "${v:-true}" = "true" ]
}

ensure_agh_attached() {
  agh_ipt_enabled || return 0
  if iptables -w -t nat -L "$AGH_CHAIN" >/dev/null 2>&1; then
    if ! iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null; then
      if iptables -w -t nat -I OUTPUT 1 -j "$AGH_CHAIN" 2>/dev/null; then
        log_ev "CTRL" "attached OUTPUT -> $AGH_CHAIN"
      fi
    fi
  fi
  if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    if ! ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; then
      if ip6tables -w -t filter -I OUTPUT 1 -j "$AGH_BLOCK6" 2>/dev/null; then
        log_ev "CTRL" "attached OUTPUT -> $AGH_BLOCK6"
      fi
    fi
  fi
  if ip6tables -w -t nat -L "$AGH_CHAIN6" >/dev/null 2>&1; then
    if ! ip6tables -w -t nat -C OUTPUT -j "$AGH_CHAIN6" 2>/dev/null; then
      ip6tables -w -t nat -I OUTPUT 1 -j "$AGH_CHAIN6" 2>/dev/null
    fi
  fi
  return 0
}

do_detach() {
  local c=0 c6=0
  while iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null; do
    iptables -w -t nat -D OUTPUT -j "$AGH_CHAIN" 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 10 ] && break
  done
  while ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; do
    ip6tables -w -t filter -D OUTPUT -j "$AGH_BLOCK6" 2>/dev/null || break
    c6=$(( c6 + 1 )); [ "$c6" -ge 10 ] && break
  done
  while ip6tables -w -t nat -C OUTPUT -j "$AGH_CHAIN6" 2>/dev/null; do
    ip6tables -w -t nat -D OUTPUT -j "$AGH_CHAIN6" 2>/dev/null || break
    c6=$(( c6 + 1 )); [ "$c6" -ge 20 ] && break
  done
  [ "$c" -ge 1 ] && log_ev "CTRL" "detached OUTPUT -> $AGH_CHAIN (removed=$c, v6=$c6)"
  echo "OK: detached ($c)"
}

do_detach_manual() {
  touch "$FLAG_MANUAL_DETACH" 2>/dev/null
  do_detach
}

do_attach() {
  local p
  p=$(agh_pid)
  if [ "$p" = "0" ] || ! agh_port_up; then
    echo "SKIP: AGH not ready"
    return 2
  fi
  rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null
  ensure_tun_bypass
  ensure_agh_direct_route
  ensure_agh_attached
  echo "OK: attached"
}

# 识别当前活动非 VPN 默认物理传输层（wifi | cellular | ethernet | none）
# 注：Active default network 对应的 NetworkAgentInfo 含 NOT_VPN，禁止用 !~ /VPN/ 过滤
net_active_transport() {
  local tr=""
  tr=$(dumpsys connectivity 2>/dev/null | tr -d '\r' | awk '
    /Active default network:/ { def=$NF; next }
    def != "" && $0 ~ ("NetworkAgentInfo\\{network\\{" def "\\}") {
      if ($0 ~ /Transports: WIFI/) { print "wifi"; exit }
      if ($0 ~ /Transports: CELLULAR/) { print "cellular"; exit }
      if ($0 ~ /Transports: ETHERNET/) { print "ethernet"; exit }
    }
  ')
  if [ -n "$tr" ]; then
    echo "$tr"
    return 0
  fi
  echo "none"
  return 1
}

# 双阶段零依赖实时 DNS 探活（彻底消除 AGH 12h 乐观缓存假阳性；busybox nslookup 不支持 -type=A）
# 返回码：0=双阶段均通；1=阶段①本地 AGH 不通；2=仅 HTTP 3000 活着；3=阶段①通但阶段②真实物理 UDP 53 不通（缓存假活）
net_live_dns_probe() {
  local target="${1:-$NS5591}" host="${2:-www.baidu.com}" bb="/data/adb/ksu/bin/busybox" out="" s1_ok=0
  if [ ! -x "$bb" ]; then
    bb=$(command -v busybox 2>/dev/null || echo "")
  fi
  if [ -n "$bb" ]; then
    out=$("$bb" timeout 3 "$bb" nslookup "$host" "$target" </dev/null 2>/dev/null 9>&-)
    if [ $? -eq 0 ] && echo "$out" | awk '/^Name:/{f=1} f && /^Address/{ok=1} END{exit !ok}'; then
      s1_ok=1
    fi
  elif command -v nslookup >/dev/null 2>&1; then
    out=$(nslookup "$host" "$target" </dev/null 2>/dev/null 9>&-)
    if [ $? -eq 0 ] && echo "$out" | awk '/^Name:/{f=1} f && /^Address/{ok=1} END{exit !ok}'; then
      s1_ok=1
    fi
  fi

  if [ "$s1_ok" = "1" ]; then
    # 阶段②：仅 auto 模式探 127.0.0.1:5591 且存在 busybox 时，以 uid=0,gid=3004 直测物理链路 UDP 53（绕过 AGH 缓存与 tun0）
    if [ "$(mode_get)" = "auto" ] && [ "$target" = "$NS5591" ] && [ -n "$bb" ]; then
      local up_ip="" up_out="" s2_ok=0
      for up_ip in 223.5.5.5 119.29.29.29 223.6.6.6; do
        up_out=$("$bb" setuidgid 0:3004 "$bb" timeout 3 "$bb" nslookup "$host" "$up_ip" </dev/null 2>/dev/null 9>&-)
        if [ $? -eq 0 ] && echo "$up_out" | awk '/^Name:/{f=1} f && /^Address/{ok=1} END{exit !ok}'; then
          s2_ok=1
          break
        fi
      done
      [ "$s2_ok" = "1" ] && return 0 || return 3
    fi
    return 0
  fi

  if command -v curl >/dev/null 2>&1; then
    local code=""
    code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 "http://127.0.0.1:3000/control/status" </dev/null 2>/dev/null 9>&-)
    if [ "$code" = "200" ] || [ "$code" = "401" ]; then
      # 仅 HTTP 管理口活着不算 DNS 上游通，返回非零以便继续判断
      return 2
    fi
  fi
  return 1
}

# 精准轻刷新单一物理传输层（绝不触发飞行模式、绝不碰健康链路）
# 参数：$1 = auto | wifi | cellular
LAST_BOUNCE_TR=""
net_bounce_transport() {
  local req="${1:-auto}" tr="" i=0 ok=0
  LAST_BOUNCE_TR=""
  if [ "$req" = "auto" ]; then
    tr=$(net_active_transport)
    if [ "$tr" = "none" ]; then
      if [ "$(settings get global mobile_data 2>/dev/null | tr -d '\r')" = "1" ]; then
        tr="cellular"
      elif [ "$(settings get global wifi_on 2>/dev/null | tr -d '\r')" = "1" ]; then
        tr="wifi"
      fi
    fi
  else
    tr="$req"
  fi
  case "$tr" in
    wifi)
      LAST_BOUNCE_TR="wifi"
      cmd wifi set-wifi-enabled disabled </dev/null >/dev/null 2>&1 9>&- || return 1
      sleep 2
      cmd wifi set-wifi-enabled enabled </dev/null >/dev/null 2>&1 9>&- || return 1
      ;;
    cellular)
      LAST_BOUNCE_TR="cellular"
      svc data disable </dev/null >/dev/null 2>&1 9>&- || return 1
      sleep 2
      svc data enable </dev/null >/dev/null 2>&1 9>&- || return 1
      ;;
    *)
      return 2
      ;;
  esac
  # 等待最多 12s 目标物理传输层恢复（防止双开时切到另一健康链路误判恢复）
  while [ "$i" -lt 12 ]; do
    sleep 1
    local cur=""
    cur=$(net_active_transport)
    if [ "$cur" = "$tr" ]; then
      ok=1
      break
    fi
    i=$(( i + 1 ))
  done
  if [ "$(mode_get)" = "auto" ]; then
    ensure_agh_direct_route
    if [ "$(agh_pid)" != "0" ] && agh_port_up; then
      ensure_tun_bypass
      [ ! -f "$FLAG_MANUAL_DETACH" ] && ensure_agh_attached
    fi
  fi
  log_ev "REPAIR" "bounced transport=$tr recovered=$ok (wait=${i}s)"
  [ "$ok" = "1" ] && return 0 || return 1
}

# 检测 FCM 是否在默认网络为 Wi-Fi 时滞留蜂窝 Cell(0)
fcm_is_stuck_on_cell() {
  [ "$(net_active_transport)" = "wifi" ] || return 1
  dumpsys activity service com.google.android.gms/.gcm.GcmService 2>/dev/null | tr -d '\r' | awk '
    /Is client connected:[[:space:]]*true/ { conn=1 }
    /Network Status:/ { in_ns=1; next }
    in_ns && /^[[:space:]]*Preferred:.*WiFi\(/ { pref_wifi=1 }
    in_ns && /^[[:space:]]*In-use by client:.*Cell\(/ { inuse_cell=1 }
    in_ns && /^[[:space:]]*$/ { in_ns=0 }
    END { exit !(conn && pref_wifi && inuse_cell) }
  '
}

# 预检当前 Wi-Fi 物理出口（绕过 tun0）是否能解析并直连 mtalk.google.com:5228
fcm_wifi_5228_reachable() {
  local bb="/data/adb/ksu/bin/busybox" ips="" out="" ip="" found="" up_ip=""
  if [ ! -x "$bb" ]; then
    bb=$(command -v busybox 2>/dev/null || echo "")
  fi
  [ -n "$bb" ] || return 1

  if [ "$(agh_pid)" != "0" ] && agh_port_up; then
    out=$("$bb" timeout 3 "$bb" nslookup mtalk.google.com "$NS5591" </dev/null 2>/dev/null 9>&-)
    if [ $? -eq 0 ]; then
      found=$(echo "$out" | awk '/^Name:/{f=1; next} f && /^Address/{for(i=2;i<=NF;i++){if($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || ($i ~ /:/ && $i !~ /:$/ && $i ~ /^[0-9a-fA-F:]+$/)){print $i; break}}}')
      [ -n "$found" ] && ips="$ips $found"
    fi
  fi

  if [ "$(mode_get)" = "auto" ]; then
    for up_ip in 223.5.5.5 119.29.29.29; do
      out=$("$bb" setuidgid 0:3004 "$bb" timeout 3 "$bb" nslookup mtalk.google.com "$up_ip" </dev/null 2>/dev/null 9>&-)
      if [ $? -eq 0 ]; then
        found=$(echo "$out" | awk '/^Name:/{f=1; next} f && /^Address/{for(i=2;i<=NF;i++){if($i ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ || ($i ~ /:/ && $i !~ /:$/ && $i ~ /^[0-9a-fA-F:]+$/)){print $i; break}}}')
        [ -n "$found" ] && ips="$ips $found"
      fi
    done
  fi

  ips=$(printf '%s\n' $ips | awk 'NF && !seen[$0]++')
  [ -n "$ips" ] || return 1

  for ip in $ips; do
    if [ "$(mode_get)" = "auto" ]; then
      "$bb" setuidgid 0:3004 "$bb" nc -z -w 3 "$ip" 5228 </dev/null >/dev/null 2>&1 9>&- && return 0
    else
      "$bb" nc -z -w 3 "$ip" 5228 </dev/null >/dev/null 2>&1 9>&- && return 0
    fi
  done
  return 1
}

# FCM IPv6 越界规则精准清理 + 滞留蜂窝带预检安全迁回 Wi-Fi + 安全唤醒广播
LAST_FCM_DEL=0
LAST_FCM_WOKE=0
LAST_FCM_CONNECTED=0
LAST_FCM_MIGRATED=0
LAST_FCM_SKIP_UNREACH=0
fcm_repair_ip6_and_wake() {
  LAST_FCM_DEL=0
  LAST_FCM_WOKE=0
  LAST_FCM_CONNECTED=0
  LAST_FCM_MIGRATED=0
  LAST_FCM_SKIP_UNREACH=0
  local before_cnt=0 remain=0 rule=""
  if ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    before_cnt=$(ip6tables -w -t filter -S "$AGH_BLOCK6" 2>/dev/null | awk '
      /^-A / && /-j (REJECT|DROP)/ && !/--dport 53([[:space:]]|$)/ { c++ }
      END { print c+0 }
    ')
    if [ "${before_cnt:-0}" -gt 0 ]; then
      ip6tables -w -t filter -S "$AGH_BLOCK6" 2>/dev/null | awk '
        /^-A / && /-j (REJECT|DROP)/ && !/--dport 53([[:space:]]|$)/ {
          sub(/^-A /, "")
          print $0
        }
      ' | while IFS= read -r rule; do
        [ -n "$rule" ] || continue
        # shellcheck disable=SC2086
        if ip6tables -w -t filter -D $rule 2>/dev/null; then
          log_ev "REPAIR" "deleted unsafe ip6tables rule: $rule"
        fi
      done
      remain=$(ip6tables -w -t filter -S "$AGH_BLOCK6" 2>/dev/null | awk '
        /^-A / && /-j (REJECT|DROP)/ && !/--dport 53([[:space:]]|$)/ { c++ }
        END { print c+0 }
      ')
      if [ "${remain:-0}" -eq 0 ]; then
        LAST_FCM_DEL=1
      fi
    fi
  fi

  local sock=""
  sock=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $5; exit }')
  if [ -n "$sock" ]; then
    if ! fcm_is_stuck_on_cell; then
      LAST_FCM_CONNECTED=1
      return 0
    fi
    if ! fcm_wifi_5228_reachable; then
      LAST_FCM_SKIP_UNREACH=1
      LAST_FCM_CONNECTED=1
      log_ev "WARN" "FCM stuck on cellular, but Wi-Fi cannot reach mtalk.google.com:5228; keeping cellular socket"
      return 0
    fi
    local wlan_ips="" pairs="" pair="" lport="" lip="" raw_ip="" fam_flag="" src_expr="" is_wlan=0 wip=""
    wlan_ips=$(ip -o addr show dev wlan0 2>/dev/null | awk '{sub(/\/.*/, "", $4); print $4}')
    if command -v ss >/dev/null 2>&1; then
      pairs=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $4 }')
      for pair in $pairs; do
        lport="${pair##*:}"
        lip="${pair%:*}"
        case "$lport" in ''|*[!0-9]*) continue ;; esac
        raw_ip="${lip#\[}"
        raw_ip="${raw_ip%\]}"
        raw_ip="${raw_ip#::ffff:}"
        is_wlan=0
        for wip in $wlan_ips; do
          if [ "$raw_ip" = "$wip" ]; then
            is_wlan=1
            break
          fi
        done
        [ "$is_wlan" = "1" ] && continue
        case "$lip" in
          *.*.*.*)
            case "$lip" in
              *:*) raw_lip="${lip#\[}"; raw_lip="${raw_lip%\]}"; src_expr="[$raw_lip]"; fam_flag="-6" ;;
              *) src_expr="$lip"; fam_flag="-4" ;;
            esac
            ;;
          *:*)
            raw_lip="${lip#\[}"; raw_lip="${raw_lip%\]}"; src_expr="[$raw_lip]"; fam_flag="-6"
            ;;
          *) continue ;;
        esac
        ss -H -K -t "$fam_flag" -n src "$src_expr" sport = ":$lport" </dev/null >/dev/null 2>&1 9>&-
      done
    fi
    am broadcast -p com.google.android.gms -a com.google.android.intent.action.MCS_HEARTBEAT </dev/null >/dev/null 2>&1 9>&-
    am broadcast -p com.google.android.gms -a com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW </dev/null >/dev/null 2>&1 9>&-
    sleep 1
    am broadcast -p com.google.android.gms -a com.google.android.intent.action.MCS_HEARTBEAT </dev/null >/dev/null 2>&1 9>&-
    am broadcast -p com.google.android.gms -a com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW </dev/null >/dev/null 2>&1 9>&-
    local mi=0
    while [ "$mi" -lt 15 ]; do
      sleep 1
      sock=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $5; exit }')
      if [ -n "$sock" ] && ! fcm_is_stuck_on_cell; then
        LAST_FCM_MIGRATED=1
        LAST_FCM_CONNECTED=1
        log_ev "REPAIR" "FCM migrated from cellular to Wi-Fi ($sock)"
        return 0
      fi
      mi=$(( mi + 1 ))
    done
    LAST_FCM_WOKE=1
    sock=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $5; exit }')
    if [ -n "$sock" ]; then
      LAST_FCM_CONNECTED=1
    else
      LAST_FCM_CONNECTED=0
    fi
    log_ev "REPAIR" "FCM cellular->Wi-Fi wake attempted (connected=$LAST_FCM_CONNECTED, sock=${sock:-none})"
    return 0
  fi

  # 若当前无网络则不发空广播
  if [ "$(net_active_transport)" = "none" ]; then
    return 1
  fi

  # 清理可能处于半开/僵死态的 gms 5228..5230 socket（严格限定 -H -K -t -4/-6 -n）
  if command -v ss >/dev/null 2>&1; then
    local pairs pair lip lport fam_flag
    pairs=$(ss -H -n -t -p 2>/dev/null | awk '$1!="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $4 }')
    for pair in $pairs; do
      lport="${pair##*:}"
      lip="${pair%:*}"
      case "$lport" in ''|*[!0-9]*) continue ;; esac
      case "$lip" in
        *.*.*.*)
          case "$lip" in
            *:* ) lip="${lip#\[}"; lip="${lip%\]}"; lip="[$lip]"; fam_flag="-6" ;;
            * ) fam_flag="-4" ;;
          esac
          ;;
        *:*)
          lip="${lip#\[}"; lip="${lip%\]}"; lip="[$lip]"; fam_flag="-6"
          ;;
        *) continue ;;
      esac
      ss -H -K -t "$fam_flag" -n src "$lip" sport = ":$lport" </dev/null >/dev/null 2>&1 9>&-
    done
  fi

  am broadcast -p com.google.android.gms -a com.google.android.intent.action.MCS_HEARTBEAT </dev/null >/dev/null 2>&1 9>&-
  am broadcast -p com.google.android.gms -a com.google.android.gms.gcm.ACTION_HEARTBEAT_NOW </dev/null >/dev/null 2>&1 9>&-
  LAST_FCM_WOKE=1
  local wi=0
  while [ "$wi" -lt 6 ]; do
    sleep 0.5 2>/dev/null || sleep 1
    sock=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $5; exit }')
    if [ -n "$sock" ]; then
      LAST_FCM_CONNECTED=1
      log_ev "REPAIR" "FCM reconnected after wake broadcast ($sock)"
      return 0
    fi
    wi=$(( wi + 1 ))
  done
  return 0
}

(return 0 2>/dev/null) || { echo "ng_net.sh must be sourced by netguard.sh"; exit 1; }
