#!/system/bin/sh
unset ASH_STANDALONE
if [ -z "${_RMG_MKSH:-}" ] && [ -x /system/bin/sh ]; then
  export _RMG_MKSH=1
  exec /system/bin/sh "$0" "$@"
fi
MODDIR="${0%/*}"
[ "$MODDIR" = "$0" ] && MODDIR="/data/adb/modules/rmg_netguard"
RUN="$MODDIR/run"
BKDIR="$RUN/backups"
META_PKG="com.github.metacubex.clash.meta"
IP_BIN="/system/bin/ip"
[ -x "$IP_BIN" ] || IP_BIN="ip"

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
  fi
done
pkill -f "on_agh.sh" 2>/dev/null
pkill -f "on_clash.sh" 2>/dev/null
pkill -f "rmg_netguard/scripts/netguard.sh" 2>/dev/null

# 移除本模块注入的所有 -o tun+、NetCheck UID 绕过与 pref 15900/17500/24500 规则
iptables -w -t nat -D ADGUARD_REDIRECT_DNS -o tun+ -j RETURN 2>/dev/null
ip6tables -w -t filter -D ADGUARD_BLOCK_DNS -o tun+ -j RETURN 2>/dev/null
ip6tables -w -t nat -D ADGUARD_REDIRECT_DNS6 -o tun+ -j RETURN 2>/dev/null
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
