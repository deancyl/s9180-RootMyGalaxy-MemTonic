#!/system/bin/sh
# RMG NetGuard v3.2.3 — Kernel-Native -o tun+ Bypass, Persistent pref 17500->24500 nop Anchor & Clash Integration
# 0 permanent shell daemons, 0 curl, 0 UDP probes, 0 SIGHUP, 0 AGH config edits.
case ":$PATH:" in
  *:/data/adb/ksu/bin:*) ;;
  *) [ -d /data/adb/ksu/bin ] && export PATH="$PATH:/data/adb/ksu/bin" ;;
esac

MODDIR="${0%/*}"
case "$MODDIR" in */scripts) MODDIR="${MODDIR%/scripts}" ;; *) MODDIR="/data/adb/modules/rmg_netguard" ;; esac

RUN="$MODDIR/run"
BKDIR="$RUN/backups"
MODE_FILE="$RUN/mode"          # auto | observe
INTEG_FILE="$RUN/integration"  # on | off
LOG_FILE="$RUN/events.log"
FLAG_FB="$RUN/fallback"
LOCK_DIR="$RUN/.lock"

AGH_PID_FILE="/data/adb/agh/bin/agh.pid"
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
  n=$(grep -c '' "$LOG_FILE" 2>/dev/null)
  [ "${n:-0}" -gt 150 ] && tail -n 100 "$LOG_FILE" > "$LOG_FILE.tmp" && mv "$LOG_FILE.tmp" "$LOG_FILE"
  return 0
}

