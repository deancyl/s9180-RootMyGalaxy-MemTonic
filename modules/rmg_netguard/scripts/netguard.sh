#!/system/bin/sh
# RMG NetGuard v3.4.0 — Kernel-Native -o tun+ Bypass, Persistent pref 17500->24500 nop Anchor, Clash Integration, AGH Control & 11-Item Doctor/Repair
# 0 permanent shell daemons, 0 curl, 0 UDP probes, 0 SIGHUP.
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
AGH_PROFILE_FILE="$RUN/agh_profile" # fast (1.2s) | relaxed (2.0s)
LOG_FILE="$RUN/events.log"
FLAG_FB="$RUN/fallback"
FLAG_MANUAL_DETACH="$RUN/manual_detach"
LOCK_FILE="$RUN/.lock.fd"
LOCK_DIR="$RUN/.lock"

AGH_PID_FILE="/data/adb/agh/agh.pid"
AGH_PID_FILE_LEGACY="/data/adb/agh/bin/agh.pid"
AGH_YAML="/data/adb/agh/bin/AdGuardHome.yaml"
AGH_SETTINGS="/data/adb/agh/settings.conf"
AGH_CTL="/data/adb/agh/bin/aghctl"
AGH_TOOL_LEGACY="/data/adb/agh/scripts/tool.sh"
AGH_IPT_SCRIPT="/data/adb/agh/scripts/iptables.sh"
AGH_MOD_SVC="/data/adb/modules/AdGuardHome/service.sh"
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

agh_profile_get() {
  local p=""
  [ -r "$AGH_PROFILE_FILE" ] && read -r p < "$AGH_PROFILE_FILE" 2>/dev/null
  [ "$p" = "relaxed" ] && echo "relaxed" || echo "fast"
}

agh_target_timeout() {
  [ "$(agh_profile_get)" = "relaxed" ] && echo "2.0s" || echo "1.2s"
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

_is_valid_agh_pid() {
  local pid="$1" comm="" st=""
  case "$pid" in ''|*[!0-9]*) return 1 ;; esac
  [ -r "/proc/$pid/comm" ] || return 1
  read -r comm < "/proc/$pid/comm" 2>/dev/null || return 1
  [ "$comm" = "AdGuardHome" ] || return 1
  [ -r "/proc/$pid/stat" ] || return 1
  read -r st < "/proc/$pid/stat" 2>/dev/null || return 1
  st="${st##*) }"
  [ "${st%% *}" != "Z" ]
}

agh_pid() {
  local p="" cand="" d=""
  for cand in "$AGH_PID_FILE" "$AGH_PID_FILE_LEGACY"; do
    if [ -r "$cand" ]; then
      p=""
      read -r p < "$cand" 2>/dev/null
      if _is_valid_agh_pid "$p"; then
        echo "$p"
        return 0
      fi
    fi
  done
  for p in $(pidof AdGuardHome 2>/dev/null); do
    if _is_valid_agh_pid "$p"; then
      echo "$p"
      return 0
    fi
  done
  for d in /proc/[0-9]*; do
    p="${d#/proc/}"
    if _is_valid_agh_pid "$p"; then
      echo "$p"
      return 0
    fi
  done
  echo 0
  return 1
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
  local attached=0
  if iptables -w -t nat -L "$AGH_CHAIN" >/dev/null 2>&1; then
    if ! iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null; then
      if iptables -w -t nat -I OUTPUT 1 -j "$AGH_CHAIN" 2>/dev/null; then
        log_ev "CTRL" "attached OUTPUT -> $AGH_CHAIN"
        attached=1
      fi
    fi
  fi
  if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    if ! ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; then
      if ip6tables -w -t filter -I OUTPUT 1 -j "$AGH_BLOCK6" 2>/dev/null; then
        log_ev "CTRL" "attached OUTPUT -> $AGH_BLOCK6"
        attached=1
      fi
    fi
  fi
  if ip6tables -w -t nat -L "$AGH_CHAIN6" >/dev/null 2>&1; then
    if ! ip6tables -w -t nat -C OUTPUT -j "$AGH_CHAIN6" 2>/dev/null; then
      ip6tables -w -t nat -I OUTPUT 1 -j "$AGH_CHAIN6" 2>/dev/null && attached=1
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
  local exp_ns="${1:-$NS5591}"
  active_profile || return 1
  grep -q "$PATCH_MARKER" "$CFG" 2>/dev/null || return 1
  grep -qE "^dns:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  grep -qE "^sniffer:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  awk '/^sniffer:[[:space:]]*(#.*)?$/{f=1;next} /^[A-Za-z0-9_-]+:/{f=0} f && /override-destination:[[:space:]]*true/{exit 1}' "$CFG" 2>/dev/null || return 1
  if grep -qE "^[[:space:]]*nameserver:" "$CFG" 2>/dev/null; then
    grep -q "$exp_ns" "$CFG" 2>/dev/null || return 1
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
    grep -q "$exp_ns" "$META_OVERRIDE" 2>/dev/null || return 1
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
  # 1. AGH listener self-heal (同时监听 /data/adb/agh、/data/adb/agh/bin 与 AdGuardHome 模块目录，兼容 tool.sh 缺 PID_FILE 与 aghctl)
  if [ -d /data/adb/agh ]; then
    pf="$RUN/inotify.pid"; p=""; alive=0
    [ -r "$pf" ] && read -r p < "$pf" 2>/dev/null
    case "$p" in ''|*[!0-9]*) ;; *)
      if [ -r "/proc/$p/cmdline" ] && grep -q "on_agh.sh" "/proc/$p/cmdline" 2>/dev/null; then
        if [ ! -d /data/adb/modules/AdGuardHome ] || grep -q "/data/adb/modules/AdGuardHome" "/proc/$p/cmdline" 2>/dev/null; then
          alive=1
        else
          kill "$p" 2>/dev/null
        fi
      fi
      ;;
    esac
    if [ "$alive" = "0" ]; then
      local agh_watch="/data/adb/agh:ndwy"
      [ -d /data/adb/agh/bin ] && agh_watch="${agh_watch} /data/adb/agh/bin:ndwy"
      [ -d /data/adb/modules/AdGuardHome ] && agh_watch="${agh_watch} /data/adb/modules/AdGuardHome:nd"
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
    if [ "$(mode_get)" = "auto" ] && [ ! -f "$FLAG_MANUAL_DETACH" ]; then
      ensure_agh_attached
    fi
  elif [ "$(mode_get)" = "auto" ]; then
    do_detach >/dev/null
  fi

  if [ "$(integ_get)" = "on" ]; then
    if [ "$port_ok" = "0" ] && [ ! -f "$FLAG_FB" ]; then
      patch_clash "223.5.5.5" && touch "$FLAG_FB" && log_ev "INTEG" "AGH offline -> fallback 223.5.5.5"
    elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
      if active_profile; then
        patch_clash "$NS5591" && rm -f "$FLAG_FB" && log_ev "INTEG" "AGH online -> restored $NS5591"
      else
        rm -f "$FLAG_FB" && log_ev "INTEG" "AGH online -> cleared stale fallback flag"
      fi
    elif [ "$port_ok" = "1" ] && active_profile && ! is_profile_patched; then
      patch_clash "$NS5591" && [ "$PATCH_CHANGED" = "1" ] && log_ev "INTEG" "profile/override drift detected -> re-patched $UUID"
    fi
  elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
    rm -f "$FLAG_FB" 2>/dev/null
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

