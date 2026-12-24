#!/system/bin/sh
# ng_agh_diag.sh — RMG NetGuard v3.4.2 AGH YAML审计修复/白名单/11项体检与控制 (sourced by netguard.sh)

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
  ng_has_listener "on_agh.sh" && agh_in=1
  ng_has_listener "on_clash.sh" && cl_in=1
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

  # 6. Clash 串联补丁与防漂移（sniffer override-destination=false + geosite:cn/category-ads-all + AGH重写入直连 + 0.0.0.0/32 no-resolve）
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
    _add_item "clash_patch" "Clash 串联与防死锁补丁" "ok" "sniffer(无篡改)+geosite(cn/ads)+AGH重写直连+无被墙DoH 全部合规"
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
  _ap=$(ng_alive_pidfile "$RUN/inotify.pid" "on_agh.sh") || _ap=""
  if ! ng_has_listener "on_agh.sh"; then
    need_in=1
  elif [ -d /data/adb/modules/AdGuardHome ] && [ -n "$_ap" ] && [ -r "/proc/$_ap/cmdline" ] && ! grep -q "/data/adb/modules/AdGuardHome" "/proc/$_ap/cmdline" 2>/dev/null; then
    need_in=1
  fi
  ng_has_listener "on_clash.sh" || need_in=1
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
  local ver="v3.4.2" agh_prof agh_dis=0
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

(return 0 2>/dev/null) || { echo "ng_agh_diag.sh must be sourced by netguard.sh"; exit 1; }
