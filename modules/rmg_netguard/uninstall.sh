#!/system/bin/sh
unset ASH_STANDALONE
if [ -z "${_RMG_MKSH:-}" ] && [ -x /system/bin/sh ]; then
  export _RMG_MKSH=1
  exec /system/bin/sh "$0" "$@"
fi
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="."
MODDIR=$(CDPATH= cd -- "$MODDIR" 2>/dev/null && pwd)
[ -n "$MODDIR" ] || MODDIR="/data/adb/modules/rmg_netguard"
RUN="$MODDIR/run"
BKDIR="$RUN/backups"
META_PKG="com.github.metacubex.clash.meta"
IP_BIN="/system/bin/ip"
[ -x "$IP_BIN" ] || IP_BIN="ip"

_ng_kill_by_pidfile() {
  local pf="$1" pat="$2" raw="" p="" rec="" cur=""
  [ -r "$pf" ] || return 0
  IFS= read -r raw < "$pf" 2>/dev/null
  p="${raw%%:*}"
  case "$p" in ''|*[!0-9]*) return 0 ;; esac
  if [ -r "/proc/$p/cmdline" ] && tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null | grep -Fq -- "$pat"; then
    case "$raw" in
      *:*)
        rec="${raw#*:}"
        cur=$(awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$p/stat" 2>/dev/null)
        [ -n "$rec" ] && [ "$cur" = "$rec" ] && kill "$p" 2>/dev/null
        ;;
      *) kill "$p" 2>/dev/null ;;
    esac
  fi
}

_ng_kill_proc() {
  local kind="$1" target="$2" cands="" p="" raw="" a="" b="" n=0 tok=""
  cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$target" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for p in $cands; do
    [ "$p" = "$$" ] || [ "$p" = "${PPID:-0}" ] && continue
    [ -r "/proc/$p/cmdline" ] || continue
    raw=$(tr '\0' '\n' < "/proc/$p/cmdline" 2>/dev/null) || continue
    a=""; b=""; n=0
    while IFS= read -r tok; do
      n=$(( n + 1 ))
      if [ "$n" -eq 1 ]; then a="$tok"
      elif [ "$n" -eq 2 ]; then b="$tok"; break
      fi
    done <<EOF
$raw
EOF
    if [ "$kind" = "inotifyd" ]; then
      case "$a" in inotifyd|*/inotifyd) ;; *) continue ;; esac
    else
      case "$a" in sh|*/sh|mksh|*/mksh|bash|*/bash) ;; *) continue ;; esac
    fi
    case "$b" in "$MODDIR/scripts/$target"|*/rmg_netguard/scripts/"$target") kill "$p" 2>/dev/null ;; esac
  done
}

for pair in "inotify.pid:on_agh.sh" "clash_inotify.pid:on_clash.sh"; do
  _ng_kill_by_pidfile "$RUN/${pair%%:*}" "${pair#*:}"
done
_ng_kill_proc inotifyd "on_agh.sh"
_ng_kill_proc inotifyd "on_clash.sh"
_ng_kill_proc sh "netguard.sh"

# 移除本模块注入的所有 -o tun+、非 tun+ extra_if、NetCheck UID 绕过与 pref 15900/17500/24500 规则
iptables -w -t nat -D ADGUARD_REDIRECT_DNS -o tun+ -j RETURN 2>/dev/null
ip6tables -w -t filter -D ADGUARD_BLOCK_DNS -o tun+ -j RETURN 2>/dev/null
ip6tables -w -t nat -D ADGUARD_REDIRECT_DNS6 -o tun+ -j RETURN 2>/dev/null
if iptables -w -t nat -L ADGUARD_REDIRECT_DNS >/dev/null 2>&1; then
  for _if in $(iptables -w -t nat -S ADGUARD_REDIRECT_DNS 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
    iptables -w -t nat -D ADGUARD_REDIRECT_DNS -o "$_if" -j RETURN 2>/dev/null
  done
fi
if ip6tables -w -t filter -L ADGUARD_BLOCK_DNS >/dev/null 2>&1; then
  for _if in $(ip6tables -w -t filter -S ADGUARD_BLOCK_DNS 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
    ip6tables -w -t filter -D ADGUARD_BLOCK_DNS -o "$_if" -j RETURN 2>/dev/null
  done
fi
if ip6tables -w -t nat -L ADGUARD_REDIRECT_DNS6 >/dev/null 2>&1; then
  for _if in $(ip6tables -w -t nat -S ADGUARD_REDIRECT_DNS6 2>/dev/null | awk '$1=="-A" && $3=="-o" && $5=="-j" && $6=="RETURN" && $4!="tun+" {print $4}'); do
    ip6tables -w -t nat -D ADGUARD_REDIRECT_DNS6 -o "$_if" -j RETURN 2>/dev/null
  done
fi
_uids=$(grep -E 'com\.google\.android\.captiveportallogin |com\.google\.android\.networkstack ' /data/system/packages.list 2>/dev/null | cut -d' ' -f2)
[ -z "$_uids" ] && _uids="10173 1073"
for _u in $_uids; do
  case "$_u" in ''|*[!0-9]*) continue ;; esac
  iptables -w -t nat -D ADGUARD_REDIRECT_DNS -m owner --uid-owner "$_u" -j RETURN 2>/dev/null
  ip6tables -w -t filter -D ADGUARD_BLOCK_DNS -m owner --uid-owner "$_u" -j RETURN 2>/dev/null
  ip6tables -w -t nat -D ADGUARD_REDIRECT_DNS6 -m owner --uid-owner "$_u" -j RETURN 2>/dev/null
done
_c=0
for _pr in 15900 17500 24500; do
  while "$IP_BIN" rule show 2>/dev/null | grep -q "^${_pr}:"; do
    "$IP_BIN" rule del pref "$_pr" 2>/dev/null || break
    _c=$(( _c + 1 )); [ "$_c" -ge 15 ] && break
  done
  while "$IP_BIN" -6 rule show 2>/dev/null | grep -q "^${_pr}:"; do
    "$IP_BIN" -6 rule del pref "$_pr" 2>/dev/null || break
    _c=$(( _c + 1 )); [ "$_c" -ge 30 ] && break
  done
done

# 还原 Clash 活动配置与 override.json 备份并通知 Clash Meta 重新加载
[ -f "$BKDIR/override.json.orig" ] && [ -f "/data/data/$META_PKG/files/clash/override.json" ] && \
  cat "$BKDIR/override.json.orig" > "/data/data/$META_PKG/files/clash/override.json"
for orig in "$BKDIR"/*.yaml.orig; do
  [ -f "$orig" ] || continue
  uuid=${orig##*/}; uuid=${uuid%.yaml.orig}
  tgt="/data/data/$META_PKG/files/imported/$uuid/config.yaml"
  if [ -f "$tgt" ] && grep -qE "127\.0\.0\.1:5591|IP-CIDR,0\.0\.0\.0/32,REJECT" "$tgt"; then
    cat "$orig" > "$tgt"
    am broadcast -a "${META_PKG}.intent.action.PROFILE_CHANGED" --es uuid "$uuid" -p "$META_PKG" >/dev/null 2>&1
  fi
done

rm -rf "$RUN" 2>/dev/null
exit 0
