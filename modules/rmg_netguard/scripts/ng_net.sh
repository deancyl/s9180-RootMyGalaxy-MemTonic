#!/system/bin/sh
# ng_net.sh — RMG NetGuard v3.4.4 策略路由/Socket清理/iptables旁路与挂载 (sourced by netguard.sh)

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

(return 0 2>/dev/null) || { echo "ng_net.sh must be sourced by netguard.sh"; exit 1; }
