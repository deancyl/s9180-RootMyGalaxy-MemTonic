#!/system/bin/sh
# RMG NetGuard v3.2.6 — Kernel-Native -o tun+ Bypass, Persistent pref 17500->24500 nop Anchor & Clash Integration
# 0 permanent shell daemons, 0 curl, 0 UDP probes, 0 SIGHUP, 0 AGH config edits.
unset ASH_STANDALONE
if [ -z "${_RMG_MKSH:-}" ] && [ -x /system/bin/sh ]; then
  export _RMG_MKSH=1
  exec /system/bin/sh "$0" "$@"
fi
case ":$PATH:" in
  *:/data/adb/ksu/bin:*) ;;
  *) [ -d /data/adb/ksu/bin ] && export PATH="$PATH:/data/adb/ksu/bin" ;;
esac

IP_BIN="/system/bin/ip"
[ -x "$IP_BIN" ] || IP_BIN="ip"

MODDIR="${0%/*}"
case "$MODDIR" in */scripts) MODDIR="${MODDIR%/scripts}" ;; *) MODDIR="/data/adb/modules/rmg_netguard" ;; esac

RUN="$MODDIR/run"
BKDIR="$RUN/backups"
MODE_FILE="$RUN/mode"          # auto | observe
INTEG_FILE="$RUN/integration"  # on | off
LOG_FILE="$RUN/events.log"
FLAG_FB="$RUN/fallback"
LOCK_FILE="$RUN/.lock.fd"
LOCK_DIR="$RUN/.lock"

AGH_PID_FILE="/data/adb/agh/agh.pid"
AGH_PID_FILE_LEGACY="/data/adb/agh/bin/agh.pid"
AGH_CHAIN="ADGUARD_REDIRECT_DNS"
AGH_CHAIN6="ADGUARD_REDIRECT_DNS6"
AGH_BLOCK6="ADGUARD_BLOCK_DNS"
META_PKG="com.github.metacubex.clash.meta"
META_PREFS="/data/data/$META_PKG/shared_prefs/service.xml"
META_IMPORT="/data/data/$META_PKG/files/imported"
META_OVERRIDE="/data/data/$META_PKG/files/clash/override.json"
NS5591="127.0.0.1:5591"
PATCH_MARKER="rmg_netguard_v321"
PATCH_CHANGED=0

mkdir -p "$RUN" "$BKDIR" 2>/dev/null

log_ev() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [$1] $2" >> "$LOG_FILE"
  local n tmp="$LOG_FILE.tmp.$$"
  n=$(grep -c '' "$LOG_FILE" 2>/dev/null)
  if [ "${n:-0}" -gt 150 ]; then
    tail -n 100 "$LOG_FILE" > "$tmp" 2>/dev/null && mv "$tmp" "$LOG_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  fi
  return 0
}

with_lock() {
  [ -d "$LOCK_DIR" ] && rmdir "$LOCK_DIR" 2>/dev/null
  if command -v flock >/dev/null 2>&1; then
    (
      local i=0
      while ! flock -xn 9 2>/dev/null; do
        i=$(( i + 1 ))
        [ "$i" -ge 50 ] && return 1
        sleep 0.1 2>/dev/null || sleep 1
      done
      "$@"
    ) 9>"$LOCK_FILE"
    return $?
  fi
  local i=0
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    i=$(( i + 1 ))
    if [ "$i" -ge 15 ]; then
      rm -rf "$LOCK_DIR" 2>/dev/null
      mkdir "$LOCK_DIR" 2>/dev/null || return 1
      break
    fi
    sleep 0.2 2>/dev/null || sleep 1
  done
  "$@"
  local rc=$?
  rmdir "$LOCK_DIR" 2>/dev/null
  return "$rc"
}

mode_get() {
  local m=""
  [ -r "$MODE_FILE" ] && read -r m < "$MODE_FILE" 2>/dev/null
  [ "$m" = "observe" ] && echo "observe" || echo "auto"
}

integ_get() {
  local i=""
  [ -r "$INTEG_FILE" ] && read -r i < "$INTEG_FILE" 2>/dev/null
  [ "$i" = "on" ] && echo "on" || echo "off"
}