with_lock() {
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
  [ -r "$AGH_PID_FILE" ] && read -r p < "$AGH_PID_FILE" 2>/dev/null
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
ensure_agh_direct_route() {
  [ "$(mode_get)" = "auto" ] || return 0
  local c=0
  while ip rule show 2>/dev/null | grep -q "^15900:"; do
    ip rule del pref 15900 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 10 ] && break
  done
  while ip -6 rule show 2>/dev/null | grep -q "^15900:"; do
    ip -6 rule del pref 15900 2>/dev/null || break
    c=$(( c + 1 )); [ "$c" -ge 20 ] && break
  done

  if ! ip rule show 2>/dev/null | grep -q "^24500:.*nop"; then
    ip rule add pref 24500 nop 2>/dev/null && \
      log_ev "RULE" "added ip rule pref 24500 (nop anchor, v4)"
  fi
  if ! ip -6 rule show 2>/dev/null | grep -q "^24500:.*nop"; then
    ip -6 rule add pref 24500 nop 2>/dev/null && \
      log_ev "RULE" "added ip6 rule pref 24500 (nop anchor, v6)"
  fi

  local r4 r6
  r4=$(ip rule show 2>/dev/null | grep "^17500:")
  if [ -n "$r4" ] && { ! echo "$r4" | grep -qE "fwmark (0x0|0)/0x3ffff.*goto 24500" || echo "$r4" | grep -q "unresolved"; }; then
    c=0
    while ip rule show 2>/dev/null | grep -q "^17500:"; do
      ip rule del pref 17500 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 10 ] && break
    done
    r4=""
  fi
  r6=$(ip -6 rule show 2>/dev/null | grep "^17500:")
  if [ -n "$r6" ] && { ! echo "$r6" | grep -qE "fwmark (0x0|0)/0x3ffff.*goto 24500" || echo "$r6" | grep -q "unresolved"; }; then
    c=0
    while ip -6 rule show 2>/dev/null | grep -q "^17500:"; do
      ip -6 rule del pref 17500 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 10 ] && break
    done
    r6=""
  fi

  local changed=0
  if [ -z "$r4" ]; then
    ip rule add pref 17500 from all fwmark 0x0/0x3ffff iif lo uidrange 0-0 goto 24500 2>/dev/null && {
      changed=1
      log_ev "RULE" "added ip rule pref 17500 (fwmark 0x0/0x3ffff uid 0 -> goto 24500, v4)"
    }
  fi
  if [ -z "$r6" ]; then
    ip -6 rule add pref 17500 from all fwmark 0x0/0x3ffff iif lo uidrange 0-0 goto 24500 2>/dev/null && {
      changed=1
      log_ev "RULE" "added ip6 rule pref 17500 (fwmark 0x0/0x3ffff uid 0 -> goto 24500, v6)"
    }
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
    while ip rule show 2>/dev/null | grep -q "^${_pr}:"; do
      ip rule del pref "$_pr" 2>/dev/null || break
      c=$(( c + 1 )); [ "$c" -ge 15 ] && break
    done
    while ip -6 rule show 2>/dev/null | grep -q "^${_pr}:"; do
      ip -6 rule del pref "$_pr" 2>/dev/null || break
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
    BEGIN {
      in_dns=0; in_rules=0
      st_ns=0; em_ns=0; st_fb=0
      st_fip=0; fip_ind=""; fip_key_ind="    "; f_sc=0
      st_nsp=0; nsp_ind=0
      f_z=0; f_g=0
      want_fb=(ns == "127.0.0.1:5591" ? 0 : 1)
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
      if (st_fb == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) { next }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        st_fb=0
      }
      if (st_fip == 1) {
        if ($0 ~ /samsungconnectivity\.com/) { f_sc=1 }
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          if (fip_ind == "") { match($0,/^[[:space:]]*/); fip_ind=substr($0,1,RLENGTH) }
          print; next
        }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
        if (!f_sc) {
          print (fip_ind != "" ? fip_ind : fip_key_ind) "- " sq "+.samsungconnectivity.com" sq
          f_sc=1
        }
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
      in_dns=1; in_rules=0; print; next
    }
    /^rules:[[:space:]]*(#.*)?$/ {
      in_rules=1; in_dns=0; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      in_dns=0; in_rules=0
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
      if ($0 !~ /samsungconnectivity\.com/) {
        if ($0 ~ /\[\]/) {
          sub(/\[\]/, "[" sq "+.samsungconnectivity.com" sq "]")
        } else {
          sub(/\]/, ", " sq "+.samsungconnectivity.com" sq "]")
        }
      }
      print; next
    }
    in_dns && /^[[:space:]]*fake-ip-filter:([[:space:]]*(#.*)?)?$/ {
      match($0,/^[[:space:]]*/); fip_key_ind=substr($0,1,RLENGTH) "  "; fip_ind=""
      print; st_fip=1; f_sc=0; next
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
      if (!want_fb) { print p "fallback: []" } else { print p "fallback: [1.1.1.1, 8.8.8.8]" }
      next
    }
    in_dns && /^[[:space:]]*fallback:([[:space:]]*(#.*)?)?$/ {
      match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
      if (!want_fb) {
        print p "fallback: []"
      } else {
        print p "fallback:"
        print p "  - 1.1.1.1"
      }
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
      if (st_fip == 1 && !f_sc) {
        print (fip_ind != "" ? fip_ind : fip_key_ind) "- " sq "+.samsungconnectivity.com" sq
      }
    }
  ' "$CFG" > "$RUN/.cfg.tmp" || return 1

  if [ ! -s "$RUN/.cfg.tmp" ]; then
    rm -f "$RUN/.cfg.tmp"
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
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["127.0.0.1:5591"],"fallback":[],"default-nameserver":["223.5.5.5"]}}' > "$RUN/.ov.tmp"
    else
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["223.5.5.5","119.29.29.29"],"fallback":["https://1.1.1.1/dns-query","https://dns.google/dns-query"],"default-nameserver":["223.5.5.5"]}}' > "$RUN/.ov.tmp"
    fi
    if [ -s "$RUN/.ov.tmp" ] && ! cmp -s "$RUN/.ov.tmp" "$META_OVERRIDE" 2>/dev/null; then
      cat "$RUN/.ov.tmp" > "$META_OVERRIDE" && changed=1
    fi
    rm -f "$RUN/.ov.tmp"
  fi

  if ! cmp -s "$RUN/.cfg.tmp" "$CFG" 2>/dev/null; then
    cat "$RUN/.cfg.tmp" > "$CFG" && changed=1
  fi
  rm -f "$RUN/.cfg.tmp"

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
  if grep -qE "^[[:space:]]*nameserver:" "$CFG" 2>/dev/null; then
    grep -q "$NS5591" "$CFG" 2>/dev/null || return 1
  fi
  if [ -f "$META_OVERRIDE" ]; then
    grep -q "$NS5591" "$META_OVERRIDE" 2>/dev/null || return 1
    grep -q "dot\.sb" "$META_OVERRIDE" 2>/dev/null && return 1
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
  # 1. AGH listener self-heal
  if [ -d /data/adb/agh/bin ]; then
    pf="$RUN/inotify.pid"; p=""; alive=0
    [ -r "$pf" ] && read -r p < "$pf" 2>/dev/null
    case "$p" in ''|*[!0-9]*) ;; *)
      [ -r "/proc/$p/cmdline" ] && grep -q "on_agh.sh" "/proc/$p/cmdline" 2>/dev/null && alive=1 ;;
    esac
    if [ "$alive" = "0" ]; then
      nohup inotifyd "$MODDIR/scripts/on_agh.sh" /data/adb/agh/bin:nd </dev/null >/dev/null 2>&1 &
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
      [ -d "${meta_base}/shared_prefs" ] && watch_args="${watch_args} ${meta_base}/shared_prefs:wm"
      [ -d "${meta_base}/files/clash" ] && watch_args="${watch_args} ${meta_base}/files/clash:wm"
      [ -d "${meta_base}/files/imported" ] && watch_args="${watch_args} ${meta_base}/files/imported:nd"
      for _pdir in "${meta_base}/files/imported"/*; do
        [ -d "$_pdir" ] && watch_args="${watch_args} ${_pdir}:wmn"
      done
      # shellcheck disable=SC2086
      nohup inotifyd "$MODDIR/scripts/on_clash.sh" $watch_args </dev/null >/dev/null 2>&1 &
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
  if ip rule show 2>/dev/null | grep -q "^24500:.*nop" && \
     ip rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
     ! ip rule show 2>/dev/null | grep -qE "^17500:.*unresolved" && \
     ip -6 rule show 2>/dev/null | grep -q "^24500:.*nop" && \
     ip -6 rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
     ! ip -6 rule show 2>/dev/null | grep -qE "^17500:.*unresolved"; then
    uid0_route=1
  fi
  if is_profile_patched; then patched="yes"; fi
  local ver="v3.2.3"
  if [ -r "$MODDIR/module.prop" ]; then
    local pv
    pv=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2)
    [ -n "$pv" ] && ver="$pv"
  fi
  printf '{"version":"%s","mode":"%s","vpn":%d,"vpn_if":"%s","hijack":%d,"tun_bypass":%d,"uid0_route":%d,"agh_pid":%s,"agh_port":%d,"integ":"%s","patched":"%s","fallback":%d}\n' \
    "$ver" "$(mode_get)" "$v_up" "$VPN_IF" "$h_on" "$tun_bypass" "$uid0_route" "$p" "$port_ok" "$(integ_get)" "$patched" "$([ -f "$FLAG_FB" ] && echo 1 || echo 0)"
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
  integ_on)
    echo on > "$INTEG_FILE"
    rm -f "$FLAG_FB"
    if [ "$(agh_pid)" != "0" ] && agh_port_up; then
      with_lock patch_clash "$NS5591" && echo "OK: patched $UUID"
    else
      with_lock patch_clash "223.5.5.5" && touch "$FLAG_FB" && echo "OK: AGH offline fallback 223.5.5.5 ($UUID)"
    fi
    ;;
  integ_off)
    active_profile && [ -f "$BKDIR/${UUID}.yaml.orig" ] && {
      cat "$BKDIR/${UUID}.yaml.orig" > "$CFG"
      [ -f "$BKDIR/override.json.orig" ] && [ -f "$META_OVERRIDE" ] && cat "$BKDIR/override.json.orig" > "$META_OVERRIDE"
      rm -f "$FLAG_FB"
      echo off > "$INTEG_FILE"
      reload_meta "$UUID"
      log_ev "INTEG" "reverted $UUID"
      echo "OK: reverted $UUID"
    } || { echo off > "$INTEG_FILE"; rm -f "$FLAG_FB"; echo "FAIL: no backup"; }
    ;;
  log)        tail -n 30 "$LOG_FILE" 2>/dev/null ;;
  *)          echo "Usage: netguard.sh {sync_rules|refresh_clash_watch|status|stop|detach|attach|mode_auto|mode_obs|integ_on|integ_off|log}"; exit 1 ;;
esac
