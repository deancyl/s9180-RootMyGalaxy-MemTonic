#!/system/bin/sh
# ng_clash.sh — RMG NetGuard v3.4.2 Clash配置补丁/漂移检测/inotify监听与同步 (sourced by netguard.sh)

active_profile() {
  UUID=$(grep -o 'active_profile">[a-f0-9-]*' "$META_PREFS" 2>/dev/null | head -n 1 | sed 's/.*">//')
  [ -n "$UUID" ] || return 1
  CFG="$META_IMPORT/$UUID/config.yaml"
  [ -r "$CFG" ]
}

reload_meta() {
  am broadcast -a "${META_PKG}.intent.action.PROFILE_CHANGED" --es uuid "$1" -p "$META_PKG" >/dev/null 2>&1
}

# 动态检测 Clash geosite.dat 是否包含 CATEGORY-ADS-ALL（防止精简版 geosite.dat 导致 Clash 启动报错）
clash_has_geosite_ads() {
  local gs="/data/data/$META_PKG/files/clash/geosite.dat"
  [ -r "$gs" ] && grep -aq "CATEGORY-ADS-ALL" "$gs" 2>/dev/null
}

# 安全提取 AdGuardHome.yaml filtering.rewrites 中已启用的合法域名（如 cmb-oa.wifi.com）
agh_rewrite_domains() {
  [ -r "$AGH_YAML" ] || return 0
  awk '
    function emit(d) {
      if (d == "" || en == "false") return
      if (length(d) < 3 || length(d) > 128) return
      if (d !~ /^[A-Za-z0-9._-]+$/ || d !~ /\./) return
      if (d ~ /^\./ || d ~ /\.$/ || d ~ /\.\./) return
      if (!seen[d]) { seen[d]=1; print d }
    }
    /^filtering:[[:space:]]*(#.*)?$/ { in_f=1; next }
    /^[A-Za-z0-9_-]+:/ { emit(dom); dom=""; in_f=0; in_rw=0 }
    in_f && /^[[:space:]]+rewrites:[[:space:]]*(#.*)?$/ { in_rw=1; next }
    in_rw && /^[[:space:]]{0,2}[A-Za-z0-9_-]+:/ { emit(dom); dom=""; in_rw=0 }
    in_rw {
      if ($0 ~ /^[[:space:]]+-[[:space:]]+domain:/) {
        emit(dom)
        dom=$0; sub(/^.*domain:[[:space:]]*/, "", dom); sub(/[[:space:]]*#.*/, "", dom); gsub(/["'\''[:space:]]/, "", dom)
        en="true"
      } else if ($0 ~ /^[[:space:]]+enabled:[[:space:]]*false/) {
        en="false"
      }
    }
    END { emit(dom) }
  ' "$AGH_YAML" 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]*$//'
}

# 核心 2：健壮 YAML 串联补丁（兼容单/双引号规则、内联/多行 fake-ip-filter 缩进自适应、清理被墙外网 DoH 策略、防漂移）
patch_clash() {
  local target_ns="$1" has_ads=0 rw_list=""
  PATCH_CHANGED=0
  active_profile || { echo "FAIL: no active Clash profile"; return 1; }
  clash_has_geosite_ads && has_ads=1
  rw_list=$(agh_rewrite_domains)
  local orig="$BKDIR/${UUID}.yaml.orig"
  if [ ! -f "$orig" ] || ( ! grep -q "rmg_netguard_v32" "$CFG" 2>/dev/null && ! grep -q "$NS5591" "$CFG" 2>/dev/null ); then
    cp -a "$CFG" "$orig" 2>/dev/null || return 1
  fi
  awk -v ns="$target_ns" -v marker="$PATCH_MARKER" -v has_ads="$has_ads" -v rw_list="$rw_list" -v sq="'" '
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
    function emit_top_rules(p,    i) {
      print p "# " marker
      print p "# rmg_netguard_blk_start"
      print p "- IP-CIDR,0.0.0.0/32,REJECT,no-resolve"
      print p "- IP-CIDR6,::/128,REJECT,no-resolve"
      for (i = 1; i <= rw_cnt; i++) {
        print p "- DOMAIN," rw_arr[i] ",DIRECT"
      }
      print p "# rmg_netguard_blk_end"
    }
    BEGIN {
      in_dns=0; seen_dns=0; in_sniffer=0; seen_sniffer=0; in_rules=0; dns_ind=""
      st_ns=0; em_ns=0; st_dns=0; em_dns=0; st_fb=0
      st_fip=0; seen_fip=0; fip_ind=""; fip_key_ind="    "
      st_nsp=0; nsp_ind=0
      in_ng_blk=0; need_top_rules=0; f_g=0
      want_fb=(ns == "127.0.0.1:5591" ? 0 : 1)
      fip_cnt=0; rw_cnt=0
      # 单点维护 fake-ip-filter：使用 geosite:private + geosite:cn + geosite:category-ads-all（若可用）体系化交回 AGH 解析
      # 彻底根治海外/跨国广告（DoubleClick/AdSense/tanx/app-measurement）及 AGH 自定义重写域名被 fake-ip 架空穿透
      add_fip_rule("geosite:private", "geosite:private")
      add_fip_rule("geosite:cn", "geosite:cn")
      if (has_ads == 1) {
        add_fip_rule("geosite:category-ads-all", "geosite:category-ads-all")
      }
      # 补充实测漏出 geosite:cn 与旧版 geosite:category-ads-all 的高频纯广告/追踪联盟根域（仍交回 AGH 裁决，100% 尊重白名单）
      add_fip_rule("+.tanx.com", "tanx\\.com")
      add_fip_rule("+.mmstat.com", "mmstat\\.com")
      add_fip_rule("+.outbrain.com", "outbrain\\.com")
      add_fip_rule("+.criteo.com", "criteo\\.com")
      add_fip_rule("+.criteo.net", "criteo\\.net")
      add_fip_rule("+.pubmatic.com", "pubmatic\\.com")
      add_fip_rule("+.rubiconproject.com", "rubiconproject\\.com")
      add_fip_rule("+.openx.net", "openx\\.net")
      add_fip_rule("+.adnxs.com", "adnxs\\.com")
      add_fip_rule("+.casalemedia.com", "casalemedia\\.com")
      add_fip_rule("+.bidswitch.net", "bidswitch\\.net")
      add_fip_rule("+.smartadserver.com", "smartadserver\\.com")
      add_fip_rule("+.adsrvr.org", "adsrvr\\.org")
      add_fip_rule("+.moatads.com", "moatads\\.com")
      add_fip_rule("+.adsafeprotected.com", "adsafeprotected\\.com")
      add_fip_rule("+.scorecardresearch.com", "scorecardresearch\\.com")
      add_fip_rule("+.quantserve.com", "quantserve\\.com")
      add_fip_rule("+.amazon-adsystem.com", "amazon-adsystem\\.com")
      add_fip_rule("+.samsungconnectivity.com", "samsungconnectivity\\.com")
      add_fip_rule("*.mcdn.bilivideo.cn", "mcdn\\.bilivideo\\.cn")
      add_fip_rule("*.mcdn.bilivideo.com", "mcdn\\.bilivideo\\.com")
      add_fip_rule("*.szbdyd.com", "szbdyd\\.com")
      add_fip_rule("+.wind.com.cn", "wind\\.com\\.cn")
      add_fip_rule("+.windin.com", "windin\\.com")
      if (rw_list != "") {
        n_rw = split(rw_list, tmp_rw, /[[:space:]]+/)
        for (i = 1; i <= n_rw; i++) {
          if (tmp_rw[i] != "") {
            rw_cnt++
            rw_arr[rw_cnt] = tmp_rw[i]
            pat = tmp_rw[i]
            gsub(/\./, "\\.", pat)
            add_fip_rule(tmp_rw[i], "(^|[^A-Za-z0-9._-])" pat "([^A-Za-z0-9._-]|$)")
          }
        }
      }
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
      in_rules=1; need_top_rules=1; in_ng_blk=0; in_dns=0; in_sniffer=0; print; next
    }
    /^[A-Za-z0-9_-]+:/ {
      if (in_rules && need_top_rules) { emit_top_rules("    "); need_top_rules=0 }
      emit_missing_fip()
      in_dns=0; in_sniffer=0; in_rules=0; in_ng_blk=0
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
    in_rules && /^[[:space:]]*#[[:space:]]*rmg_netguard_blk_start[[:space:]]*$/ {
      in_ng_blk=1; next
    }
    in_rules && /^[[:space:]]*#[[:space:]]*rmg_netguard_blk_end[[:space:]]*$/ {
      in_ng_blk=0; next
    }
    in_rules && in_ng_blk == 1 { next }
    in_rules && /^[[:space:]]*#[[:space:]]*rmg_netguard/ { next }
    in_rules && /^[[:space:]]*-[[:space:]]/ {
      rb = rule_body($0)
      if (rb ~ /^IP-CIDR,0\.0\.0\.0\/32,REJECT/ || rb ~ /^IP-CIDR6,::\/128,REJECT/) { next }
      if (need_top_rules) {
        match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
        emit_top_rules(p)
        need_top_rules=0
      }
      if (rb ~ /^GEOIP,CN,/) {
        sub(/,[[:space:]]*no-resolve/, "")
        print; f_g=1; next
      }
      if (rb ~ /^MATCH,/) {
        match($0,/^[[:space:]]*/); p=substr($0,1,RLENGTH)
        if (!f_g) { print p "- GEOIP,CN,DIRECT"; f_g=1 }
      }
    }
    { print }
    END {
      if (in_rules && need_top_rules) {
        emit_top_rules("    ")
        need_top_rules=0
      }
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
  grep -q "rmg_netguard_blk_end" "$CFG" 2>/dev/null || return 1
  grep -qE "^dns:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  grep -qE "^sniffer:[[:space:]]*(#.*)?$" "$CFG" 2>/dev/null || return 1
  grep -qF "IP-CIDR,0.0.0.0/32,REJECT,no-resolve" "$CFG" 2>/dev/null || return 1
  grep -qF "IP-CIDR6,::/128,REJECT,no-resolve" "$CFG" 2>/dev/null || return 1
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
    "windin\.com" \
    "tanx\.com" \
    "mmstat\.com" \
    "outbrain\.com" \
    "criteo\.com" \
    "criteo\.net" \
    "pubmatic\.com" \
    "rubiconproject\.com" \
    "openx\.net" \
    "adnxs\.com" \
    "casalemedia\.com" \
    "bidswitch\.net" \
    "smartadserver\.com" \
    "adsrvr\.org" \
    "moatads\.com" \
    "adsafeprotected\.com" \
    "scorecardresearch\.com" \
    "quantserve\.com" \
    "amazon-adsystem\.com"
  do
    grep -qE "$_fpat" "$CFG" 2>/dev/null || return 1
  done
  if clash_has_geosite_ads; then
    grep -qF "geosite:category-ads-all" "$CFG" 2>/dev/null || return 1
  fi
  local _rwd
  for _rwd in $(agh_rewrite_domains); do
    grep -qF "DOMAIN,${_rwd},DIRECT" "$CFG" 2>/dev/null || return 1
    awk '/^dns:[[:space:]]*(#.*)?$/{f=1;next} /^[A-Za-z0-9_-]+:/{f=0} f' "$CFG" 2>/dev/null | grep -qF "$_rwd" || return 1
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
  p=$(ng_alive_pidfile "$pf" "on_clash.sh") && kill "$p" 2>/dev/null
  rm -f "$pf" 2>/dev/null
  kill_verified_ng "rmg_netguard/scripts/on_clash.sh" TERM
  ensure_listeners
  if [ -r "$pf" ]; then
    read -r p < "$pf" 2>/dev/null
    p="${p%%:*}"
    log_ev "CTRL" "refreshed clash inotifyd watch list (PID ${p:-0})"
  fi
}

ensure_listeners() {
  command -v inotifyd >/dev/null 2>&1 || return 0
  local pf p alive
  # 1. AGH listener self-heal (同时监听 /data/adb/agh、/data/adb/agh/bin 与 AdGuardHome 模块目录，兼容 tool.sh 缺 PID_FILE 与 aghctl)
  if [ -d /data/adb/agh ]; then
    pf="$RUN/inotify.pid"; p=""; alive=0
    p=$(ng_alive_pidfile "$pf" "on_agh.sh") || p=""
    if [ -n "$p" ]; then
      if [ ! -d /data/adb/modules/AdGuardHome ] || grep -q "/data/adb/modules/AdGuardHome" "/proc/$p/cmdline" 2>/dev/null; then
        alive=1
      else
        kill "$p" 2>/dev/null
      fi
    fi
    if [ "$alive" = "0" ]; then
      local agh_watch="/data/adb/agh:ndwy"
      [ -d /data/adb/agh/bin ] && agh_watch="${agh_watch} /data/adb/agh/bin:ndwy"
      [ -d /data/adb/modules/AdGuardHome ] && agh_watch="${agh_watch} /data/adb/modules/AdGuardHome:nd"
      # shellcheck disable=SC2086
      nohup inotifyd "$MODDIR/scripts/on_agh.sh" $agh_watch </dev/null >/dev/null 2>&1 9>&- &
      ng_write_pidfile "$pf" "$!"
    fi
  fi
  # 2. Clash listener self-heal (含 files/clash 以捕获 override.json 漂移)
  local meta_base="/data/data/$META_PKG"
  if [ -d "$meta_base/files" ]; then
    pf="$RUN/clash_inotify.pid"; p=""; alive=0
    ng_alive_pidfile "$pf" "on_clash.sh" >/dev/null && alive=1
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
      ng_write_pidfile "$pf" "$!"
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
    p=$(ng_alive_pidfile "$RUN/${pair%%:*}" "${pair#*:}") && kill "$p" 2>/dev/null
    rm -f "$RUN/${pair%%:*}" 2>/dev/null
  done
  kill_verified_ng "rmg_netguard/scripts/on_agh.sh" TERM
  kill_verified_ng "rmg_netguard/scripts/on_clash.sh" TERM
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

(return 0 2>/dev/null) || { echo "ng_clash.sh must be sourced by netguard.sh"; exit 1; }