# 核心 3：检测运行中的 Clash 内存配置是否落后于磁盘已补丁文件（防“磁盘已改、内存未重载”盲区）
clash_is_stale() {
  vpn_up || return 1
  active_profile || return 1
  local cfg_ts="" pid="" best_ts=0 p_ts=""
  cfg_ts=$(stat -c %Y "$CFG" 2>/dev/null)
  case "$cfg_ts" in ''|*[!0-9]*) return 1 ;; esac
  for pid in $(pidof "$META_PKG" "${META_PKG}:background" 2>/dev/null); do
    case "$pid" in ''|*[!0-9]*) continue ;; esac
    p_ts=$(stat -c %Y "/proc/$pid" 2>/dev/null)
    case "$p_ts" in ''|*[!0-9]*) continue ;; esac
    [ "$p_ts" -gt "$best_ts" ] && best_ts="$p_ts"
  done
  [ "$best_ts" -gt 0 ] || return 1
  [ "$cfg_ts" -gt $(( best_ts + 2 )) ] && return 0
  return 1
}

# 核心 4：AGH 上游配置体检与一键修复（纯 UDP 并行 + 档位联动：fast=1.2s / relaxed=2.0s + B站/FCM 白名单放行）
agh_yaml_audit_upstream() {
  [ -r "$AGH_YAML" ] || { echo "skip|未检测到 AdGuardHome.yaml"; return 0; }
  local prof
  prof=$(agh_profile_get)
  awk -v prof="$prof" '
    BEGIN { in_dns=0; st=""; mode=""; timeout=""; has_doh=0; up_cnt=0; fb_cnt=0 }
    /^dns:[[:space:]]*(#.*)?$/ { in_dns=1; next }
    /^[A-Za-z0-9_-]+:/ { in_dns=0; st="" }
    !in_dns { next }
    /^[[:space:]]+upstream_mode:/ {
      s=$0; sub(/^[^:]+:[[:space:]]*/, "", s); sub(/[[:space:]]*#.*/, "", s); gsub(/["'\''[:space:]]/, "", s); mode=s; st=""; next
    }
    /^[[:space:]]+upstream_timeout:/ {
      s=$0; sub(/^[^:]+:[[:space:]]*/, "", s); sub(/[[:space:]]*#.*/, "", s); gsub(/["'\''[:space:]]/, "", s); timeout=s; st=""; next
    }
    /^[[:space:]]+upstream_dns:[[:space:]]*$/ { st="up"; next }
    /^[[:space:]]+fallback_dns:[[:space:]]*$/ { st="fb"; next }
    /^[[:space:]]+[A-Za-z0-9_-]+:/ { st=""; next }
    st == "up" && /^[[:space:]]+-[[:space:]]+/ {
      up_cnt++
      if ($0 ~ /(https:\/\/|tls:\/\/|quic:\/\/|h3:\/\/|sdns:\/\/)/) has_doh=1
      next
    }
    st == "fb" && /^[[:space:]]+-[[:space:]]+/ {
      fb_cnt++
      if ($0 ~ /(https:\/\/|tls:\/\/|quic:\/\/|h3:\/\/|sdns:\/\/)/) has_doh=1
      next
    }
    END {
      t_ok=0; t_sec=-1
      if (timeout ~ /^[0-9]+(\.[0-9]+)?s$/) {
        tv=timeout; sub(/s$/, "", tv); t_sec=tv + 0
      } else if (timeout ~ /^[0-9]+ms$/) {
        tv=timeout; sub(/ms$/, "", tv); t_sec=(tv + 0) / 1000.0
      }
      if (prof == "relaxed") {
        if (t_sec >= 1.6 && t_sec <= 2.2) t_ok=1
      } else {
        if (t_sec > 0 && t_sec <= 1.5) t_ok=1
      }
      if (has_doh) {
        printf "fail|含DoH/DoT有状态上游(切网易半开僵死), timeout=%s, mode=%s\n", (timeout==""?"默认":timeout), (mode==""?"默认":mode)
      } else if (!t_ok) {
        if (prof == "relaxed") {
          printf "fail|当前timeout=%s 与弱网宽容档(2.0s)不符, mode=%s\n", (timeout==""?"默认10s":timeout), (mode==""?"默认":mode)
        } else {
          printf "fail|超时%s过长或与极速档(1.2s)不符, mode=%s\n", (timeout==""?"默认10s":timeout), (mode==""?"默认":mode)
        }
      } else if (mode != "parallel") {
        printf "warn|非parallel并行模式(当前%s), timeout=%s\n", (mode==""?"load_balance":mode), timeout
      } else if (up_cnt < 2) {
        printf "warn|主上游少于2个(%d个), timeout=%s\n", up_cnt, timeout
      } else {
        plab=(prof=="relaxed" ? "弱网宽容" : "极速")
        printf "ok|纯UDP并行(%d主+%d备), timeout=%s (%s档)\n", up_cnt, fb_cnt, timeout, plab
      }
    }
  ' "$AGH_YAML" 2>/dev/null
}

agh_yaml_whitelist_audit() {
  [ -r "$AGH_YAML" ] || { echo "skip|未检测到 AdGuardHome.yaml"; return 0; }
  awk '
    BEGIN { in_ur=0; has_bili=0; has_mtalk=0 }
    /^user_rules:[[:space:]]*\[/ {
      if ($0 ~ /@@\|\|interface\.bilibili\.com\^/) has_bili=1
      if ($0 ~ /@@\|\|mtalk\.google\.com\^/) has_mtalk=1
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    in_ur && /@@\|\|interface\.bilibili\.com\^/ { has_bili=1 }
    in_ur && /@@\|\|mtalk\.google\.com\^/ { has_mtalk=1 }
    END {
      if (has_bili && has_mtalk) {
        print "ok|已放行 interface.bilibili.com 与 mtalk.google.com"
      } else {
        miss=""
        if (!has_bili) miss="interface.bilibili.com"
        if (!has_mtalk) miss=(miss=="" ? "mtalk.google.com" : miss "、mtalk.google.com")
        printf "warn|未放行 %s (可能被广告列表误拦)\n", miss
      }
    }
  ' "$AGH_YAML" 2>/dev/null
}

agh_yaml_repair() {
  [ -r "$AGH_YAML" ] || return 2
  local tmp="$RUN/.agh.yaml.tmp.$$"
  local target_to
  target_to=$(agh_target_timeout)
  awk -v t_to="$target_to" '
    BEGIN {
      in_dns=0; st=""; in_ur=0; seen_ur=0; seen_bili=0; seen_mtalk=0
      seen_mode=0; seen_to=0; seen_up=0; seen_fb=0; dns_ind="  "
    }
    function emit_dns_missing() {
      if (!in_dns) return
      if (!seen_mode) { print dns_ind "upstream_mode: parallel"; seen_mode=1 }
      if (!seen_to)   { print dns_ind "upstream_timeout: " t_to; seen_to=1 }
      if (!seen_up) {
        print dns_ind "upstream_dns:"
        print dns_ind "  - 223.5.5.5"
        print dns_ind "  - 119.29.29.29"
        print dns_ind "  - 223.6.6.6"
        seen_up=1
      }
      if (!seen_fb) {
        print dns_ind "fallback_dns:"
        print dns_ind "  - 1.12.12.12"
        seen_fb=1
      }
    }
    function emit_wl_rules() {
      if (in_ur) {
        if (!seen_bili) {
          print "  - '\''@@||interface.bilibili.com^'\''"
          seen_bili=1
        }
        if (!seen_mtalk) {
          print "  - '\''@@||mtalk.google.com^'\''"
          seen_mtalk=1
        }
      }
    }
    st == "skip_list" {
      if ($0 ~ /^[[:space:]]+-[[:space:]]/) next
      if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
      st=""
    }
    /^dns:[[:space:]]*(#.*)?$/ {
      emit_wl_rules(); in_ur=0; in_dns=1; print; next
    }
    /^user_rules:[[:space:]]*\[\][[:space:]]*(#.*)?$/ {
      emit_dns_missing(); in_dns=0; in_ur=0; seen_ur=1; seen_bili=1; seen_mtalk=1
      print "user_rules:"
      print "  - '\''@@||interface.bilibili.com^'\''"
      print "  - '\''@@||mtalk.google.com^'\''"
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ {
      emit_dns_missing(); in_dns=0; in_ur=1; seen_ur=1; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      emit_dns_missing(); in_dns=0
      emit_wl_rules(); in_ur=0
    }
    in_dns && /^[[:space:]]+[A-Za-z0-9_-]+:/ {
      match($0, /^[[:space:]]*/); dns_ind=substr($0, 1, RLENGTH)
    }
    in_dns && /^[[:space:]]+upstream_mode:/ {
      print dns_ind "upstream_mode: parallel"; seen_mode=1; next
    }
    in_dns && /^[[:space:]]+upstream_timeout:/ {
      print dns_ind "upstream_timeout: " t_to; seen_to=1; next
    }
    in_dns && /^[[:space:]]+upstream_dns:/ {
      print dns_ind "upstream_dns:"
      print dns_ind "  - 223.5.5.5"
      print dns_ind "  - 119.29.29.29"
      print dns_ind "  - 223.6.6.6"
      seen_up=1
      if ($0 ~ /^[[:space:]]+upstream_dns:[[:space:]]*(#.*)?$/) st="skip_list"
      next
    }
    in_dns && /^[[:space:]]+fallback_dns:/ {
      print dns_ind "fallback_dns:"
      print dns_ind "  - 1.12.12.12"
      seen_fb=1
      if ($0 ~ /^[[:space:]]+fallback_dns:[[:space:]]*(#.*)?$/) st="skip_list"
      next
    }
    in_ur && /@@\|\|interface\.bilibili\.com\^/ {
      seen_bili=1
    }
    in_ur && /@@\|\|mtalk\.google\.com\^/ {
      seen_mtalk=1
    }
    { print }
    END {
      emit_dns_missing()
      emit_wl_rules()
      if (!seen_ur) {
        print "user_rules:"
        print "  - '\''@@||interface.bilibili.com^'\''"
        print "  - '\''@@||mtalk.google.com^'\''"
      }
    }
  ' "$AGH_YAML" > "$tmp" 2>/dev/null
  if [ ! -s "$tmp" ]; then
    rm -f "$tmp" 2>/dev/null
    return 1
  fi
  if cmp -s "$tmp" "$AGH_YAML" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    return 3
  fi
  cp -a "$AGH_YAML" "/data/local/tmp/AdGuardHome.yaml.netguard.bak" 2>/dev/null
  cat "$tmp" > "$AGH_YAML" 2>/dev/null
  local rc=$?
  rm -f "$tmp" 2>/dev/null
  return "$rc"
}

_agh_ctl_cmd() {
  local act="$1"
  if [ -r "$AGH_MOD_SVC" ] && grep -q "aghctl" "$AGH_MOD_SVC" 2>/dev/null && [ -x "$AGH_CTL" ]; then
    "$AGH_CTL" "$act" </dev/null >/dev/null 2>&1 9>&-
  elif [ -x "$AGH_TOOL_LEGACY" ]; then
    "$AGH_TOOL_LEGACY" "$act" </dev/null >/dev/null 2>&1 9>&-
  elif [ -x "$AGH_CTL" ]; then
    "$AGH_CTL" "$act" </dev/null >/dev/null 2>&1 9>&-
  else
    return 1
  fi
}

agh_wait_ready() {
  local max_i="${1:-20}" i=0 p=0
  while [ "$i" -lt "$max_i" ]; do
    p=$(agh_pid)
    [ "$p" != "0" ] && agh_port_up && return 0
    sleep 0.5 2>/dev/null || sleep 1
    i=$(( i + 1 ))
  done
  return 1
}

agh_start_safe() {
  [ -f /data/adb/modules/AdGuardHome/disable ] && return 2
  _agh_ctl_cmd start || return 1
  agh_wait_ready 24
}

agh_stop_safe() {
  _agh_ctl_cmd stop || return 1
  local i=0
  while [ "$i" -lt 12 ]; do
    [ "$(agh_pid)" = "0" ] && return 0
    sleep 0.5 2>/dev/null || sleep 1
    i=$(( i + 1 ))
  done
  return 0
}

agh_restart_safe() {
  _agh_ctl_cmd stop || return 1
  sleep 1
  _agh_ctl_cmd start || return 1
  agh_wait_ready 24
}

agh_log_audit() {
  local blog="/data/adb/agh/bin.log"
  [ -r "$blog" ] || { echo "skip|未检测到 AGH 运行日志"; return 0; }
  tail -n 1000 "$blog" 2>/dev/null | awk '
    /\[error\]/ && /i\/o timeout/ {
      to++
      if ($0 ~ /read udp (172\.19\.|198\.18\.)/) tun++
    }
    END {
      to+=0; tun+=0
      if (tun > 0) {
        printf "warn|近1000行日志含 %d 次 TUN 倒灌超时(总超时%d), 建议点刷新连接\n", tun, to
      } else if (to >= 50) {
        printf "warn|近1000行日志记录 %d 次 UDP 超时(弱网可切 2.0s 宽容档)\n", to
      } else {
        printf "ok|近1000行日志平稳(超时 %d 次, 无 TUN 倒灌)\n", to
      }
    }
  '
}

_valid_domain() {
  local d="$1"
  [ -n "$d" ] || return 1
  [ "${#d}" -ge 3 ] && [ "${#d}" -le 128 ] || return 1
  case "$d" in
    *[!A-Za-z0-9._-]*) return 1 ;;
    .*|*.|-*|*-|*..*) return 1 ;;
    *.*) return 0 ;;
    *) return 1 ;;
  esac
}

do_wl_list() {
  [ -r "$AGH_YAML" ] || { echo '{"ok":0,"err":"未检测到 AdGuardHome.yaml","items":[]}'; return 1; }
  local items
  items=$(awk '
    BEGIN { in_ur=0; sep="" }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    !in_ur { next }
    {
      line=$0
      if (line ~ /@@\|\|[A-Za-z0-9._-]+\^/) {
        sub(/^.*@@\|\|/, "", line)
        sub(/\^.*$/, "", line)
        if (line != "" && !seen[line]) {
          seen[line]=1
          bi=(line=="interface.bilibili.com" || line=="mtalk.google.com") ? 1 : 0
          printf "%s{\"domain\":\"%s\",\"builtin\":%d}", sep, line, bi
          sep=","
        }
      }
    }
  ' "$AGH_YAML" 2>/dev/null)
  printf '{"ok":1,"items":[%s]}\n' "$items"
}

do_wl_add() {
  local raw="$1" dom=""
  dom=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
  if ! _valid_domain "$dom"; then
    echo '{"ok":0,"err":"域名格式非法，仅支持字母/数字/点/连字符"}'
    return 1
  fi
  [ -r "$AGH_YAML" ] || { echo '{"ok":0,"err":"未检测到 AdGuardHome.yaml"}'; return 1; }
  local rule="@@||${dom}^"
  if awk -v r="$rule" 'BEGIN{in_ur=0;f=0} /^user_rules:/{in_ur=1;next} /^[A-Za-z0-9_-]+:/{in_ur=0} in_ur && index($0, r)>0{f=1} END{exit !f}' "$AGH_YAML" 2>/dev/null; then
    printf '{"ok":1,"already":1,"domain":"%s","restarted":0}\n' "$dom"
    return 0
  fi
  local tmp="$RUN/.agh.wl.tmp.$$"
  awk -v r="$rule" '
    BEGIN { in_ur=0; seen_ur=0; added=0 }
    /^user_rules:[[:space:]]*\[\][[:space:]]*(#.*)?$/ {
      seen_ur=1; added=1
      print "user_rules:"
      print "  - '\''" r "'\''"
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ {
      in_ur=1; seen_ur=1; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      if (in_ur && !added) { print "  - '\''" r "'\''"; added=1 }
      in_ur=0
    }
    { print }
    END {
      if (in_ur && !added) { print "  - '\''" r "'\''"; added=1 }
      if (!seen_ur && !added) {
        print "user_rules:"
        print "  - '\''" r "'\''"
      }
    }
  ' "$AGH_YAML" > "$tmp" 2>/dev/null
  if [ ! -s "$tmp" ] || ! grep -q '^dns:' "$tmp" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    echo '{"ok":0,"err":"生成 YAML 失败，已中止写入"}'
    return 1
  fi
  cp -a "$AGH_YAML" "/data/local/tmp/AdGuardHome.yaml.netguard.bak" 2>/dev/null
  cat "$tmp" > "$AGH_YAML" 2>/dev/null
  local wrc=$?
  rm -f "$tmp" 2>/dev/null
  if [ "$wrc" != "0" ]; then
    echo '{"ok":0,"err":"写入 AdGuardHome.yaml 失败"}'
    return 1
  fi
  local rst=0
  if [ "$(agh_pid)" != "0" ]; then
    agh_restart_safe && rst=1
    sync_all >/dev/null 2>&1
  fi
  log_ev "WL" "added AGH whitelist $dom (restarted=$rst)"
  printf '{"ok":1,"already":0,"domain":"%s","restarted":%d}\n' "$dom" "$rst"
}

do_wl_del() {
  local raw="$1" dom=""
  dom=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
  if ! _valid_domain "$dom"; then
    echo '{"ok":0,"err":"域名格式非法"}'
    return 1
  fi
  if [ "$dom" = "interface.bilibili.com" ] || [ "$dom" = "mtalk.google.com" ]; then
    echo '{"ok":0,"err":"内置防断网保护白名单不可删除"}'
    return 1
  fi
  [ -r "$AGH_YAML" ] || { echo '{"ok":0,"err":"未检测到 AdGuardHome.yaml"}'; return 1; }
  local rule="@@||${dom}^"
  local tmp="$RUN/.agh.wl.tmp.$$"
  awk -v r="$rule" '
    BEGIN { in_ur=0 }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; print; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    in_ur && index($0, r) > 0 { next }
    { print }
  ' "$AGH_YAML" > "$tmp" 2>/dev/null
  if [ ! -s "$tmp" ] || ! grep -q '^dns:' "$tmp" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    echo '{"ok":0,"err":"生成 YAML 失败，已中止写入"}'
    return 1
  fi
  if cmp -s "$tmp" "$AGH_YAML" 2>/dev/null; then
    rm -f "$tmp" 2>/dev/null
    printf '{"ok":1,"removed":0,"domain":"%s","restarted":0}\n' "$dom"
    return 0
  fi
  cp -a "$AGH_YAML" "/data/local/tmp/AdGuardHome.yaml.netguard.bak" 2>/dev/null
  cat "$tmp" > "$AGH_YAML" 2>/dev/null
  local wrc=$?
  rm -f "$tmp" 2>/dev/null
  if [ "$wrc" != "0" ]; then
    echo '{"ok":0,"err":"写入 AdGuardHome.yaml 失败"}'
    return 1
  fi
  local rst=0
  if [ "$(agh_pid)" != "0" ]; then
    agh_restart_safe && rst=1
    sync_all >/dev/null 2>&1
  fi
  log_ev "WL" "removed AGH whitelist $dom (restarted=$rst)"
  printf '{"ok":1,"removed":1,"domain":"%s","restarted":%d}\n' "$dom" "$rst"
}

do_set_upstream() {
  local prof="$1"
  case "$prof" in
    fast|relaxed) ;;
    *) echo '{"ok":0,"err":"仅支持 fast(1.2s) 或 relaxed(2.0s)"}'; return 1 ;;
  esac
  echo "$prof" > "$AGH_PROFILE_FILE" 2>/dev/null
  local yrc=3 rst=0
  if [ -r "$AGH_YAML" ]; then
    agh_yaml_repair
    yrc=$?
    if [ "$yrc" = "0" ] && [ "$(agh_pid)" != "0" ]; then
      agh_restart_safe && rst=1
      sync_all >/dev/null 2>&1
    fi
  fi
  log_ev "CTRL" "switched AGH upstream profile=$prof (timeout=$(agh_target_timeout), yaml_rc=$yrc, restarted=$rst)"
  printf '{"ok":1,"profile":"%s","timeout":"%s","restarted":%d}\n' "$prof" "$(agh_target_timeout)" "$rst"
}

do_agh_ctrl() {
  local act="$1" rc=0 p=0 port_ok=0
  case "$act" in
    start)
      if [ -f /data/adb/modules/AdGuardHome/disable ]; then
        echo '{"ok":0,"action":"start","err":"AdGuardHome 模块在 KernelSU 中处于禁用状态，请先启用模块"}'
        return 1
      fi
      rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null
      agh_start_safe; rc=$?
      sync_all >/dev/null 2>&1
      ;;
    stop)
      agh_stop_safe; rc=$?
      sync_all >/dev/null 2>&1
      ;;
    restart)
      if [ -f /data/adb/modules/AdGuardHome/disable ]; then
        echo '{"ok":0,"action":"restart","err":"AdGuardHome 模块在 KernelSU 中处于禁用状态，请先启用模块"}'
        return 1
      fi
      rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null
      agh_restart_safe; rc=$?
      sync_all >/dev/null 2>&1
      ;;
    *)
      echo '{"ok":0,"err":"unknown agh action"}'
      return 1
      ;;
  esac
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  log_ev "CTRL" "AGH $act finished (rc=$rc, pid=$p, port=$port_ok)"
  printf '{"ok":%d,"action":"%s","agh_pid":%s,"agh_port":%d}\n' "$([ "$rc" = "0" ] && echo 1 || echo 0)" "$act" "$p" "$port_ok"
}

do_flush_conn() {
  [ "$(mode_get)" = "auto" ] && ensure_agh_direct_route
  flush_stale_agh_tun_sockets
  printf '{"ok":1,"killed":%d,"failed":%d}\n' "$LAST_FLUSH_KILLED" "$LAST_FLUSH_FAILED"
}

do_log_panel() {
  echo "=== NetGuard 最近事件 (最多 20 条) ==="
  if [ -s "$LOG_FILE" ]; then
    tail -n 20 "$LOG_FILE" 2>/dev/null
  else
    echo "(暂无事件)"
  fi
  echo ""
  echo "=== AGH 最近错误摘要 (最多 10 条) ==="
  if [ -r /data/adb/agh/bin.log ]; then
    local errs
    errs=$(tail -n 1000 /data/adb/agh/bin.log 2>/dev/null | grep '\[error\]' | tail -n 10)
    if [ -n "$errs" ]; then
      printf '%s\n' "$errs"
    else
      echo "(近 1000 行无错误记录)"
    fi
  else
    echo "(未检测到 /data/adb/agh/bin.log)"
  fi
}

netd_audit() {
  local dump broken_cnt
  dump=$(dumpsys dnsresolver 2>/dev/null)
  [ -n "$dump" ] || { echo "skip|无法读取 dnsresolver"; return 0; }
  broken_cnt=$(echo "$dump" | grep -c "BROKEN" 2>/dev/null)
  if [ "${broken_cnt:-0}" -gt 0 ]; then
    echo "fail|检测到 ${broken_cnt} 个 DNS 被标为 BROKEN (建议开关飞行模式)"
    return 0
  fi
  echo "ok|系统 DNS 评分正常，无 BROKEN"
}

fcm_audit() {
  local bad_v6=0 sock="" gms_lim=""
  if ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    bad_v6=$(ip6tables -w -t filter -S "$AGH_BLOCK6" 2>/dev/null | awk '
      /^-A / && /-j (REJECT|DROP)/ && !/--dport 53([[:space:]]|$)/ { c++ }
      END { print c+0 }
    ')
  fi
  if [ "${bad_v6:-0}" -gt 0 ]; then
    echo "fail|ip6tables ${AGH_BLOCK6} 含 ${bad_v6} 条非53端口拦截规则(可能误伤FCM)"
    return 0
  fi
  sock=$(ss -tnp 2>/dev/null | awk '/^ESTAB/ && /:(5228|5229|5230)[[:space:]]/ && /gms/ { print $5; exit }')
  gms_lim=$(dumpsys alarm 2>/dev/null | awk '
    /<GmsAlarmManager>/ { f=1; next }
    f && /isGmsNetWorkLimt/ {
      if ($0 ~ /true/) print "1"; else print "0"
      exit
    }
    f && /<[^>]+>/ { exit }
  ')
  if [ -n "$sock" ]; then
    local fam="IPv4"
    case "$sock" in
      \[*::ffff:*) fam="IPv4" ;;
      \[*:*) fam="IPv6" ;;
    esac
    echo "ok|GMS ${fam} 已直连 (${sock}), ip6tables 严守53端口边界"
  elif [ "$gms_lim" = "1" ]; then
    echo "warn|三星 GmsAlarmManager 正在限制 GMS 联网且 5228 未连接"
  else
    echo "warn|未检测到 GMS 5228 长连接(可能刚切网/待重连), ip6tables 边界正常"
  fi
}

do_doctor() {
  local ok_cnt=0 warn_cnt=0 fail_cnt=0 need_clash=0
  local items="" sep=""

  _add_item() {
    local id="$1" title="$2" st="$3" detail="$4"
    case "$st" in
      ok) ok_cnt=$(( ok_cnt + 1 )) ;;
      warn) warn_cnt=$(( warn_cnt + 1 )) ;;
      fail) fail_cnt=$(( fail_cnt + 1 )) ;;
    esac
    items="${items}${sep}{\"id\":\"${id}\",\"title\":\"${title}\",\"status\":\"${st}\",\"detail\":\"${detail}\"}"
    sep=","
  }

  # 1. 内核防倒灌路由 (17500 -> 24500 nop, v4 & v6)
  local mode p port_ok=0
  mode=$(mode_get)
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  if [ "$mode" != "auto" ]; then
    _add_item "uid0_route" "AGH 防倒灌路由" "warn" "当前为只读观测模式，未注入 17500/24500"
  elif ! ip_is_iproute2; then
    _add_item "uid0_route" "AGH 防倒灌路由" "fail" "ip 非 iproute2，无法维护策略路由"
  elif "$IP_BIN" rule show 2>/dev/null | grep -q "^24500:.*nop" && \
       "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
       ! "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*unresolved" && \
       "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^24500:.*nop" && \
       "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" && \
       ! "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*unresolved"; then
    _add_item "uid0_route" "AGH 防倒灌路由" "ok" "v4/v6 17500→24500 nop 常驻且无 unresolved"
  else
    _add_item "uid0_route" "AGH 防倒灌路由" "fail" "17500/24500 缺失或出现 unresolved 倒灌风险"
  fi

  # 2. 53 端口劫持与 tun+/NetCheck 豁免
  local h_on=0 h6_ok=1 tb=0 nc_ok=1 uids uid
  iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null && h_on=1
  if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null || h6_ok=0
  fi
  iptables -w -t nat -C "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null && tb=1
  uids=$(grep -E 'com\.google\.android\.captiveportallogin |com\.google\.android\.networkstack ' /data/system/packages.list 2>/dev/null | cut -d' ' -f2)
  [ -z "$uids" ] && uids="10173 1073"
  for uid in $uids; do
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    iptables -w -t nat -C "$AGH_CHAIN" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null || nc_ok=0
  done
  if [ "$port_ok" = "0" ] && [ "$h_on" = "1" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "fail" "AGH 已离线但劫持链仍挂载(会导致全机断网)"
  elif [ "$port_ok" = "0" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "warn" "AGH 未运行，当前直通无劫持"
  elif [ "$h_on" = "1" ] && [ "$h6_ok" = "1" ] && [ "$tb" = "1" ] && [ "$nc_ok" = "1" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "ok" "已挂载(v4/v6)且顶部含 tun+ 与 NetCheck 豁免"
  else
    _add_item "tun_bypass" "53 端口劫持与豁免" "fail" "劫持v4=${h_on} v6=${h6_ok} tun豁免=${tb} NetCheck=${nc_ok}"
  fi

  # 3. 双 inotifyd 监听器（含新版 aghctl 双路径）
  local agh_in=0 cl_in=0
  pgrep -f "on_agh.sh" >/dev/null 2>&1 && agh_in=1
  pgrep -f "on_clash.sh" >/dev/null 2>&1 && cl_in=1
  if [ "$agh_in" = "1" ] && [ "$cl_in" = "1" ]; then
    _add_item "listeners" "双 inotifyd 自动联动" "ok" "AGH(双路径) 与 Clash 监听器均在线"
  else
    _add_item "listeners" "双 inotifyd 自动联动" "fail" "监听器缺失 (AGH=${agh_in}, Clash=${cl_in})"
  fi

  # 4. AGH 上游模式与 Android 16 3s 红线对齐
  local up_res up_st="" up_dt=""
  up_res=$(agh_yaml_audit_upstream)
  IFS='|' read -r up_st up_dt <<EOF
$up_res
EOF
  _add_item "agh_upstream" "AGH 上游防僵死 (3s红线)" "${up_st:-skip}" "${up_dt:-$up_res}"

  # 5. AGH 关键白名单防误拦（B站接口 + Google FCM mtalk）
  local wl_res wl_st="" wl_dt=""
  wl_res=$(agh_yaml_whitelist_audit)
  IFS='|' read -r wl_st wl_dt <<EOF
$wl_res
EOF
  _add_item "agh_whitelist" "AGH 关键白名单 (B站/FCM)" "${wl_st:-skip}" "${wl_dt:-$wl_res}"

  # 6. Clash 串联补丁与防漂移（sniffer override-destination=false + geosite:cn + 无被墙DoH）
  if [ "$(integ_get)" != "on" ]; then
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "warn" "串联补丁未开启"
  elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "fail" "AGH 已在线但仍滞留 fallback 熔断态 (223.5.5.5)"
  elif ! active_profile; then
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "skip" "未检测到激活的 Clash 订阅"
  elif [ "$port_ok" = "0" ] && [ -f "$FLAG_FB" ]; then
    if is_profile_patched "223.5.5.5"; then
      _add_item "clash_patch" "Clash 串联与防死锁补丁" "warn" "AGH 离线，已自动熔断回退 223.5.5.5 防断网"
    else
      _add_item "clash_patch" "Clash 串联与防死锁补丁" "fail" "离线熔断态配置漂移，建议一键修复"
    fi
  elif is_profile_patched "$NS5591"; then
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "ok" "sniffer(无篡改)+geosite:cn+无被墙DoH 全部合规"
  else
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "fail" "订阅/override.json 存在漂移或旧版规则"
  fi

  # 7. Clash 内存配置是否过期（磁盘已补丁但运行中 Clash 未重启）
  if vpn_up; then
    if clash_is_stale; then
      need_clash=1
      _add_item "clash_reload" "Clash 内存配置同步" "warn" "磁盘配置新于运行中进程，需手动关开一次 Clash 生效"
    else
      _add_item "clash_reload" "Clash 内存配置同步" "ok" "运行中 Clash 已加载最新配置"
    fi
  else
    _add_item "clash_reload" "Clash 内存配置同步" "ok" "Clash 未运行，下次开启即加载最新配置"
  fi

  # 8. Android netd DNS 评分健康度
  local nd_res nd_st="" nd_dt=""
  nd_res=$(netd_audit)
  IFS='|' read -r nd_st nd_dt <<EOF
$nd_res
EOF
  _add_item "netd_health" "Android netd DNS 状态" "${nd_st:-skip}" "${nd_dt:-$nd_res}"

  # 9. KernelSU 模块 update 锁定标记
  if [ -f "$MODDIR/update" ]; then
    _add_item "ksu_update" "KernelSU 模块状态" "fail" "残留 update 标记会锁定管理器开关与按钮"
  else
    _add_item "ksu_update" "KernelSU 模块状态" "ok" "无 update 锁定残留"
  fi

  # 10. FCM 5228 直连与 ip6tables 边界（纯只读按需探针，零后台开销）
  local fcm_res fcm_st="" fcm_dt=""
  fcm_res=$(fcm_audit)
  IFS='|' read -r fcm_st fcm_dt <<EOF
$fcm_res
EOF
  _add_item "fcm_health" "FCM 5228 直连与 IPv6 边界" "${fcm_st:-skip}" "${fcm_dt:-$fcm_res}"

  # 11. AGH 近期超时与 TUN 倒灌健康遥测（仅扫描 bin.log 尾 1000 行，毫秒级只读）
  local lg_res lg_st="" lg_dt=""
  lg_res=$(agh_log_audit)
  IFS='|' read -r lg_st lg_dt <<EOF
$lg_res
EOF
  _add_item "agh_log_health" "AGH 近期超时与倒灌遥测" "${lg_st:-skip}" "${lg_dt:-$lg_res}"

  printf '{"ok":%d,"warn":%d,"fail":%d,"need_clash_restart":%d,"items":[%s]}\n' \
    "$ok_cnt" "$warn_cnt" "$fail_cnt" "$need_clash" "$items"
}

do_repair() {
  local fixed="" sep="" agh_need_restart=0 need_clash=0 fixed_cnt=0
  _add_fix() {
    fixed="${fixed}${sep}\"$1\""
    sep=","
    fixed_cnt=$(( fixed_cnt + 1 ))
  }

  # 1. 清理无待合并目录的残留 update 标记
  if [ -f "$MODDIR/update" ] && [ ! -d "/data/adb/modules_update/rmg_netguard" ]; then
    rm -f "$MODDIR/update" 2>/dev/null && _add_fix "已清理残留 update 锁定标记"
  fi

  # 2. 若当前为 observe，提醒保持模式；auto 模式下修复 17500/24500 路由 + 僵死 tun0 连接
  if [ "$(mode_get)" = "auto" ]; then
    if ip_is_iproute2; then
      local r_ok=1
      "$IP_BIN" rule show 2>/dev/null | grep -q "^24500:.*nop" || r_ok=0
      "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" || r_ok=0
      "$IP_BIN" rule show 2>/dev/null | grep -qE "^17500:.*unresolved" && r_ok=0
      "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^24500:.*nop" || r_ok=0
      "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*fwmark (0x0|0)/0x3ffff.*goto 24500" || r_ok=0
      "$IP_BIN" -6 rule show 2>/dev/null | grep -qE "^17500:.*unresolved" && r_ok=0
      if [ "$r_ok" = "0" ]; then
        ensure_agh_direct_route && _add_fix "已重建 v4/v6 17500→24500 防倒灌路由"
      fi
    fi
  fi

  # 3. 检查并修复 AGH AdGuardHome.yaml（纯 UDP 并行 1.2s + B站/FCM 关键白名单放行）
  if [ -r "$AGH_YAML" ]; then
    local up_res up_st="" up_dt="" wl_res wl_st="" wl_dt=""
    up_res=$(agh_yaml_audit_upstream)
    IFS='|' read -r up_st up_dt <<EOF
$up_res
EOF
    wl_res=$(agh_yaml_whitelist_audit)
    IFS='|' read -r wl_st wl_dt <<EOF
$wl_res
EOF
    if [ "$up_st" != "ok" ] || [ "$wl_st" != "ok" ]; then
      agh_yaml_repair
      local yrc=$?
      if [ "$yrc" = "0" ]; then
        agh_need_restart=1
        _add_fix "已修正 AGH 纯UDP并行($(agh_target_timeout))并放行B站/FCM(mtalk)白名单"
      fi
    fi
  fi

  # 4. 若 AGH 配置被修改且 AGH 正在运行，安全重启 AGH 使配置立即生效
  if [ "$agh_need_restart" = "1" ] && [ "$(agh_pid)" != "0" ]; then
    if agh_restart_safe; then
      _add_fix "已重启 AGH 使新上游与白名单生效"
    else
      _add_fix "AGH 重启超时，请检查 AGH 模块状态"
    fi
  fi

  # 5. 修复 53 端口劫持链（在线补全 v4/v6 挂载与 tun+/NetCheck；离线摘除残留劫持防断网）
  local p port_ok=0
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  if [ "$port_ok" = "1" ]; then
    rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null
    local need_ipt=0
    if agh_ipt_enabled && ! iptables -w -t nat -L "$AGH_CHAIN" >/dev/null 2>&1 && [ -x "$AGH_IPT_SCRIPT" ]; then
      "$AGH_IPT_SCRIPT" enable </dev/null >/dev/null 2>&1 9>&-
      need_ipt=1
    fi
    iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null || need_ipt=1
    if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
      ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null || need_ipt=1
    fi
    iptables -w -t nat -C "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null || need_ipt=1
    ensure_tun_bypass
    if [ "$(mode_get)" = "auto" ]; then
      ensure_agh_attached
    fi
    [ "$need_ipt" = "1" ] && _add_fix "已补全 53 端口劫持(v4/v6)与 tun+/NetCheck 豁免"
  else
    if iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null || ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; then
      do_detach >/dev/null
      _add_fix "AGH 离线，已自动摘除残留劫持链防止断网"
    fi
  fi

  # 6. 自愈双 inotifyd 监听器
  local need_in=0 _ap=""
  if [ -r "$RUN/inotify.pid" ]; then
    read -r _ap < "$RUN/inotify.pid" 2>/dev/null
  fi
  if ! pgrep -f "on_agh.sh" >/dev/null 2>&1; then
    need_in=1
  elif [ -d /data/adb/modules/AdGuardHome ] && [ -n "$_ap" ] && [ -r "/proc/$_ap/cmdline" ] && ! grep -q "/data/adb/modules/AdGuardHome" "/proc/$_ap/cmdline" 2>/dev/null; then
    need_in=1
  fi
  pgrep -f "on_clash.sh" >/dev/null 2>&1 || need_in=1
  if [ "$need_in" = "1" ] && [ "$(mode_get)" = "auto" ]; then
    ensure_listeners
    _add_fix "已恢复双 inotifyd 自动联动监听器"
  fi

  # 7. 修复 Clash 串联补丁（sniffer override-destination=false + geosite:cn + override.json 去被墙DoH）
  if [ "$(integ_get)" = "on" ] && active_profile; then
    if [ "$port_ok" = "1" ] && { [ -f "$FLAG_FB" ] || ! is_profile_patched; }; then
      local had_fb=0
      [ -f "$FLAG_FB" ] && had_fb=1
      if patch_clash "$NS5591"; then
        rm -f "$FLAG_FB" 2>/dev/null
        if [ "$PATCH_CHANGED" = "1" ] || [ "$had_fb" = "1" ]; then
          _add_fix "已脱离 fallback 并重新注入 Clash 串联与防死锁补丁"
        fi
      fi
    elif [ "$port_ok" = "0" ] && [ ! -f "$FLAG_FB" ]; then
      if patch_clash "223.5.5.5"; then
        touch "$FLAG_FB" 2>/dev/null
        _add_fix "AGH 离线，已切换 Clash 至 223.5.5.5 熔断兜底"
      fi
    fi
  elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
    rm -f "$FLAG_FB" 2>/dev/null
    _add_fix "已清除滞留 fallback 标记"
  fi

  # 8. 检测运行中的 Clash 是否需要手动开关一次以重载内存配置
  if clash_is_stale; then
    need_clash=1
  fi

  log_ev "REPAIR" "one-click repair finished (fixed=$fixed_cnt, need_clash_restart=$need_clash)"
  printf '{"fixed_cnt":%d,"need_clash_restart":%d,"fixed":[%s]}\n' "$fixed_cnt" "$need_clash" "$fixed"
}

do_status() {
  # 纯只读观测：绝不复活已停用/已禁用(disable)的服务或改写内核规则
  local p port_ok=0 v_up=0 h_on=0 tun_bypass=0 uid0_route=0 patched="no" c_stale=0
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
  local exp_ns="$NS5591"
  [ "$port_ok" = "0" ] && [ -f "$FLAG_FB" ] && exp_ns="223.5.5.5"
  if is_profile_patched "$exp_ns"; then patched="yes"; fi
  if clash_is_stale; then c_stale=1; fi
  local ver="v3.4.0" agh_prof agh_dis=0
  agh_prof=$(agh_profile_get)
  [ -f /data/adb/modules/AdGuardHome/disable ] && agh_dis=1
  if [ -r "$MODDIR/module.prop" ]; then
    local pv
    pv=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2)
    [ -n "$pv" ] && ver="$pv"
  fi
  printf '{"version":"%s","mode":"%s","vpn":%d,"vpn_if":"%s","hijack":%d,"tun_bypass":%d,"uid0_route":%d,"agh_pid":%s,"agh_port":%d,"agh_profile":"%s","agh_disabled":%d,"integ":"%s","patched":"%s","fallback":%d,"clash_stale":%d}\n' \
    "$ver" "$(mode_get)" "$v_up" "$VPN_IF" "$h_on" "$tun_bypass" "$uid0_route" "$p" "$port_ok" "$agh_prof" "$agh_dis" "$(integ_get)" "$patched" "$([ -f "$FLAG_FB" ] && echo 1 || echo 0)" "$c_stale"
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
  doctor)     do_doctor ;;
  repair)     with_lock do_repair ;;
  stop)       with_lock do_stop ;;
  detach)     with_lock do_detach_manual ;;
  attach)     with_lock do_attach ;;
  mode_auto)  rm -f "$FLAG_MANUAL_DETACH" 2>/dev/null; echo auto > "$MODE_FILE"; with_lock sync_all; echo "OK: mode=auto" ;;
  mode_obs)   echo observe > "$MODE_FILE"; with_lock clear_agh_direct_route; echo "OK: mode=observe" ;;
  integ_on)   with_lock do_integ_on ;;
  integ_off)  with_lock do_integ_off ;;
  agh_start)  with_lock do_agh_ctrl start ;;
  agh_stop)   with_lock do_agh_ctrl stop ;;
  agh_restart) with_lock do_agh_ctrl restart ;;
  set_upstream) with_lock do_set_upstream "$2" ;;
  flush_conn) with_lock do_flush_conn ;;
  wl_list)    do_wl_list ;;
  wl_add)     with_lock do_wl_add "$2" ;;
  wl_del)     with_lock do_wl_del "$2" ;;
  log_panel)  do_log_panel ;;
  log)        tail -n 30 "$LOG_FILE" 2>/dev/null ;;
  *)          echo "Usage: netguard.sh {sync_rules|refresh_clash_watch|status|doctor|repair|stop|detach|attach|mode_auto|mode_obs|integ_on|integ_off|agh_start|agh_stop|agh_restart|set_upstream|flush_conn|wl_list|wl_add|wl_del|log_panel|log}"; exit 1 ;;
esac
