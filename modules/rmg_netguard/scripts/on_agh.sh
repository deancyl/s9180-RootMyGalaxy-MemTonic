#!/system/bin/sh
# inotifyd 回调参数: $1=事件 $2=目录 $3=文件名
unset ASH_STANDALONE
MODDIR="${0%/*}"
case "$MODDIR" in */scripts) MODDIR="${MODDIR%/scripts}" ;; *) MODDIR="/data/adb/modules/rmg_netguard" ;; esac

[ "$3" = "agh.pid" ] || exit 0

if [ "$1" = "d" ]; then
  exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "$1"
fi

# 读取 block_ipv6_dns 配置，确保 IPv4/IPv6 链均创建完毕后再注入 -o tun+
blk_v6="true"
if [ -r /data/adb/agh/settings.conf ]; then
  _v=$(grep '^block_ipv6_dns=' /data/adb/agh/settings.conf 2>/dev/null | head -n 1 | cut -d= -f2)
  [ -n "$_v" ] && blk_v6="$_v"
fi

i=0
while [ "$i" -lt 40 ]; do
  [ -f /data/adb/agh/agh.pid ] || [ -f /data/adb/agh/bin/agh.pid ] || exit 0
  if grep -q ":15D7 " /proc/net/udp /proc/net/udp6 2>/dev/null && \
     iptables -w -t nat -L ADGUARD_REDIRECT_DNS >/dev/null 2>&1; then
    if [ "$blk_v6" = "true" ]; then
      ip6tables -w -t filter -L ADGUARD_BLOCK_DNS >/dev/null 2>&1 && break
    else
      break
    fi
  fi
  sleep 0.5
  i=$(( i + 1 ))
done

[ -f /data/adb/agh/agh.pid ] || [ -f /data/adb/agh/bin/agh.pid ] || exit 0
exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_agh_change "$1"