vpn_up() {
  VPN_IF=""
  for d in /sys/class/net/*; do
    dev="${d#/sys/class/net/}"
    case "$dev" in
      tun[0-9]*|utun[0-9]*|FlClash|clash*|Meta*) VPN_IF="$dev"; return 0 ;;
    esac
  done
  return 1
}

agh_pid() {
  local p="" comm="" st=""
  if [ -r "$AGH_PID_FILE" ]; then
    read -r p < "$AGH_PID_FILE" 2>/dev/null
  elif [ -r "$AGH_PID_FILE_LEGACY" ]; then
    read -r p < "$AGH_PID_FILE_LEGACY" 2>/dev/null
  fi
  if [ -z "$p" ]; then
    p=$(pidof AdGuardHome 2>/dev/null)
    p="${p%% *}"
  fi
  case "$p" in ''|*[!0-9]*) echo 0; return 1 ;; esac
  [ -r "/proc/$p/comm" ] || { echo 0; return 1; }
  read -r comm < "/proc/$p/comm" 2>/dev/null
  [ "$comm" = "AdGuardHome" ] || { echo 0; return 1; }
  read -r st < "/proc/$p/stat" 2>/dev/null
  st="${st##*) }"
  [ "${st%% *}" != "Z" ] || { echo 0; return 1; }
  echo "$p"
  return 0
}

agh_port_up() {
  grep -q ":15D7 " /proc/net/udp /proc/net/udp6 2>/dev/null
}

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

# 精准清理 AGH 在并发冷启动窗口内错绑到 172.19.x (tun0) 的旧 TCP 长连接（绝不误伤其他进程）
flush_stale_agh_tun_sockets() {
  command -v ss >/dev/null 2>&1 || return 0
  local p pairs pair lip lport killed=0
  p=$(agh_pid)
  [ "$p" != "0" ] || return 0
  pairs=$(ss -tnp 2>/dev/null | grep "pid=${p}," | awk '$4 ~ /^172\.19\./ {print $4}')
  [ -n "$pairs" ] || return 0
  for pair in $pairs; do
    lip="${pair%:*}"; lport="${pair##*:}"
    case "$lport" in ''|*[!0-9]*) continue ;; esac
    if ss -K src "$lip" sport = ":$lport" >/dev/null 2>&1; then
      killed=$(( killed + 1 ))
    fi
  done
  if [ "$killed" -gt 0 ]; then
    log_ev "RULE" "flushed $killed stale AGH tun0 TCP socket(s) (PID $p)"
  else
    log_ev "WARN" "detected stale AGH tun0 TCP socket(s) (PID $p); ss -K unavailable"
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

do_detach() {
  local c=0
  while iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null; do
    iptables -w -t nat -D OUTPUT -j "$AGH_CHAIN" 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 10 ] && break
  done
  while ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; do
    ip6tables -w -t filter -D OUTPUT -j "$AGH_BLOCK6" 2>/dev/null || break
  done
  while ip6tables -w -t nat -C OUTPUT -j "$AGH_CHAIN6" 2>/dev/null; do
    ip6tables -w -t nat -D OUTPUT -j "$AGH_CHAIN6" 2>/dev/null || break
  done
  [ "$c" -ge 1 ] && log_ev "CTRL" "detached OUTPUT -> $AGH_CHAIN (removed=$c)"
  echo "OK: detached ($c)"
}

do_attach() {
  local p
  p=$(agh_pid)
  if [ "$p" = "0" ] || ! agh_port_up; then
    echo "SKIP: AGH not ready"
    return 2
  fi
  ensure_tun_bypass
  ensure_agh_direct_route
  if ! iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null; then
    iptables -w -t nat -I OUTPUT 1 -j "$AGH_CHAIN" 2>/dev/null && \
      log_ev "CTRL" "attached OUTPUT -> $AGH_CHAIN"
  fi
  echo "OK: attached"
}

active_profile() {
  UUID=$(grep -o 'active_profile">[a-f0-9-]*' "$META_PREFS" 2>/dev/null | head -n 1 | sed 's/.*">//')
  [ -n "$UUID" ] || return 1
  CFG="$META_IMPORT/$UUID/config.yaml"
  [ -r "$CFG" ]
}

reload_meta() {
  am broadcast -a "${META_PKG}.intent.action.PROFILE_CHANGED" --es uuid "$1" -p "$META_PKG" >/dev/null 2>&1
}

# 核心 2：健壮 YAML 串联补丁（兼容单/双引号规则、内联/多行 fake-ip-filter 缩进自适应、清理被墙外网 DoH 策略、防漂移）
patch_clash() {
  local target_ns="$1"
  PATCH_CHANGED=0
  active_profile || { echo "FAIL: no active Clash profile"; return 1; }
  local orig="$BKDIR/${UUID}.yaml.orig"
  if [ ! -f "$orig" ] || ( ! grep -q "rmg_netguard_v32" "$CFG" 2>/dev/null && ! grep -q "$NS5591" "$CFG" 2>/dev/null ); then
    cp -a "$CFG" "$orig" 2>/dev/null || return 1
  fi
  awk -v ns="$target_ns" -v marker="$PATCH_MARKER" -v sq="'" '
    function rule_body(line,    s) {
      s = line
      sub(/^[[:space:]]*-[[:space:]]*/, "", s)
      if (substr(s, 1, 1) == sq || substr(s, 1, 1) == "\"") s = substr(s, 2)
      return s
    }
    function sanitize_doh(s) {
      gsub(/https:\/\/dns\.cloudflare\.com\/dns-query/, ns, s)
      gsub(/https:\/\/1\.1\.1\.1\/dns-query/, ns, s)
      gsub(/https:\/\/1\.0\.0\.1\/dns-query/, ns, s)
      gsub(/https:\/\/dns\.google\/dns-query/, ns, s)
      gsub(/https:\/\/8\.8\.8\.8\/dns-query/, ns, s)
      gsub(/https:\/\/8\.8\.4\.4\/dns-query/, ns, s)
      gsub(/tls:\/\/dns\.cloudflare\.com/, ns, s)
      gsub(/tls:\/\/1\.1\.1\.1/, ns, s)
      gsub(/tls:\/\/dns\.google/, ns, s)
      if (want_fb == 1) {
        gsub(/127\.0\.0\.1:5591/, ns, s)
      } else {
        # 保护机场原本的国内 DoH URL（如 https://223.5.5.5/dns-query），仅替换独立裸 IP 223.5.5.5
        gsub(/https:\/\/223\.5\.5\.5\/dns-query/, "__RMG_KEEP_ALIDOH__", s)
        gsub(/tls:\/\/223\.5\.5\.5/, "__RMG_KEEP_ALIDOT__", s)
        gsub(/223\.5\.5\.5/, ns, s)
        gsub(/__RMG_KEEP_ALIDOH__/, "https://223.5.5.5/dns-query", s)
        gsub(/__RMG_KEEP_ALIDOT__/, "tls://223.5.5.5", s)
      }
      return s
    }
    function append_fip_inline(line, pat, item) {
      if (line ~ pat) return line
      if (line ~ /\[\]/) {
        sub(/\[\]/, "[" sq item sq "]", line)
      } else {
        sub(/\]/, ", " sq item sq "]", line)
      }
      return line
    }
    function flush_fip_block(ind,    k) {
      for (k = 1; k <= fip_cnt; k++) {
        if (!fip_seen[k]) {
          print ind "- " sq fip_items[k] sq
          fip_seen[k] = 1
        }
      }
    }
    function emit_missing_fip(    ind) {
      if (in_dns && !seen_fip) {
        ind = (dns_ind != "" ? dns_ind : "  ")
        print ind "fake-ip-filter:"
        flush_fip_block(ind "  ")
        seen_fip=1
      }
    }
    function add_fip_rule(item, pat) {
      fip_cnt++
      fip_items[fip_cnt] = item
      fip_pats[fip_cnt] = pat
      fip_seen[fip_cnt] = 0
    }
    BEGIN {
      in_dns=0; seen_dns=0; in_sniffer=0; seen_sniffer=0; in_rules=0; dns_ind=""
      st_ns=0; em_ns=0; st_dns=0; em_dns=0; st_fb=0
      st_fip=0; seen_fip=0; fip_ind=""; fip_key_ind="    "
      st_nsp=0; nsp_ind=0
      f_z=0; f_g=0
      want_fb=(ns == "127.0.0.1:5591" ? 0 : 1)
      fip_cnt=0
      # 单点维护 fake-ip-filter：配合 sniffer 域名嗅探，使用 geosite:private + geosite:cn 体系化放行全部国内域名真 IP
      # 彻底杜绝国内 App/金融终端/推送 SDK 的 fake-ip 死锁与 0.0.0.0 重传风暴，且不破坏 11 组境外代理子域规则
      add_fip_rule("geosite:private", "geosite:private")
      add_fip_rule("geosite:cn", "geosite:cn")
      add_fip_rule("+.samsungconnectivity.com", "samsungconnectivity\\.com")
      add_fip_rule("*.mcdn.bilivideo.cn", "mcdn\\.bilivideo\\.cn")
      add_fip_rule("*.mcdn.bilivideo.com", "mcdn\\.bilivideo\\.com")
      add_fip_rule("*.szbdyd.com", "szbdyd\\.com")
      add_fip_rule("+.wind.com.cn", "wind\\.com\\.cn")
      add_fip_rule("+.windin.com", "windin\\.com")
    }
    {
      if (st_ns == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          if (!em_ns) { match($0,/^[[:space:]]*/); print substr($0,1,RLENGTH) "- " ns; em_ns=1 }
          next
        }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        st_ns=0
      }
      if (st_dns == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          if (!em_dns) { match($0,/^[[:space:]]*/); print substr($0,1,RLENGTH) "- " ns; em_dns=1 }
          next
        }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        st_dns=0
      }
      if (st_fb == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) { next }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        st_fb=0
      }
      if (st_fip == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          for (k = 1; k <= fip_cnt; k++) {
            if ($0 ~ fip_pats[k]) fip_seen[k] = 1
          }
          if (fip_ind == "") { match($0,/^[[:space:]]*/); fip_ind=substr($0,1,RLENGTH) }
          print; next
        }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        flush_fip_block(fip_ind != "" ? fip_ind : fip_key_ind)
        st_fip=0
      }
      if (st_nsp == 1) {
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        match($0,/^[[:space:]]*/)
        if (RLENGTH <= nsp_ind) {
          st_nsp=0
        } else {
          print sanitize_doh($0); next
        }
      }
    }
    /^dns:[[:space:]]*(#.*)?$/ {
      in_dns=1; seen_dns=1; in_sniffer=0; in_rules=0; dns_ind=""; seen_fip=0; print; next
    }
    /^sniffer:[[:space:]]*(#.*)?$/ {
      emit_missing_fip()
      seen_sniffer=1; in_sniffer=1; in_dns=0; in_rules=0; print; next
    }
    /^rules:[[:space:]]*(#.*)?$/ {
      emit_missing_fip()
      in_rules=1; in_dns=0; in_sniffer=0; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      emit_missing_fip()
      in_dns=0; in_sniffer=0; in_rules=0
    }
    in_sniffer && /override-destination:[[:space:]]*true/ {
      gsub(/override-destination:[[:space:]]*true/, "override-destination: false")
      print; next
    }
    in_dns && dns_ind == "" && /^[[:space:]]+[A-Za-z0-9_-]+:/ {
      match($0,/^[[:space:]]*/); dns_ind=substr($0,1,RLENGTH)
    }
    /^[[:space:]]*append-system-dns:[[:space:]]*true/ {
      match($0,/^[[:space:]]*/); print substr($0,1,RLENGTH) "append-system-dns: false"; next
    }
    in_dns && /^[[:space:]]*nameserver-policy:[[:space:]]*\{/ {
      print sanitize_doh($0); next
    }
    in_dns && /^[[:space:]]*nameserver-policy:[[:space:]]*(#.*)?$/ {
      match($0,/^[[:space:]]*/); nsp_ind=RLENGTH; st_nsp=1; print; next
    }
    in_dns && /^[[:space:]]*fake-ip-filter:[[:space:]]*\[/ {
      seen_fip=1
      for (k = 1; k <= fip_cnt; k++) {
        $0 = append_fip_inline($0, fip_pats[k], fip_items[k])
      }
      print; next
    }
    in_dns && /^[[:space:]]*fake-ip-filter:([[:space:]]*(#.*)?)?$/ {
      seen_fip=1
      match($0,/^[[:space:]]*/); fip_key_ind=substr($0,1,RLENGTH) "  "; fip_ind=""
      for (k = 1; k <= fip_cnt; k++) fip_seen[k] = 0
      print; st_fip=1; next
    }
    in_dns && /^[[:space:]]*direct-nameserver:[[:space:]]*\[/ {
      sub(/\[.*\]/, "[" ns "]")
      print; next
    }
    in_dns && /^[[:space:]]*direct-nameserver:([[:space:]]*(#.*)?)?$/ {
      print; st_dns=1; em_dns=0; next
    }
    in_dns && /^[[:space:]]*nameserver:[[:space:]]*\[/ {
      sub(/\[.*\]/, "[" ns "]")
      print; next
    }
    in_dns && /^[[:space:]]*nameserver:([[:space:]]*(#.*)?)?$/ {
      print; st_ns=1; em_ns=0; next
    }
    in_dns && /^[[:space:]]*fallback:[[:space:]]*\[/ {
      match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
      print p "fallback: []"
      next
    }
    in_dns && /^[[:space:]]*fallback:([[:space:]]*(#.*)?)?$/ {
      match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
      print p "fallback: []"
      st_fb=1; next
    }
    in_rules && /^[[:space:]]*#[[:space:]]*rmg_netguard/ { next }
    in_rules && /^[[:space:]]*-[[:space:]]/ {
      rb = rule_body($0)
      if (rb ~ /^IP-CIDR,0\.0\.0\.0\/32,REJECT/ || rb ~ /^IP-CIDR6,::\/128,REJECT/) { next }
      if (rb ~ /^RULE-SET,lancidr,/) {
        print
        match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
        if (!f_z) {
          print p "# " marker
          print p "- IP-CIDR,0.0.0.0/32,REJECT"
          print p "- IP-CIDR6,::/128,REJECT"
          f_z=1
        }
        next
      }
      if (rb ~ /^GEOIP,CN,/) {
        match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
        if (!f_z) {
          print p "# " marker
          print p "- IP-CIDR,0.0.0.0/32,REJECT"
          print p "- IP-CIDR6,::/128,REJECT"
          f_z=1
        }
        sub(/,[[:space:]]*no-resolve/, "")
        print; f_g=1; next
      }
      if (rb ~ /^MATCH,/) {
        match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
        if (!f_z) {
          print p "# " marker
          print p "- IP-CIDR,0.0.0.0/32,REJECT"
          print p "- IP-CIDR6,::/128,REJECT"
          f_z=1
        }
        if (!f_g) { print p "- GEOIP,CN,DIRECT"; f_g=1 }
      }
    }
    { print }
    END {
      if (st_fip == 1) {
        flush_fip_block(fip_ind != "" ? fip_ind : fip_key_ind)
      } else if (seen_dns) {
        emit_missing_fip()
      } else {
        print "dns:"
        print "  enable: true"
        print "  enhanced-mode: fake-ip"
        print "  nameserver:"
        print "    - " ns
        print "  fallback: []"
        print "  fake-ip-filter:"
        flush_fip_block("    ")
      }
      if (!seen_sniffer) {
        print "sniffer:"
        print "  enable: true"
        print "  force-dns-mapping: true"
        print "  parse-pure-ip: true"
        print "  override-destination: false"
        print "  sniff:"
        print "    HTTP:"
        print "      ports: [80, 8080-8880]"
        print "      override-destination: false"
        print "    TLS:"
        print "      ports: [443, 8443]"
        print "    QUIC:"
        print "      ports: [443, 8443]"
      }
    }
  ' "$CFG" > "$RUN/.cfg.tmp.$$" || { rm -f "$RUN/.cfg.tmp.$$"; return 1; }

  local cfg_tmp="$RUN/.cfg.tmp.$$" ov_tmp="$RUN/.ov.tmp.$$"
  if [ ! -s "$cfg_tmp" ]; then
    rm -f "$cfg_tmp"
    return 1
  fi

  local changed=0

  if [ -f "$META_OVERRIDE" ]; then
    local ov_orig="$BKDIR/override.json.orig"
    if [ ! -f "$ov_orig" ] && ! grep -q "dot\.sb" "$META_OVERRIDE" 2>/dev/null; then
      cp -a "$META_OVERRIDE" "$ov_orig" 2>/dev/null
    elif [ ! -f "$ov_orig" ]; then
      cp -a "$META_OVERRIDE" "$ov_orig" 2>/dev/null
    fi
    if [ "$target_ns" = "$NS5591" ]; then
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["127.0.0.1:5591"],"fallback":[],"default-nameserver":["223.5.5.5"]}}' > "$ov_tmp"
    else
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["223.5.5.5","119.29.29.29"],"fallback":[],"default-nameserver":["223.5.5.5"]}}' > "$ov_tmp"
    fi
    if [ -s "$ov_tmp" ] && ! cmp -s "$ov_tmp" "$META_OVERRIDE" 2>/dev/null; then
      date +%s > "$RUN/.patch_ts" 2>/dev/null
      cat "$ov_tmp" > "$META_OVERRIDE" && changed=1
    fi
    rm -f "$ov_tmp"
  fi

  if ! cmp -s "$cfg_tmp" "$CFG" 2>/dev/null; then
    date +%s > "$RUN/.patch_ts" 2>/dev/null
    cat "$cfg_tmp" > "$CFG" && changed=1
  fi
  rm -f "$cfg_tmp"

  PATCH_CHANGED="$changed"
  if [ "$changed" = "1" ]; then
    reload_meta "$UUID"
    log_ev "PATCH" "updated $UUID + override.json dns=$target_ns"
  fi
  return 0
}

is_profile_patched() {
  active_profile || return 1
  grep -q "$PATCH_MARKER" "$CFG" 2>/dev/null || return 1
  grep -qE "^dns:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  grep -qE "^sniffer:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  awk '/^sniffer:[[:space:]]*(#.*)?$/{f=1;next} /^[A-Za-z0-9_-]+:/{f=0} f && /override-destination:[[:space:]]*true/{exit 1}' "$CFG" 2>/dev/null || return 1
  if grep -qE "^[[:space:]]*nameserver:" "$CFG" 2>/dev/null; then
    grep -q "$NS5591" "$CFG" 2>/dev/null || return 1
  fi
  for _fpat in \
    "geosite:private" \
    "geosite:cn" \
    "samsungconnectivity\.com" \
    "mcdn\.bilivideo\.cn" \
    "mcdn\.bilivideo\.com" \
    "szbdyd\.com" \
    "wind\.com\.cn" \
    "windin\.com"
  do
    grep -qE "$_fpat" "$CFG" 2>/dev/null || return 1
  done
  if [ -f "$META_OVERRIDE" ]; then
    grep -q "$NS5591" "$META_OVERRIDE" 2>/dev/null || return 1
    grep -qE "dot\.sb|dns\.google|1\.1\.1\.1" "$META_OVERRIDE" 2>/dev/null && return 1
  fi
  grep -v '^[[:space:]]*#' "$CFG" 2>/dev/null | grep -qE "(https://(dns\.cloudflare\.com|1\.1\.1\.1|1\.0\.0\.1|dns\.google|8\.8\.8\.8|8\.8\.4\.4)/dns-query|tls://(dns\.cloudflare\.com|1\.1\.1\.1|dns\.google))" && return 1
  return 0
}

refresh_clash_watch() {
  command -v inotifyd >/dev/null 2>&1 || return 0
  local meta_base="/data/data/$META_PKG"
  [ -d "$meta_base/files" ] || return 0
  local pf="$RUN/clash_inotify.pid" p=""
  if [ -r "$pf" ]; then
    read -r p < "$pf" 2>/dev/null
    case "$p" in [0-9]*)
      if [ -r "/proc/$p/cmdline" ] && grep -q "on_clash.sh" "/proc/$p/cmdline" 2>/dev/null; then
        kill "$p" 2>/dev/null
      fi
      ;;
    esac
    rm -f "$pf" 2>/dev/null
  fi
  pkill -f "on_clash.sh" 2>/dev/null
  ensure_listeners
  if [ -r "$pf" ]; then
    read -r p < "$pf" 2>/dev/null
    log_ev "CTRL" "refreshed clash inotifyd watch list (PID ${p:-0})"
  fi
}

ensure_listeners() {
  command -v inotifyd >/dev/null 2>&1 || return 0
  local pf p alive
  # 1. AGH listener self-heal (同时监听新版 /data/adb/agh/agh.pid 与旧版 /data/adb/agh/bin/agh.pid)
  if [ -d /data/adb/agh ]; then
    pf="$RUN/inotify.pid"; p=""; alive=0
    [ -r "$pf" ] && read -r p < "$pf" 2>/dev/null
    case "$p" in ''|*[!0-9]*) ;; *)
      [ -r "/proc/$p/cmdline" ] && grep -q "on_agh.sh" "/proc/$p/cmdline" 2>/dev/null && alive=1 ;;
    esac
    if [ "$alive" = "0" ]; then
      local agh_watch="/data/adb/agh:ndwy"
      [ -d /data/adb/agh/bin ] && agh_watch="${agh_watch} /data/adb/agh/bin:ndwy"
      # shellcheck disable=SC2086
      nohup inotifyd "$MODDIR/scripts/on_agh.sh" $agh_watch </dev/null >/dev/null 2>&1 9>&- &
      echo $! > "$pf"
    fi
  fi
  # 2. Clash listener self-heal (含 files/clash 以捕获 override.json 漂移)
  local meta_base="/data/data/$META_PKG"
  if [ -d "$meta_base/files" ]; then
    pf="$RUN/clash_inotify.pid"; p=""; alive=0
    [ -r "$pf" ] && read -r p < "$pf" 2>/dev/null
    case "$p" in ''|*[!0-9]*) ;; *)
      [ -r "/proc/$p/cmdline" ] && grep -q "on_clash.sh" "/proc/$p/cmdline" 2>/dev/null && alive=1 ;;
    esac
    if [ "$alive" = "0" ]; then
      local watch_args="${meta_base}/files:nd" _pdir
      [ -d "${meta_base}/shared_prefs" ] && watch_args="${watch_args} ${meta_base}/shared_prefs:wy"
      [ -d "${meta_base}/files/clash" ] && watch_args="${watch_args} ${meta_base}/files/clash:wy"
      [ -d "${meta_base}/files/imported" ] && watch_args="${watch_args} ${meta_base}/files/imported:nd"
      for _pdir in "${meta_base}/files/imported"/*; do
        [ -d "$_pdir" ] && watch_args="${watch_args} ${_pdir}:wny"
      done
      # shellcheck disable=SC2086
      nohup inotifyd "$MODDIR/scripts/on_clash.sh" $watch_args </dev/null >/dev/null 2>&1 9>&- &
      echo $! > "$pf"
    fi
  fi
}

sync_all() {
  [ -f "$MODDIR/disable" ] || [ -f "$MODDIR/remove" ] && return 0
  local p port_ok=0 v_up=0
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  vpn_up && v_up=1

  if [ "$(mode_get)" = "auto" ]; then
    ensure_agh_direct_route
    ensure_listeners
  else
    clear_agh_direct_route
  fi

  if [ "$port_ok" = "1" ]; then
    ensure_tun_bypass
  elif [ "$(mode_get)" = "auto" ]; then
    do_detach >/dev/null
  fi

  if [ "$(integ_get)" = "on" ]; then
    if [ "$port_ok" = "0" ] && [ ! -f "$FLAG_FB" ]; then
      patch_clash "223.5.5.5" && touch "$FLAG_FB" && log_ev "INTEG" "AGH offline -> fallback 223.5.5.5"
    elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
      patch_clash "$NS5591" && rm -f "$FLAG_FB" && log_ev "INTEG" "AGH online -> restored $NS5591"
    elif [ "$port_ok" = "1" ] && active_profile && ! is_profile_patched; then
      patch_clash "$NS5591" && [ "$PATCH_CHANGED" = "1" ] && log_ev "INTEG" "profile/override drift detected -> re-patched $UUID"
    fi
  fi
}

do_stop() {
  for pair in "inotify.pid:on_agh.sh" "clash_inotify.pid:on_clash.sh"; do
    pf="$RUN/${pair%%:*}"; pat="${pair#*:}"
    if [ -r "$pf" ]; then
      read -r p < "$pf" 2>/dev/null
      case "$p" in [0-9]*)
        if [ -r "/proc/$p/cmdline" ] && grep -q "$pat" "/proc/$p/cmdline" 2>/dev/null; then
          kill "$p" 2>/dev/null
        fi
        ;;
      esac
      rm -f "$pf" 2>/dev/null
    fi
  done
  pkill -f "on_agh.sh" 2>/dev/null
  pkill -f "on_clash.sh" 2>/dev/null
  clear_agh_direct_route
  iptables -w -t nat -D "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null
  ip6tables -w -t filter -D "$AGH_BLOCK6" -o tun+ -j RETURN 2>/dev/null
  ip6tables -w -t nat -D "$AGH_CHAIN6" -o tun+ -j RETURN 2>/dev/null
  local uids uid
  uids=$(grep -E 'com\.google\.android\.captiveportallogin |com\.google\.android\.networkstack ' /data/system/packages.list 2>/dev/null | cut -d' ' -f2)
  [ -z "$uids" ] && uids="10173 1073"
  for uid in $uids; do
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    iptables -w -t nat -D "$AGH_CHAIN" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null
    ip6tables -w -t filter -D "$AGH_BLOCK6" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null
    ip6tables -w -t nat -D "$AGH_CHAIN6" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null
  done
  log_ev "CTRL" "stopped netguard listeners and cleared injected bypasses"
  echo "OK: stopped"
}

do_status() {
  # 纯只读观测：绝不复活已停用/已禁用(disable)的服务或改写内核规则
  local p port_ok=0 v_up=0 h_on=0 tun_bypass=0 uid0_route=0 patched="no"
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  vpn_up && v_up=1
  iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null && h_on=1
  iptables -w -t nat -C "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null && tun_bypass=1
  if "$IP_BIN" rule show 2>/dev/null | grep -q "^24500:.*nop" && \
     "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
     ! "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*unresolved" && \
     "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^24500:.*nop" && \
     "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
     ! "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*unresolved"; then
    uid0_route=1
  fi
  if is_profile_patched; then patched="yes"; fi
  local ver="v3.2.6"
  if [ -r "$MODDIR/module.prop" ]; then
    local pv
    pv=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2)
    [ -n "$pv" ] && ver="$pv"
  fi
  printf '{"version":"%s","mode":"%s","vpn":%d,"vpn_if":"%s","hijack":%d,"tun_bypass":%d,"uid0_route":%d,"agh_pid":%s,"agh_port":%d,"integ":"%s","patched":"%s","fallback":%d}\n' \
    "$ver" "$(mode_get)" "$v_up" "$VPN_IF" "$h_on" "$tun_bypass" "$uid0_route" "$p" "$port_ok" "$(integ_get)" "$patched" "$([ -f "$FLAG_FB" ] && echo 1 || echo 0)"
}

do_integ_on() {
  echo on > "$INTEG_FILE"
  rm -f "$FLAG_FB"
  if [ "$(agh_pid)" != "0" ] && agh_port_up; then
    patch_clash "$NS5591" && echo "OK: patched $UUID"
  else
    patch_clash "223.5.5.5" && touch "$FLAG_FB" && echo "OK: AGH offline fallback 223.5.5.5 ($UUID)"
  fi
}

do_integ_off() {
  if active_profile && [ -f "$BKDIR/${UUID}.yaml.orig" ]; then
    date +%s > "$RUN/.patch_ts" 2>/dev/null
    cat "$BKDIR/${UUID}.yaml.orig" > "$CFG"
    [ -f "$BKDIR/override.json.orig" ] && [ -f "$META_OVERRIDE" ] && cat "$BKDIR/override.json.orig" > "$META_OVERRIDE"
    rm -f "$FLAG_FB"
    echo off > "$INTEG_FILE"
    reload_meta "$UUID"
    log_ev "INTEG" "reverted $UUID"
    echo "OK: reverted $UUID"
  else
    echo off > "$INTEG_FILE"
    rm -f "$FLAG_FB"
    echo "FAIL: no backup"
  fi
}

case "$1" in
  sync_rules|on_agh_change|on_clash_change) with_lock sync_all ;;
  refresh_clash_watch) with_lock refresh_clash_watch ;;
  status)     do_status ;;
  stop)       with_lock do_stop ;;
  detach)     with_lock do_detach ;;
  attach)     with_lock do_attach ;;
  mode_auto)  echo auto > "$MODE_FILE"; with_lock sync_all; echo "OK: mode=auto" ;;
  mode_obs)   echo observe > "$MODE_FILE"; with_lock clear_agh_direct_route; echo "OK: mode=observe" ;;
  integ_on)   with_lock do_integ_on ;;
  integ_off)  with_lock do_integ_off ;;
  log)        tail -n 30 "$LOG_FILE" 2>/dev/null ;;
  *)          echo "Usage: netguard.sh {sync_rules|refresh_clash_watch|status|stop|detach|attach|mode_auto|mode_obs|integ_on|integ_off|log}"; exit 1 ;;
esac
