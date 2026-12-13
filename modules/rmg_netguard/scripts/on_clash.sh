#!/system/bin/sh
# Clash Meta inotifyd 回调: $1=事件 $2=目录 $3=文件名
unset ASH_STANDALONE
MODDIR="${0%/*}"
case "$MODDIR" in */scripts) MODDIR="${MODDIR%/scripts}" ;; *) MODDIR="/data/adb/modules/rmg_netguard" ;; esac

case "$3" in
  service_running.lock)
    if [ "$1" = "n" ]; then
      # 等待 VpnService 与 netd 建立 tun0 接口后再对齐规则
      i=0
      while [ "$i" -lt 8 ]; do
        for _d in /sys/class/net/tun[0-9]*; do
          [ -e "$_d" ] && break 2
        done
        sleep 0.3
        i=$(( i + 1 ))
      done
    else
      sleep 0.4
    fi
    exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_clash_change "$3:$1"
    ;;
  service.xml)
    sleep 0.3
    exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_clash_change "prefs:$1"
    ;;
  config.yaml|override.json)
    # 依赖 patch_clash() 写入的时间戳抑制自身写盘触发的递归回调；真实一致性由 is_profile_patched() 判定
    if [ -r "$MODDIR/run/.patch_ts" ]; then
      _pts=""; read -r _pts < "$MODDIR/run/.patch_ts" 2>/dev/null
      _now=$(date +%s 2>/dev/null)
      case "${_pts}:${_now}" in [0-9]*:[0-9]*)
        [ $(( _now - _pts )) -le 1 ] && exit 0
        ;;
      esac
    fi
    sleep 0.5
    exec /system/bin/sh "$MODDIR/scripts/netguard.sh" on_clash_change "$3:$1"
    ;;
  *)
    # 处理 imported/<uuid> 新建配置目录场景：同步补丁并异步刷新 clash_inotify 监听列表
    case "$2" in
      */imported)
        sleep 0.8
        /system/bin/sh "$MODDIR/scripts/netguard.sh" on_clash_change "newprofile:$3" >/dev/null 2>&1
        [ "$1" = "n" ] && (sleep 0.5; /system/bin/sh "$MODDIR/scripts/netguard.sh" refresh_clash_watch >/dev/null 2>&1) &
        exit 0
        ;;
    esac
    ;;
esac
exit 0
