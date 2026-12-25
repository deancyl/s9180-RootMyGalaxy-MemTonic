#!/system/bin/sh
# ng_core.sh — RMG NetGuard v3.4.3 核心日志/锁/状态与AGH进程探测 (sourced by netguard.sh)

_json_esc() {
  printf '%s' "$1" | tr -d '\r' | tr '\n\t' '  ' | awk '{
    gsub(/\\/, "\\\\\\\\")
    gsub(/"/, "\\\"")
    printf "%s", $0
  }'
}

cmdline_has() {
  local pid="$1" needle="$2"
  [ -n "$pid" ] && [ -n "$needle" ] || return 1
  [ -r "/proc/$pid/cmdline" ] || return 1
  tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null | grep -Fq -- "$needle"
}

log_ev() {
  echo "$(date '+%Y-%m-%d %H:%M:%S') [$1] $2" >> "$LOG_FILE"
  local n tmp="$LOG_FILE.tmp.$$"
  n=$(grep -c '' "$LOG_FILE" 2>/dev/null)
  if [ "${n:-0}" -gt 150 ]; then
    tail -n 100 "$LOG_FILE" > "$tmp" 2>/dev/null && mv "$tmp" "$LOG_FILE" 2>/dev/null || rm -f "$tmp" 2>/dev/null
  fi
  return 0
}

ng_pid_starttime() {
  [ -r "/proc/$1/stat" ] && awk '{sub(/^[0-9]+ \(.*\) /,""); print $20}' "/proc/$1/stat" 2>/dev/null
}

ng_write_pidfile() {
  local pf="$1" p="$2" st=""
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  st=$(ng_pid_starttime "$p")
  if [ -n "$st" ]; then
    echo "${p}:${st}" > "$pf" 2>/dev/null
  else
    echo "$p" > "$pf" 2>/dev/null
  fi
}

ng_alive_pidfile() {
  local pf="$1" pat="$2" raw="" p="" rec="" cur=""
  [ -r "$pf" ] || return 1
  IFS= read -r raw < "$pf" 2>/dev/null
  [ -n "$raw" ] || return 1
  p="${raw%%:*}"
  case "$p" in ''|*[!0-9]*) return 1 ;; esac
  [ -r "/proc/$p/cmdline" ] || return 1
  cmdline_has "$p" "$pat" || return 1
  case "$raw" in
    *:*)
      rec="${raw#*:}"
      cur=$(ng_pid_starttime "$p")
      [ -n "$rec" ] && [ "$cur" = "$rec" ] || return 1
      ;;
  esac
  echo "$p"
  return 0
}

ng_matches_listener() {
  local pid="$1" script="$2" raw="" a="" b="" n=0 tok=""
  [ -r "/proc/$pid/cmdline" ] || return 1
  raw=$(tr '\0' '\n' < "/proc/$pid/cmdline" 2>/dev/null) || return 1
  while IFS= read -r tok; do
    n=$(( n + 1 ))
    if [ "$n" -eq 1 ]; then a="$tok"
    elif [ "$n" -eq 2 ]; then b="$tok"; break
    fi
  done <<EOF
$raw
EOF
  case "$a" in
    inotifyd|*/inotifyd) ;;
    *) return 1 ;;
  esac
  case "$b" in
    "$MODDIR/scripts/$script"|*/rmg_netguard/scripts/"$script") return 0 ;;
    *) return 1 ;;
  esac
}

ng_has_listener() {
  local script="$1" cands="" p=""
  cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$script" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
  for p in $cands; do
    ng_matches_listener "$p" "$script" && return 0
  done
  return 1
}

# ps 单次粗筛 + tr '\0' '\n' 精确校验 argv[0]/argv[1]（兼容 toybox awk，耗时 <100ms）
kill_verified_ng() {
  local pat="$1" sig="${2:-TERM}" base="${1##*/}" cands="" p="" raw="" a="" b="" n=0 tok=""
  [ -n "$pat" ] || return 0
  cands=$(ps -A -o PID,ARGS 2>/dev/null | awk -v pat="$base" 'index($0, pat) && $1 ~ /^[0-9]+$/ {print $1}')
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
    case "$base" in
      on_agh.sh|on_clash.sh)
        case "$a" in inotifyd|*/inotifyd) ;; *) continue ;; esac
        ;;
      *)
        case "$a" in sh|*/sh|mksh|*/mksh|bash|*/bash) ;; *) continue ;; esac
        ;;
    esac
    case "$b" in
      "$MODDIR/scripts/$base"|*/rmg_netguard/scripts/"$base")
        kill -s "$sig" "$p" 2>/dev/null || kill -"$sig" "$p" 2>/dev/null
        ;;
    esac
  done
}

with_lock() {
  if command -v flock >/dev/null 2>&1; then
    [ -d "$LOCK_DIR" ] && rmdir "$LOCK_DIR" 2>/dev/null
    (
      local i=0
      while ! flock -xn 9 2>/dev/null; do
        if sleep 0.1 2>/dev/null; then
          i=$(( i + 1 ))
        else
          sleep 1
          i=$(( i + 10 ))
        fi
        [ "$i" -ge 200 ] && return 1
      done
      "$@"
    ) 9>"$LOCK_FILE"
    return $?
  fi
  local i=0
  while ! mkdir "$LOCK_DIR" 2>/dev/null; do
    if sleep 0.2 2>/dev/null; then
      i=$(( i + 1 ))
    else
      sleep 1
      i=$(( i + 5 ))
    fi
    if [ "$i" -ge 100 ]; then
      rm -rf "$LOCK_DIR" 2>/dev/null
      mkdir "$LOCK_DIR" 2>/dev/null || return 1
      break
    fi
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

(return 0 2>/dev/null) || { echo "ng_core.sh must be sourced by netguard.sh"; exit 1; }
