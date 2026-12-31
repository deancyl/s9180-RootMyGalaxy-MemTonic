#!/system/bin/sh
# ng_agh_diag.sh — RMG NetGuard v3.5.1 AGH YAML审计修复/白名单/11项体检与真·一键全栈修复 (sourced by netguard.sh)

# 核心 4：AGH 上游配置体检与一键修复（纯 UDP 并行 + 档位联动：fast=1.2s / relaxed=2.0s + B站/FCM 白名单放行）
agh_yaml_audit_upstream() {
  [ -r "$AGH_YAML" ] || { echo "skip|未检测到 AdGuardHome.yaml"; return 0; }
  local prof
  prof=$(agh_profile_get)
  awk -v prof="$prof" '
    BEGIN { in_dns=0; st=""; mode=""; timeout=""; has_doh=0; up_cnt=0; fb_cnt=0; up_ali=0; up_tx=0; up_other=0 }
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
      u=$0
      sub(/^[[:space:]]+-[[:space:]]+/, "", u)
      sub(/[[:space:]]*#.*/, "", u)
      gsub(/["'\''[:space:]]/, "", u)
      sub(/:53$/, "", u)
      if (u == "223.5.5.5" || u == "223.6.6.6") up_ali=1
      else if (u == "119.29.29.29" || u == "119.28.28.28" || u == "1.12.12.12" || u == "120.53.53.53") up_tx=1
      else if (u != "") up_other=1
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
      vendor_cnt = up_ali + up_tx + up_other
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
      } else if (vendor_cnt < 2) {
        printf "warn|主上游同属单一厂商(易并发限速齐超时), timeout=%s，建议一键切跨厂商并行\n", timeout
      } else {
        plab=(prof=="relaxed" ? "弱网宽容" : "极速")
        printf "ok|跨厂商纯UDP并行(%d主+%d备), timeout=%s (%s档)\n", up_cnt, fb_cnt, timeout, plab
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
      in_ur=0; next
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
  local target_to target_fto
  target_to=$(agh_target_timeout)
  target_fto=$([ "$(agh_profile_get)" = "relaxed" ] && echo "1.5s" || echo "1s")
  awk -v t_to="$target_to" -v t_fto="$target_fto" '
    BEGIN {
      in_dns=0; st=""; in_ur=0; seen_ur=0; seen_bili=0; seen_mtalk=0
      seen_mode=0; seen_to=0; seen_fto=0; seen_up=0; seen_fb=0; dns_ind=""
    }
    function dns_i() { return (dns_ind != "" ? dns_ind : "  ") }
    function emit_dns_missing() {
      if (!in_dns) return
      di=dns_i()
      if (!seen_mode) { print di "upstream_mode: parallel"; seen_mode=1 }
      if (!seen_to)   { print di "upstream_timeout: " t_to; seen_to=1 }
      if (!seen_fto)  { print di "fastest_timeout: " t_fto; seen_fto=1 }
      if (!seen_up) {
        print di "upstream_dns:"
        print di "  - 223.5.5.5"
        print di "  - 119.29.29.29"
        seen_up=1
      }
      if (!seen_fb) {
        print di "fallback_dns:"
        print di "  - 223.6.6.6"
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
    function expand_inline_ur(line,   inner, n, i, tok, q) {
      inner=line
      sub(/^user_rules:[[:space:]]*\[/, "", inner)
      sub(/\][[:space:]]*(#.*)?$/, "", inner)
      print "user_rules:"
      n=split(inner, arr, ",")
      for (i=1; i<=n; i++) {
        tok=arr[i]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
        if ((substr(tok,1,1)=="'\''" && substr(tok,length(tok),1)=="'\''") ||
            (substr(tok,1,1)=="\"" && substr(tok,length(tok),1)=="\"")) {
          tok=substr(tok, 2, length(tok)-2)
        }
        if (tok == "") continue
        if (tok == "@@||interface.bilibili.com^") seen_bili=1
        if (tok == "@@||mtalk.google.com^") seen_mtalk=1
        q="\x27"
        gsub(/\x27/, "\x27\x27", tok)
        print "  - " q tok q
      }
    }
    st == "skip_list" {
      if ($0 ~ /^[[:space:]]+-[[:space:]]/) next
      if ($0 ~ /^[[:space:]]*(#.*)?$/) { print; next }
      st=""
    }
    /^dns:[[:space:]]*(#.*)?$/ {
      emit_wl_rules(); in_ur=0; in_dns=1; dns_ind=""; print; next
    }
    /^user_rules:[[:space:]]*\[.*\][[:space:]]*(#.*)?$/ {
      emit_dns_missing(); in_dns=0; in_ur=1; seen_ur=1
      expand_inline_ur($0)
      emit_wl_rules(); in_ur=0
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ {
      emit_dns_missing(); in_dns=0; in_ur=1; seen_ur=1; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      emit_dns_missing(); in_dns=0
      emit_wl_rules(); in_ur=0
    }
    in_dns && dns_ind == "" && /^[[:space:]]+[A-Za-z0-9_-]+:/ {
      match($0, /^[[:space:]]*/); dns_ind=substr($0, 1, RLENGTH)
    }
    in_dns && /^[[:space:]]+upstream_mode:/ {
      print dns_i() "upstream_mode: parallel"; seen_mode=1; next
    }
    in_dns && /^[[:space:]]+upstream_timeout:/ {
      print dns_i() "upstream_timeout: " t_to; seen_to=1; next
    }
    in_dns && /^[[:space:]]+fastest_timeout:/ {
      print dns_i() "fastest_timeout: " t_fto; seen_fto=1; next
    }
    in_dns && /^[[:space:]]+upstream_dns:/ {
      di=dns_i()
      print di "upstream_dns:"
      print di "  - 223.5.5.5"
      print di "  - 119.29.29.29"
      seen_up=1
      if ($0 ~ /^[[:space:]]+upstream_dns:[[:space:]]*(#.*)?$/) st="skip_list"
      next
    }
    in_dns && /^[[:space:]]+fallback_dns:/ {
      di=dns_i()
      print di "fallback_dns:"
      print di "  - 223.6.6.6"
      seen_fb=1
      if ($0 ~ /^[[:space:]]+fallback_dns:[[:space:]]*(#.*)?$/) st="skip_list"
      next
    }
    in_ur && /^[[:space:]]+-[[:space:]]+(""|'\'''\'')[[:space:]]*(#.*)?$/ {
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
  if [ "$(agh_pid)" != "0" ]; then
    _agh_ctl_cmd stop >/dev/null 2>&1 || true
    local i=0
    while [ "$i" -lt 12 ]; do
      [ "$(agh_pid)" = "0" ] && break
      sleep 0.5 2>/dev/null || sleep 1
      i=$(( i + 1 ))
    done
  fi
  sleep 1
  _agh_ctl_cmd start || return 1
  agh_wait_ready 24
}

agh_log_audit() {
  local blog="${1:-/data/adb/agh/bin.log}"
  local now_str="${2:-$(date '+%Y/%m/%d %H:%M:%S')}"
  local rep_ts="0"
  if [ -r "$AGH_LOG_REPAIRED_TS" ]; then
    read -r rep_ts < "$AGH_LOG_REPAIRED_TS" 2>/dev/null
    case "$rep_ts" in ''|*[!0-9]*) rep_ts="0" ;; esac
  fi
  [ -r "$blog" ] || { echo "skip|未检测到 AGH 运行日志"; return 0; }
  tail -n 1000 "$blog" 2>/dev/null | awk -v now_str="$now_str" -v rep_ts="$rep_ts" '
    function days_from_civil(y, m, d,   era, yoe, doy, doe) {
      y -= (m <= 2) ? 1 : 0
      era = int((y >= 0 ? y : y - 399) / 400)
      yoe = y - era * 400
      doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
      doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
      return era * 146097 + doe - 719468
    }
    function parse_ts(s,   a, dt, tm, y, mo, d, h, mi, sec) {
      if (split(s, a, " ") < 2) return -1
      if (split(a[1], dt, "/") != 3) return -1
      if (split(a[2], tm, ":") < 3) return -1
      y = dt[1] + 0; mo = dt[2] + 0; d = dt[3] + 0
      h = tm[1] + 0; mi = tm[2] + 0; sec = int(tm[3] + 0)
      return days_from_civil(y, mo, d) * 86400 + h * 3600 + mi * 60 + sec
    }
    BEGIN {
      now_ep = parse_ts(now_str)
      cut_ep = now_ep - 1800
      if (rep_ts + 0 > cut_ep) cut_ep = rep_ts + 0
      to_recent = 0; to_old = 0; tun_recent = 0; uniq_min = 0; uniq_sec = 0
    }
    /\[error\]/ && /i\/o timeout/ {
      ts_ep = -1
      if (match($0, /^[0-9][0-9][0-9][0-9]\/[0-9][0-9]\/[0-9][0-9] [0-9][0-9]:[0-9][0-9]:[0-9][0-9]/)) {
        ts_txt = substr($0, RSTART, RLENGTH)
        ts_ep = parse_ts(ts_txt)
      }
      if (now_ep > 0 && ts_ep > 0 && ts_ep <= cut_ep) {
        to_old++
        next
      }
      to_recent++
      mk = substr($0, 1, 16)
      sk = substr($0, 1, 19)
      if (!seen_m[mk]++) uniq_min++
      if (!seen_s[sk]++) uniq_sec++
      if ($0 ~ /read udp (172\.19\.|198\.18\.)/) tun_recent++
    }
    END {
      if (tun_recent > 0) {
        printf "warn|近30m含 %d 次 TUN 倒灌超时(总%d条/%d分钟), 可一键修复清僵死连接\n", tun_recent, to_recent, uniq_min
      } else if (uniq_min >= 3 || uniq_sec >= 20) {
        printf "warn|近30m活跃超时 %d 条(%d个分钟/%d秒, 可一键修复/自愈或切 2.0s 宽容档)\n", to_recent, uniq_min, uniq_sec
      } else if (to_recent > 0) {
        printf "ok|近30m仅瞬时尖峰 %d 条(%d分钟, 历史/已自愈%d条已忽略)\n", to_recent, uniq_min, to_old
      } else {
        printf "ok|近30m无超时(历史/已自愈%d条已忽略, 无 TUN 倒灌)\n", to_old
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
  local items sep="" dom bi
  items=$(awk '
    BEGIN { in_ur=0 }
    function emit_matches(s,   m, d) {
      while (match(s, /@@\|\|[A-Za-z0-9._-]+\^/)) {
        m = substr(s, RSTART, RLENGTH)
        d = substr(m, 5, length(m) - 5)
        if (d != "" && !seen[d]) {
          seen[d] = 1
          print d
        }
        s = substr(s, RSTART + RLENGTH)
      }
    }
    /^user_rules:[[:space:]]*\[/ {
      emit_matches($0)
      in_ur = 0
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    !in_ur { next }
    {
      s = $0
      sub(/#.*$/, "", s)
      emit_matches(s)
    }
  ' "$AGH_YAML" 2>/dev/null)
  printf '{"ok":1,"items":['
  for dom in $items; do
    bi=0
    case "$dom" in
      interface.bilibili.com|mtalk.google.com) bi=1 ;;
    esac
    printf '%s{"domain":"%s","builtin":%d}' "$sep" "$(_json_esc "$dom")" "$bi"
    sep=","
  done
  printf ']}\n'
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
  if awk -v r="$rule" '
    BEGIN { in_ur=0; f=0 }
    /^user_rules:[[:space:]]*\[/ { if (index($0, r)>0) f=1; in_ur=0; next }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    in_ur && index($0, r)>0 { f=1 }
    END { exit !f }
  ' "$AGH_YAML" 2>/dev/null; then
    printf '{"ok":1,"already":1,"domain":"%s","restarted":0}\n' "$(_json_esc "$dom")"
    return 0
  fi
  local tmp="$RUN/.agh.wl.tmp.$$"
  awk -v r="$rule" '
    BEGIN { in_ur=0; seen_ur=0; added=0 }
    function expand_inline_ur(line,   inner, n, i, tok, q) {
      inner=line
      sub(/^user_rules:[[:space:]]*\[/, "", inner)
      sub(/\][[:space:]]*(#.*)?$/, "", inner)
      print "user_rules:"
      n=split(inner, arr, ",")
      for (i=1; i<=n; i++) {
        tok=arr[i]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
        if ((substr(tok,1,1)=="'\''" && substr(tok,length(tok),1)=="'\''") ||
            (substr(tok,1,1)=="\"" && substr(tok,length(tok),1)=="\"")) {
          tok=substr(tok, 2, length(tok)-2)
        }
        if (tok == "") continue
        if (tok == r) added=1
        q="\x27"
        gsub(/\x27/, "\x27\x27", tok)
        print "  - " q tok q
      }
      if (!added) { print "  - '\''" r "'\''"; added=1 }
    }
    /^user_rules:[[:space:]]*\[.*\][[:space:]]*(#.*)?$/ {
      seen_ur=1; in_ur=0
      expand_inline_ur($0)
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ {
      in_ur=1; seen_ur=1; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      if (in_ur && !added) { print "  - '\''" r "'\''"; added=1 }
      in_ur=0
    }
    in_ur && /^[[:space:]]+-[[:space:]]+(""|'\'''\'')[[:space:]]*(#.*)?$/ {
      next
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
  printf '{"ok":1,"already":0,"domain":"%s","restarted":%d}\n' "$(_json_esc "$dom")" "$rst"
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
    function expand_inline_del(line,   inner, n, i, tok, q) {
      inner=line
      sub(/^user_rules:[[:space:]]*\[/, "", inner)
      sub(/\][[:space:]]*(#.*)?$/, "", inner)
      print "user_rules:"
      n=split(inner, arr, ",")
      for (i=1; i<=n; i++) {
        tok=arr[i]
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", tok)
        if ((substr(tok,1,1)=="'\''" && substr(tok,length(tok),1)=="'\''") ||
            (substr(tok,1,1)=="\"" && substr(tok,length(tok),1)=="\"")) {
          tok=substr(tok, 2, length(tok)-2)
        }
        if (tok == "" || tok == r) continue
        q="\x27"
        gsub(/\x27/, "\x27\x27", tok)
        print "  - " q tok q
      }
    }
    /^user_rules:[[:space:]]*\[.*\][[:space:]]*(#.*)?$/ {
      in_ur=0
      expand_inline_del($0)
      next
    }
    /^user_rules:[[:space:]]*(#.*)?$/ { in_ur=1; print; next }
    /^[A-Za-z0-9_-]+:/ { in_ur=0 }
    in_ur && /^[[:space:]]+-[[:space:]]+(""|'\'''\'')[[:space:]]*(#.*)?$/ { next }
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
    printf '{"ok":1,"removed":0,"domain":"%s","restarted":0}\n' "$(_json_esc "$dom")"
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
  printf '{"ok":1,"removed":1,"domain":"%s","restarted":%d}\n' "$(_json_esc "$dom")" "$rst"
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

NETD_BAD_TR=""
netd_audit() {
  NETD_BAD_TR=""
  local dump broken_cnt low_info
  dump=$(dumpsys dnsresolver 2>/dev/null)
  [ -n "$dump" ] || { echo "skip|无法读取 dnsresolver"; return 0; }
  broken_cnt=$(echo "$dump" | grep -c "BROKEN" 2>/dev/null)
  if [ "${broken_cnt:-0}" -gt 0 ]; then
    NETD_BAD_TR=$(echo "$dump" | tr -d '\r' | awk '
      /^[[:space:]]*NetId:[[:space:]]*[0-9]+/ { cur_tr="" }
      /TransportType:/ {
        if ($0 ~ /WIFI/) cur_tr="wifi"
        else if ($0 ~ /CELLULAR/) cur_tr="cellular"
        else if ($0 ~ /VPN/) cur_tr="vpn"
        else cur_tr=""
      }
      /BROKEN/ {
        if (cur_tr != "" && !seen[cur_tr]++) {
          if (out != "") out = out " "
          out = out cur_tr
        }
      }
      END { print out }
    ' 2>/dev/null)
    echo "fail|检测到 ${broken_cnt} 个 DNS 被标为 BROKEN${NETD_BAD_TR:+ (链路:${NETD_BAD_TR})}"
    return 0
  fi
  local low_parsed=""
  low_parsed=$(echo "$dump" | tr -d '\r' | awk '
    /^[[:space:]]*NetId:[[:space:]]*[0-9]+/ { cur_tr="" }
    /TransportType:/ {
      if ($0 ~ /WIFI/) cur_tr="wifi"
      else if ($0 ~ /CELLULAR/) cur_tr="cellular"
      else if ($0 ~ /VPN/) cur_tr="vpn"
      else cur_tr=""
    }
    /score\{[0-9.]+\}/ && /s\)[[:space:]]+score\{/ {
      s = $0
      age = -1; sc = 100
      if (match(s, /[0-9]+s\)[[:space:]]+score\{/)) {
        t = substr(s, RSTART, RLENGTH)
        sub(/s\).*/, "", t)
        age = t + 0
      }
      if (match(s, /score\{[0-9.]+\}/)) {
        t = substr(s, RSTART + 6, RLENGTH - 7)
        sc = t + 0
      }
      if (age >= 0 && age <= 1800 && sc < 70) {
        ip = $1
        info = info ip "(" sprintf("%.1f", sc) ") "
        if (cur_tr != "" && !seen[cur_tr]++) {
          if (trs != "") trs = trs " "
          trs = trs cur_tr
        }
      }
    }
    END {
      if (info != "") {
        sub(/[[:space:]]+$/, "", info)
        print trs "|" info
      }
    }
  ' 2>/dev/null)
  if [ -n "$low_parsed" ]; then
    NETD_BAD_TR="${low_parsed%%|*}"
    low_info="${low_parsed#*|}"
    echo "warn|近30m存在低分 DNS 节点: ${low_info}${NETD_BAD_TR:+ (链路:${NETD_BAD_TR})}"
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
  sock=$(ss -H -n -t -p 2>/dev/null | awk '$1=="ESTAB" && $5 ~ /:(5228|5229|5230)$/ && /gms/ { print $5; exit }')
  gms_lim=$(dumpsys alarm 2>/dev/null | awk '
    /<GmsAlarmManager>/ { f=1; next }
    f && /isGmsNetWorkLimt/ {
      if ($0 ~ /true/) print "1"; else print "0"
      exit
    }
    f && /<[^>]+>/ { exit }
  ')
  if [ -n "$sock" ]; then
    if fcm_is_stuck_on_cell; then
      echo "warn|FCM 滞留蜂窝 (${sock})，当前默认网络为 Wi-Fi，点「一键全栈修复」可安全迁回 Wi-Fi"
      return 0
    fi
    local fam="IPv4"
    case "$sock" in
      \[::ffff:*|::ffff:*) fam="IPv4" ;;
      \[*:*|*:*:*) fam="IPv6" ;;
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
    items="${items}${sep}{\"id\":\"$(_json_esc "$id")\",\"title\":\"$(_json_esc "$title")\",\"status\":\"$(_json_esc "$st")\",\"detail\":\"$(_json_esc "$detail")\"}"
    sep=","
  }

  # 1. 内核防倒灌路由 (17500 -> 24500 nop, v4 & v6)
  local mode p port_ok=0
  mode=$(mode_get)
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1
  if [ "$mode" != "auto" ]; then
    _add_item "uid0_route" "AGH 防倒灌路由" "skip" "当前为只读观测模式，未注入 17500/24500"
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

  # 2. 53 端口劫持与 tun+/NetCheck 豁免（同时校验 v4/v6）
  local h_on=0 h6_on=0 h6_ok=1 tb=0 tb6=1 nc_ok=1 nc6_ok=1 uids uid
  iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null && h_on=1
  if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
    ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null && h6_on=1 || h6_ok=0
    ip6tables -w -t filter -C "$AGH_BLOCK6" -o tun+ -j RETURN 2>/dev/null || tb6=0
  fi
  iptables -w -t nat -C "$AGH_CHAIN" -o tun+ -j RETURN 2>/dev/null && tb=1
  uids=$(grep -E 'com\.google\.android\.captiveportallogin |com\.google\.android\.networkstack ' /data/system/packages.list 2>/dev/null | cut -d' ' -f2)
  [ -z "$uids" ] && uids="10173 1073"
  for uid in $uids; do
    case "$uid" in ''|*[!0-9]*) continue ;; esac
    iptables -w -t nat -C "$AGH_CHAIN" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null || nc_ok=0
    if agh_block_v6_enabled && ip6tables -w -t filter -L "$AGH_BLOCK6" >/dev/null 2>&1; then
      ip6tables -w -t filter -C "$AGH_BLOCK6" -m owner --uid-owner "$uid" -j RETURN 2>/dev/null || nc6_ok=0
    fi
  done
  if [ "$port_ok" = "0" ] && { [ "$h_on" = "1" ] || [ "$h6_on" = "1" ]; }; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "fail" "AGH 已离线但劫持链仍挂载(v4=${h_on}, v6=${h6_on}，会导致断网)"
  elif [ "$port_ok" = "0" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "warn" "AGH 未运行，当前直通无劫持"
  elif [ "$mode" != "auto" ] && [ "$h_on" = "0" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "skip" "只读观测模式，未强制挂载劫持"
  elif [ "$h_on" = "1" ] && [ "$h6_ok" = "1" ] && [ "$tb" = "1" ] && [ "$tb6" = "1" ] && [ "$nc_ok" = "1" ] && [ "$nc6_ok" = "1" ]; then
    _add_item "tun_bypass" "53 端口劫持与豁免" "ok" "已挂载(v4/v6)且顶部含 tun+ 与 NetCheck 豁免"
  else
    _add_item "tun_bypass" "53 端口劫持与豁免" "fail" "劫持v4=${h_on} v6=${h6_ok} tun+=${tb}/${tb6} NetCheck=${nc_ok}/${nc6_ok}"
  fi

  # 3. 双 inotifyd 监听器（含新版 aghctl 双路径）
  local agh_in=0 cl_in=0
  ng_has_listener "on_agh.sh" && agh_in=1
  ng_has_listener "on_clash.sh" && cl_in=1
  if [ "$mode" != "auto" ] && { [ "$agh_in" = "0" ] || [ "$cl_in" = "0" ]; }; then
    _add_item "listeners" "双 inotifyd 自动联动" "skip" "只读观测模式，未要求监听器在线 (AGH=${agh_in}, Clash=${cl_in})"
  elif [ "$agh_in" = "1" ] && [ "$cl_in" = "1" ]; then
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

  # 7. Clash 内存配置是否过期（磁盘已补丁但运行中 Clash 未重载）
  if vpn_up; then
    if clash_is_stale; then
      need_clash=1
      _add_item "clash_reload" "Clash 内存配置同步" "warn" "磁盘配置/override.json 新于运行中 Clash，点「一键全栈修复」可无痛自动重载"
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

_doc_counts() {
  local dj=""
  dj=$(do_doctor 2>/dev/null | tail -n 1)
  local okc warnc failc
  okc=$(printf '%s\n' "$dj" | sed -n 's/.*"ok":\([0-9]*\).*/\1/p' | head -n 1)
  warnc=$(printf '%s\n' "$dj" | sed -n 's/.*"warn":\([0-9]*\).*/\1/p' | head -n 1)
  failc=$(printf '%s\n' "$dj" | sed -n 's/.*"fail":\([0-9]*\).*/\1/p' | head -n 1)
  echo "${okc:-0} ${warnc:-0} ${failc:-0}"
}

_stamp_agh_log_repaired() {
  local now_str="" ep=""
  now_str=$(date '+%Y/%m/%d %H:%M:%S')
  ep=$(awk -v now_str="$now_str" '
    function days_from_civil(y, m, d,   era, yoe, doy, doe) {
      y -= (m <= 2) ? 1 : 0
      era = int((y >= 0 ? y : y - 399) / 400)
      yoe = y - era * 400
      doy = int((153 * (m + (m > 2 ? -3 : 9)) + 2) / 5) + d - 1
      doe = yoe * 365 + int(yoe / 4) - int(yoe / 100) + doy
      return era * 146097 + doe - 719468
    }
    BEGIN {
      if (split(now_str, a, " ") >= 2 && split(a[1], dt, "/") == 3 && split(a[2], tm, ":") >= 3) {
        print days_from_civil(dt[1]+0, dt[2]+0, dt[3]+0) * 86400 + (tm[1]+0) * 3600 + (tm[2]+0) * 60 + int(tm[3]+0)
      }
    }
  ')
  [ -n "$ep" ] && echo "$ep" > "$AGH_LOG_REPAIRED_TS" 2>/dev/null
}

do_repair() {
  local fixed="" fsep="" fixed_cnt=0
  local verified="" vsep=""
  local manual="" msep=""
  local agh_need_restart=0 need_clash=0
  local b_ok b_warn b_fail a_ok a_warn a_fail
  read -r b_ok b_warn b_fail <<EOF
$(_doc_counts)
EOF
  _add_fix() {
    fixed="${fixed}${fsep}\"$(_json_esc "$1")\""
    fsep=","
    fixed_cnt=$(( fixed_cnt + 1 ))
  }
  _add_ver() {
    verified="${verified}${vsep}\"$(_json_esc "$1")\""
    vsep=","
  }
  _add_man() {
    manual="${manual}${msep}\"$(_json_esc "$1")\""
    msep=","
  }
  _restore_netguard_rules() {
    if [ "$(mode_get)" = "auto" ]; then
      ensure_agh_direct_route
      ensure_tun_bypass
      [ ! -f "$FLAG_MANUAL_DETACH" ] && ensure_agh_attached
    fi
  }

  local mode agh_dis=0
  mode=$(mode_get)
  [ -f /data/adb/modules/AdGuardHome/disable ] && agh_dis=1

  # 9. ksu_update：孤立 update 直接删；存在 modules_update/rmg_netguard 按热合并标准安全合并
  if [ -f "$MODDIR/update" ]; then
    local mu="/data/adb/modules_update/rmg_netguard"
    if [ ! -d "$mu" ]; then
      rm -f "$MODDIR/update" 2>/dev/null && _add_fix "已清理孤立的 update 锁定标记"
    else
      if cp -a "$mu/." "$MODDIR/" 2>/dev/null && rm -rf "$mu" "$MODDIR/update" 2>/dev/null; then
        chmod 0755 "$MODDIR" "$MODDIR/scripts" "$MODDIR/webroot" 2>/dev/null
        chmod 0755 "$MODDIR"/*.sh "$MODDIR/scripts"/*.sh 2>/dev/null
        chmod 0644 "$MODDIR/module.prop" "$MODDIR/webroot"/* 2>/dev/null
        chown -R 0:0 "$MODDIR" 2>/dev/null
        command -v chcon >/dev/null 2>&1 && chcon -R u:object_r:system_file:s0 "$MODDIR" 2>/dev/null
        # 仅终止旧 inotifyd 监听（严禁调用 hotinstall.sh/service.sh 误杀自身），交由第 3 项原位拉起新监听
        kill_verified_ng "rmg_netguard/scripts/on_agh.sh" TERM
        kill_verified_ng "rmg_netguard/scripts/on_clash.sh" TERM
        _add_fix "已安全热合并 modules_update 并解除 update 开关锁（稍后原位刷新监听）"
      else
        _add_man "modules_update 热合并失败，请重启设备完成模块更新"
      fi
    fi
  fi

  # 1. uid0_route：auto 模式下修复 17500/24500 路由
  if [ "$mode" != "auto" ]; then
    _add_man "当前为只读观测模式 (observe)，跳过路由/劫持/监听器自动修改"
  elif ! ip_is_iproute2; then
    _add_man "系统 ip 命令非 iproute2，无法维护 17500/24500 策略路由"
  else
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

  # 4 & 5. agh_upstream / agh_whitelist：配置修复 + AGH 意外离线自动拉起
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
        _add_fix "已修正 AGH 跨厂商纯UDP双主(223.5.5.5+119.29.29.29, $(agh_target_timeout))并补齐 B站/FCM 白名单"
      fi
    fi
  fi

  local p port_ok=0
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1

  if [ "$agh_dis" = "1" ]; then
    _add_man "AdGuardHome 模块已在 KernelSU 中被禁用，已保持 Clash 223.5.5.5 防断网兜底"
  elif [ "$port_ok" = "0" ] && [ "$mode" = "auto" ]; then
    if agh_start_safe; then
      p=$(agh_pid)
      [ "$p" != "0" ] && agh_port_up && port_ok=1
      if [ "$port_ok" = "1" ]; then
        agh_need_restart=0
        _add_fix "AGH 意外离线，已自动拉起 AdGuardHome (PID $p)"
      fi
    else
      _add_man "尝试自动启动 AGH 失败，请检查 AGH 模块日志"
    fi
  elif [ "$agh_need_restart" = "1" ] && [ "$p" != "0" ]; then
    if agh_restart_safe; then
      _restore_netguard_rules
      _add_fix "已安全重启 AGH 使新上游与白名单立即生效"
    else
      _add_man "AGH 重启超时，请检查 AGH 模块状态"
    fi
  fi

  # 2. tun_bypass：修复 53 端口劫持链（仅 auto 模式挂载，避免 observe 模式误打假日志）
  if [ "$port_ok" = "1" ]; then
    if [ "$mode" = "auto" ]; then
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
      ensure_agh_attached
      [ "$need_ipt" = "1" ] && _add_fix "已补全 53 端口劫持(v4/v6)与 tun+/NetCheck 豁免"
    fi
  else
    if iptables -w -t nat -C OUTPUT -j "$AGH_CHAIN" 2>/dev/null || ip6tables -w -t filter -C OUTPUT -j "$AGH_BLOCK6" 2>/dev/null; then
      do_detach >/dev/null
      _add_fix "AGH 离线，已自动摘除残留劫持链防止断网"
    fi
  fi

  # 3. listeners：自愈双 inotifyd，且当 Clash 订阅目录数与监听不匹配时自动 refresh_clash_watch
  if [ "$mode" = "auto" ]; then
    local need_in=0 _ap="" _cp=""
    _ap=$(ng_alive_pidfile "$RUN/inotify.pid" "on_agh.sh") || _ap=""
    if ! ng_has_listener "on_agh.sh"; then
      need_in=1
    elif [ -d /data/adb/modules/AdGuardHome ] && [ -n "$_ap" ] && ! cmdline_has "$_ap" "/data/adb/modules/AdGuardHome"; then
      need_in=1
    fi
    ng_has_listener "on_clash.sh" || need_in=1
    if [ "$need_in" = "1" ]; then
      ensure_listeners
      _add_fix "已恢复双 inotifyd 自动联动监听器"
    fi
    _cp=$(ng_alive_pidfile "$RUN/clash_inotify.pid" "on_clash.sh") || _cp=""
    if [ -n "$_cp" ] && [ -d "$META_IMPORT" ]; then
      local miss_dir=0 _pdir
      for _pdir in "$META_IMPORT"/*; do
        [ -d "$_pdir" ] || continue
        if ! cmdline_has "$_cp" "$_pdir"; then
          miss_dir=1; break
        fi
      done
      if [ "$miss_dir" = "1" ]; then
        refresh_clash_watch
        _add_fix "已刷新 Clash 订阅目录 inotifyd 监听列表"
      fi
    fi
  fi

  # 6. clash_patch：修复 Clash 串联补丁
  if [ "$(integ_get)" != "on" ]; then
    _add_man "Clash 串联补丁当前处于关闭态，如需联动广告过滤请先开启串联"
  elif active_profile; then
    if [ "$port_ok" = "1" ] && { [ -f "$FLAG_FB" ] || ! is_profile_patched "$NS5591"; }; then
      local had_fb=0
      [ -f "$FLAG_FB" ] && had_fb=1
      if patch_clash "$NS5591" && is_profile_patched "$NS5591"; then
        rm -f "$FLAG_FB" 2>/dev/null
        if [ "$PATCH_CHANGED" = "1" ] || [ "$had_fb" = "1" ]; then
          _add_fix "已脱离 fallback 并重新注入 Clash 串联与防死锁补丁"
        fi
      fi
    elif [ "$port_ok" = "0" ] && { [ ! -f "$FLAG_FB" ] || ! is_profile_patched "223.5.5.5"; }; then
      if patch_clash "223.5.5.5"; then
        touch "$FLAG_FB" 2>/dev/null
        _add_fix "AGH 离线，已切换/修复 Clash 至 223.5.5.5 熔断兜底"
      fi
    fi
  elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
    rm -f "$FLAG_FB" 2>/dev/null
    _add_fix "已清除滞留 fallback 标记"
  fi

  # 7. clash_reload：若真 stale 且 VPN 在线，直接无痛热重载 Clash（STOP_CLASH -> START_CLASH）
  if vpn_up && clash_is_stale; then
    if clash_reload_safe; then
      _add_fix "已无痛自动重载 Clash 内存配置 (ExternalControlActivity)"
      _add_ver "Clash 配置同步复检通过，tun0 已恢复"
    else
      need_clash=1
      _add_man "Clash 自动重载未完全确认，建议手动关开一次 Clash"
    fi
  fi

  # 10. fcm_health：自动清除 ip6tables 非 53 越界规则 + 僵死 5228 清理与唤醒
  local fcm_res fcm_st="" fcm_dt=""
  fcm_res=$(fcm_audit)
  IFS='|' read -r fcm_st fcm_dt <<EOF
$fcm_res
EOF
  if [ "$fcm_st" != "ok" ] && [ "$fcm_st" != "skip" ]; then
    fcm_repair_ip6_and_wake
    if [ "$LAST_FCM_DEL" = "1" ] && [ "$fcm_st" = "fail" ]; then
      _add_fix "已精准删除 ip6tables ${AGH_BLOCK6} 中非 53 端口违规拦截规则"
    fi
    if [ "$LAST_FCM_MIGRATED" = "1" ]; then
      _add_fix "已将滞留蜂窝的 FCM 5228 长连接安全迁回 Wi-Fi"
    elif [ "$LAST_FCM_SKIP_UNREACH" = "1" ]; then
      _add_man "当前 Wi-Fi 出口无法直连 mtalk.google.com:5228，已保留蜂窝推送防断联"
    elif [ "$LAST_FCM_WOKE" = "1" ]; then
      _add_fix "已清理半开/旧 5228 连接并发送 GMS FCM 安全唤醒广播"
    fi
    if [ "$LAST_FCM_SKIP_UNREACH" != "1" ]; then
      local fcm_after fcm_ast="" fcm_adt=""
      fcm_after=$(fcm_audit)
      IFS='|' read -r fcm_ast fcm_adt <<EOF
$fcm_after
EOF
      if [ "$fcm_ast" = "ok" ]; then
        _add_ver "FCM 复检通过: $fcm_adt"
      else
        _add_man "FCM 复检仍未直连: $fcm_adt"
      fi
    fi
  fi

  # 8. netd_health & 11. agh_log_health：真修复（定向刷新异常链路/双阶段探活/重启后补回 tun+ 豁免/水位线）
  local nd_res nd_st="" nd_dt="" lg_res lg_st="" lg_dt="" bounced_once=0
  NETD_BAD_TR=""
  nd_res=$(netd_audit)
  IFS='|' read -r nd_st nd_dt <<EOF
$nd_res
EOF
  lg_res=$(agh_log_audit)
  IFS='|' read -r lg_st lg_dt <<EOF
$lg_res
EOF

  if [ "$nd_st" = "fail" ] || [ "$nd_st" = "warn" ]; then
    local _bad_trs="$NETD_BAD_TR" _bt _did_nd=0
    if [ -n "$_bad_trs" ]; then
      for _bt in $_bad_trs; do
        case "$_bt" in
          wifi|cellular)
            if net_bounce_transport "$_bt"; then
              bounced_once=1; _did_nd=1
              _add_fix "检测到 netd DNS ${nd_st}，已定向轻刷新异常链路 (${_bt})"
            fi
            ;;
          vpn)
            if vpn_up && clash_reload_safe; then
              _did_nd=1
              _add_fix "检测到 VPN DNS ${nd_st}，已无痛重载 Clash Meta"
            fi
            ;;
        esac
      done
    fi
    if [ "$_did_nd" = "0" ]; then
      if net_bounce_transport auto; then
        bounced_once=1; _did_nd=1
        _add_fix "检测到 netd DNS ${nd_st}，已精准轻刷新活动链路 (${LAST_BOUNCE_TR})"
      else
        _add_man "未找到可刷新的异常/活动网络，请确认 Wi-Fi/蜂窝已开启"
      fi
    fi
    if [ "$_did_nd" = "1" ]; then
      local nd_after nd_ast="" nd_adt=""
      nd_after=$(netd_audit)
      IFS='|' read -r nd_ast nd_adt <<EOF
$nd_after
EOF
      _add_ver "netd 复检: ${nd_ast} (${nd_adt})"
    fi
  fi

  if [ "$lg_st" = "warn" ] && [ "$port_ok" = "1" ]; then
    local is_tun_bf=0 pr_rc=0
    case "$lg_dt" in *"TUN 倒灌"*) is_tun_bf=1 ;; esac
    if [ "$is_tun_bf" = "1" ]; then
      ensure_agh_direct_route
      flush_stale_agh_tun_sockets
      agh_restart_safe && _add_fix "检测到 TUN 倒灌超时，已重建路由、清理僵死连接并重启 AGH"
      _restore_netguard_rules
      net_live_dns_probe "$NS5591" "www.baidu.com"
      pr_rc=$?
      if [ "$pr_rc" = "0" ]; then
        _stamp_agh_log_repaired
        _add_ver "TUN 倒灌修复后双阶段 DNS 探活通过，已更新日志水位线"
      else
        _add_man "TUN 倒灌修复后双阶段 DNS 探活仍未通过 (rc=$pr_rc)，请排查当前网络"
      fi
    else
      # 先执行双阶段探活（阶段① AGH 5591 + 阶段② uid=0:3004 物理 UDP 53 穿透，消除 12h 乐观缓存假阳性）
      net_live_dns_probe "$NS5591" "www.baidu.com"
      pr_rc=$?
      if [ "$pr_rc" = "0" ]; then
        flush_stale_agh_tun_sockets
        _stamp_agh_log_repaired
        _add_ver "双阶段实时 DNS 探活均正常(AGH+物理UDP 53)，仅历史残留超时，已清水位线且保留当前档位"
      else
        flush_stale_agh_tun_sockets
        agh_restart_safe && _add_fix "实时 DNS 探活异常 (rc=$pr_rc)，已清理僵死连接并重启 AGH 刷新 socket 池"
        _restore_netguard_rules
        net_live_dns_probe "$NS5591" "www.baidu.com"
        pr_rc=$?
        if [ "$pr_rc" = "0" ]; then
          _stamp_agh_log_repaired
          _add_ver "重启 AGH 后双阶段 DNS 探活恢复正常，已更新日志水位线"
        elif [ "$bounced_once" = "0" ]; then
          if net_bounce_transport auto; then
            bounced_once=1
            _add_fix "AGH 探活仍异常 (rc=$pr_rc)，已精准轻刷新活动链路 (${LAST_BOUNCE_TR}) 打破僵死 IP"
            net_live_dns_probe "$NS5591" "www.baidu.com"
            pr_rc=$?
            if [ "$pr_rc" = "0" ]; then
              _stamp_agh_log_repaired
              _add_ver "轻刷新后双阶段 DNS 探活恢复正常，已更新日志水位线"
            else
              _add_man "轻刷新后双阶段 DNS 探活仍失败 (rc=$pr_rc)，可能是基带/PDN 卡死，可手动开关一次飞行模式或切换 2.0s 宽容档"
            fi
          else
            _add_man "双阶段 DNS 探活失败且未能刷新物理链路，请检查当前网络连接或手动开关一次飞行模式"
          fi
        else
          _add_man "已轻刷新链路但双阶段 DNS 探活仍失败 (rc=$pr_rc)，可手动开关一次飞行模式或切换 2.0s 宽容档"
        fi
      fi
    fi
  fi

  read -r a_ok a_warn a_fail <<EOF
$(_doc_counts)
EOF
  log_ev "REPAIR" "v3.5.1 repair done (fixed=$fixed_cnt, before=${b_ok}/${b_warn}/${b_fail}, after=${a_ok}/${a_warn}/${a_fail}, need_clash_restart=$need_clash)"
  printf '{"ok":1,"fixed_cnt":%d,"need_clash_restart":%d,"before":{"ok":%d,"warn":%d,"fail":%d},"after":{"ok":%d,"warn":%d,"fail":%d},"fixed":[%s],"verified":[%s],"manual":[%s]}\n' \
    "$fixed_cnt" "$need_clash" "$b_ok" "$b_warn" "$b_fail" "$a_ok" "$a_warn" "$a_fail" "$fixed" "$verified" "$manual"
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
  local ver="v3.5.1" agh_prof agh_dis=0
  agh_prof=$(agh_profile_get)
  [ -f /data/adb/modules/AdGuardHome/disable ] && agh_dis=1
  if [ -r "$MODDIR/module.prop" ]; then
    local pv
    pv=$(grep '^version=' "$MODDIR/module.prop" 2>/dev/null | head -n 1 | cut -d= -f2 | tr -d '\r')
    [ -n "$pv" ] && ver="$pv"
  fi
  printf '{"version":"%s","mode":"%s","vpn":%d,"vpn_if":"%s","hijack":%d,"tun_bypass":%d,"uid0_route":%d,"agh_pid":%s,"agh_port":%d,"agh_profile":"%s","agh_disabled":%d,"integ":"%s","patched":"%s","fallback":%d,"clash_stale":%d}\n' \
    "$(_json_esc "$ver")" "$(_json_esc "$(mode_get)")" "$v_up" "$(_json_esc "$VPN_IF")" "$h_on" "$tun_bypass" "$uid0_route" "$p" "$port_ok" "$(_json_esc "$agh_prof")" "$agh_dis" "$(_json_esc "$(integ_get)")" "$(_json_esc "$patched")" "$([ -f "$FLAG_FB" ] && echo 1 || echo 0)" "$c_stale"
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
  local restored=0 f base uid target_cfg
  date +%s > "$RUN/.patch_ts" 2>/dev/null
  for f in "$BKDIR"/*.yaml.orig; do
    [ -f "$f" ] || continue
    base="${f##*/}"
    uid="${base%.yaml.orig}"
    target_cfg="$META_IMPORT/$uid/config.yaml"
    if [ -d "$META_IMPORT/$uid" ]; then
      cat "$f" > "$target_cfg" 2>/dev/null && restored=$(( restored + 1 ))
      reload_meta "$uid"
    fi
  done
  if [ -f "$BKDIR/override.json.orig" ] && [ -f "$META_OVERRIDE" ]; then
    cat "$BKDIR/override.json.orig" > "$META_OVERRIDE" 2>/dev/null
  fi
  rm -f "$FLAG_FB"
  echo off > "$INTEG_FILE"
  if [ "$restored" -gt 0 ]; then
    log_ev "INTEG" "reverted $restored profile(s) and override.json"
    echo "OK: reverted $restored profile(s)"
  else
    echo "FAIL: no backup"
  fi
}

(return 0 2>/dev/null) || { echo "ng_agh_diag.sh must be sourced by netguard.sh"; exit 1; }
