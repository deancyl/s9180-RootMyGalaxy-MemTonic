#!/system/bin/sh
# Clash Meta inotifyd 回调: $1=事件 $2=目录 $3=文件名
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
    exec sh "$MODDIR/scripts/netguard.sh" on_clash_change "$3:$1"
    ;;
  service.xml)
    sleep 0.3
    exec sh "$MODDIR/scripts/netguard.sh" on_clash_change "prefs:$1"
    ;;
  config.yaml|override.json)
    # 依赖 .lock 阻止自身写入导致的递归回调；真实一致性由 netguard.sh 内部 is_profile_patched() 判定
    [ -d "$MODDIR/run/.lock" ] && exit 0
    sleep 0.5
    exec sh "$MODDIR/scripts/netguard.sh" on_clash_change "$3:$1"
    ;;
  *)
    # 处理 imported/<uuid> 新建配置目录场景：同步补丁并异步刷新 clash_inotify 监听列表
    case "$2" in
      */imported)
        sleep 0.8
        sh "$MODDIR/scripts/netguard.sh" on_clash_change "newprofile:$3" >/dev/null 2>&1
        [ "$1" = "n" ] && (sleep 0.5; sh "$MODDIR/scripts/netguard.sh" refresh_clash_watch >/dev/null 2>&1) &
        exit 0
        ;;
    esac
    ;;
esac
exit 0
