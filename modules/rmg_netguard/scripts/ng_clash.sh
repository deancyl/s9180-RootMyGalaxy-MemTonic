#!/system/bin/sh
# ng_clash.sh — RMG NetGuard v3.5.0 Clash配置补丁/漂移检测/安全重载/inotify监听与同步 (sourced by netguard.sh)

active_profile() {
  UUID=$(grep -o 'active_profile">[a-f0-9-]*' "$META_PREFS" 2>/dev/null | head -n 1 | sed 's/.*">//')
  [ -n "$UUID" ] || return 1
  CFG="$META_IMPORT/$UUID/config.yaml"
  [ -r "$CFG" ]
}

reload_meta() {
  am broadcast -a "${META_PKG}.intent.action.PROFILE_CHANGED" --es uuid "$1" -p "$META_PKG" </dev/null >/dev/null 2>&1 9>&-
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
    function lead_sp(s) {
      match(s, /^[[:space:]]*/)
      return RLENGTH
    }
    function emit(d) {
      if (d == "" || en == "false") return
      if (length(d) < 3 || length(d) > 128) return
      if (d !~ /^[A-Za-z0-9._-]+$/ || d !~ /\./) return
      if (d ~ /^\./ || d ~ /\.$/ || d ~ /\.\./) return
      if (!seen[d]) { seen[d]=1; print d }
    }
    BEGIN { in_f=0; in_rw=0; f_ind=-1; rw_ind=-1; dom=""; en="true" }
    /^filtering:[[:space:]]*(#.*)?$/ { in_f=1; in_rw=0; f_ind=0; next }
    /^[A-Za-z0-9_-]+:/ {
      emit(dom); dom=""; en="true"; in_f=0; in_rw=0; f_ind=-1; rw_ind=-1
      next
    }
    in_f && /^[[:space:]]*(#.*)?$/ { next }
    in_f && /^[[:space:]]+rewrites:[[:space:]]*(#.*)?$/ {
      rw_ind=lead_sp($0); in_rw=1; next
    }
    in_rw {
      ind=lead_sp($0)
      if (ind <= rw_ind && $0 ~ /^[[:space:]]+[A-Za-z0-9_-]+:/) {
        emit(dom); dom=""; en="true"; in_rw=0; rw_ind=-1
        if (ind <= f_ind) { in_f=0; f_ind=-1 }
        next
      }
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

# 安全提取 Clash proxies: 节点主机名与 proxy-providers: url 主机名（跳过纯 IP 与 servername:），用于 nameserver-policy 豁免
clash_proxy_domains() {
  [ -r "$CFG" ] || return 0
  awk '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s)
      sub(/[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s,    c1, c2, len) {
      s = trim(s)
      len = length(s)
      if (len >= 2) {
        c1 = substr(s, 1, 1)
        c2 = substr(s, len, 1)
        if ((c1 == sq && c2 == sq) || (c1 == "\"" && c2 == "\"")) {
          s = substr(s, 2, len - 2)
        }
      }
      return trim(s)
    }
    function is_ip(h) {
      if (h ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/) return 1
      if (index(h, ":") > 0) return 1
      return 0
    }
    function emit_host(h,    n, p, root) {
      h = tolower(unquote(h))
      sub(/^[a-z0-9+.-]+:\/\//, "", h)
      sub(/[\/?#].*$/, "", h)
      if (substr(h, 1, 1) == "[") return
      sub(/:[0-9]+$/, "", h)
      sub(/\.$/, "", h)
      if (h == "" || is_ip(h) || h !~ /^[a-z0-9.-]+$/ || index(h, ".") == 0) return
      if (!seen[h]) { seen[h] = 1; print h }
      n = split(h, p, ".")
      if (n >= 2) {
        root = p[n - 1] "." p[n]
        if (length(root) >= 4 && !seen[root]) { seen[root] = 1; print root }
      }
    }
    function extract_server_val(line,    s, pos, q, val, i, len, ch) {
      s = line
      while (match(s, /(^|[[:space:],{])server:[[:space:]]*/)) {
        pos = RSTART + RLENGTH
        val = substr(s, pos)
        if (substr(val, 1, 1) == sq || substr(val, 1, 1) == "\"") {
          q = substr(val, 1, 1)
          len = length(val)
          for (i = 2; i <= len; i++) {
            if (substr(val, i, 1) == q) {
              emit_host(substr(val, 1, i))
              break
            }
          }
        } else {
          sub(/[,}].*$/, "", val)
          sub(/[[:space:]]+#.*$/, "", val)
          emit_host(val)
        }
        s = substr(s, pos)
      }
    }
    BEGIN { in_px = 0; in_pp = 0; sq = sprintf("%c", 39) }
    /^proxies:[[:space:]]*(#.*)?$/ { in_px = 1; in_pp = 0; next }
    /^proxy-providers:[[:space:]]*(#.*)?$/ { in_pp = 1; in_px = 0; next }
    /^[A-Za-z0-9_-]+:/ { in_px = 0; in_pp = 0; next }
    in_px {
      if ($0 ~ /(^|[[:space:],{])server:[[:space:]]*/) extract_server_val($0)
      next
    }
    in_pp {
      if (match($0, /(^|[[:space:],{])url:[[:space:]]*/)) {
        val = substr($0, RSTART + RLENGTH)
        if (substr(val, 1, 1) == sq || substr(val, 1, 1) == "\"") {
          q = substr(val, 1, 1)
          val = substr(val, 2)
          sub(q ".*$", "", val)
        } else {
          sub(/[,}].*$/, "", val)
          sub(/[[:space:]]+#.*$/, "", val)
        }
        emit_host(val)
      }
    }
  ' "$CFG" 2>/dev/null | tr '\n' ' ' | sed 's/[[:space:]]*$//'
}

# 核心 2：健壮 YAML 串联补丁（兼容单/双引号规则、内联/多行 fake-ip-filter 缩进自适应、nameserver-policy 精准收口并保护机场私有 DNS、防漂移）
patch_clash() {
  local target_ns="$1" has_ads=0 rw_list="" proxy_doms=""
  PATCH_CHANGED=0
  active_profile || { echo "FAIL: no active Clash profile"; return 1; }
  clash_has_geosite_ads && has_ads=1
  rw_list=$(agh_rewrite_domains)
  proxy_doms=$(clash_proxy_domains)
  local orig="$BKDIR/${UUID}.yaml.orig"
  if [ ! -f "$orig" ] || ( ! grep -q "rmg_netguard_v32" "$CFG" 2>/dev/null && ! grep -q "$NS5591" "$CFG" 2>/dev/null ); then
    cp -a "$CFG" "$orig" 2>/dev/null || return 1
  fi
  awk -v ns="$target_ns" -v marker="$PATCH_MARKER" -v has_ads="$has_ads" -v rw_list="$rw_list" -v proxy_doms="$proxy_doms" -v sq="'" '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s)
      sub(/[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s,    c1, c2, len) {
      s = trim(s)
      len = length(s)
      if (len >= 2) {
        c1 = substr(s, 1, 1)
        c2 = substr(s, len, 1)
        if ((c1 == sq && c2 == sq) || (c1 == "\"" && c2 == "\"")) {
          s = substr(s, 2, len - 2)
        }
      }
      return trim(s)
    }
    function strip_comment(s,    i, len, ch, q) {
      q = ""
      len = length(s)
      for (i = 1; i <= len; i++) {
        ch = substr(s, i, 1)
        if (q != "") {
          if (ch == q) q = ""
        } else {
          if (ch == sq || ch == "\"") {
            q = ch
          } else if (ch == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) {
            return substr(s, 1, i - 1)
          }
        }
      }
      return s
    }
    function is_rcode_val(v,    u) {
      u = unquote(strip_comment(v))
      return (tolower(u) ~ /^rcode:\/\//)
    }
    function extract_dns_host(v,    u, p_end) {
      u = unquote(strip_comment(v))
      sub(/#.*$/, "", u)
      u = tolower(u)
      sub(/^(https|http|tls|quic|h3|udp|tcp|sdns):\/\//, "", u)
      sub(/\/.*$/, "", u)
      if (substr(u, 1, 1) == "[") {
        p_end = index(u, "]")
        if (p_end > 1) return substr(u, 2, p_end - 2)
        return u
      }
      sub(/:[0-9]+$/, "", u)
      return trim(u)
    }
    function is_proxy_host_key(k,    ku, i, d, kl, dl) {
      ku = tolower(unquote(k))
      if (ku == "" || ku ~ /^rule-set:/ || ku ~ /^geosite:/) return 0
      sub(/^(\*\.|\+\.|\.)/, "", ku)
      kl = length(ku)
      for (i = 1; i <= px_cnt; i++) {
        d = px_arr[i]
        dl = length(d)
        if (ku == d) return 1
        if (kl > dl && substr(ku, kl - dl) == "." d) return 1
      }
      return 0
    }
    function is_public_or_walled_dns(v,    u, h) {
      if (is_rcode_val(v)) return 0
      u = tolower(unquote(strip_comment(v)))
      if (u == "system" || u ~ /^dhcp:\/\// || u == "127.0.0.1:5591" || u == tolower(ns)) return 1
      h = extract_dns_host(v)
      if (h == "") return 0
      if (h in pub_dns_map) return 1
      if (h ~ /(^|\.)(onedns\.net|openbld\.net)$/) return 1
      return 0
    }
    function is_ruleset_or_geosite_key(k,    ku) {
      ku = tolower(unquote(k))
      return (ku ~ /^(rule-set|geosite):/)
    }
    function should_rewrite_nsp(k, v) {
      if (is_rcode_val(v)) return 0
      if (is_ruleset_or_geosite_key(k)) return 1
      if (is_proxy_host_key(k)) return 0
      return is_public_or_walled_dns(v)
    }
    function rewrite_inline_list(k, v,    inner, i, len, ch, q, tok, out, em_ns, n_out, tclean) {
      inner = trim(v)
      if (substr(inner, 1, 1) == "[") inner = substr(inner, 2)
      if (substr(inner, length(inner), 1) == "]") inner = substr(inner, 1, length(inner) - 1)
      len = length(inner)
      q = ""; tok = ""; out = ""; em_ns = 0; n_out = 0
      for (i = 1; i <= len + 1; i++) {
        ch = (i <= len ? substr(inner, i, 1) : ",")
        if (q != "") {
          tok = tok ch
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
          tok = tok ch
        } else if (ch == ",") {
          tclean = trim(tok)
          if (tclean != "") {
            if (!should_rewrite_nsp(k, tclean)) {
              out = (n_out > 0 ? out ", " : "") tclean
              n_out++
            } else if (!em_ns) {
              out = (n_out > 0 ? out ", " : "") sq ns sq
              n_out++
              em_ns = 1
            }
          }
          tok = ""
        } else {
          tok = tok ch
        }
      }
      if (n_out == 0) return "[" sq ns sq "]"
      return "[" out "]"
    }
    # 拆分 nameserver-policy 的 key 与 value（兼容引号键、rule-set:a,b:、geosite:cn:、行内值带冒号/端口/URL）
    function find_kv_colon(s,    i, len, ch, q, nxt) {
      q = ""
      len = length(s)
      for (i = 1; i <= len; i++) {
        ch = substr(s, i, 1)
        if (q != "") {
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
        } else if (ch == ":") {
          nxt = (i < len ? substr(s, i + 1, 1) : "")
          if (nxt == "" || nxt ~ /[[:space:]]/) return i
        }
      }
      return 0
    }
    function rewrite_nsp_kv_line(line,    cpos, kraw, kpart, vpart, vclean) {
      cpos = find_kv_colon(line)
      if (cpos == 0) {
        return line
      }
      kraw = substr(line, 1, cpos - 1)
      kpart = substr(line, 1, cpos)
      vpart = trim(substr(line, cpos + 1))
      if (vpart == "" || substr(vpart, 1, 1) == "#") {
        nsp_cur_key = kraw
        nsp_em_ns = 0
        return line
      }
      if (substr(vpart, 1, 1) == "[") {
        return kpart " " rewrite_inline_list(kraw, strip_comment(vpart))
      }
      vclean = strip_comment(vpart)
      if (!should_rewrite_nsp(kraw, vclean)) {
        return line
      }
      return kpart " " sq ns sq
    }
    # 解析并精准收口单行流式 nameserver-policy: { ... }（保护代理节点域与机场私有 DNS）
    function rewrite_nsp_flow_line(line,    p_open, p_close, prefix, suffix, body, i, len, ch, q, brk, tok, out, n_out, cpos, kraw, k, v, vclean) {
      p_open = index(line, "{")
      if (p_open == 0) return line
      # 找最后一个 }
      p_close = p_open
      len = length(line)
      q = ""
      for (i = p_open + 1; i <= len; i++) {
        ch = substr(line, i, 1)
        if (q != "") {
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
        } else if (ch == "}") {
          p_close = i
        }
      }
      if (p_close <= p_open) return line
      prefix = substr(line, 1, p_open)
      body = substr(line, p_open + 1, p_close - p_open - 1)
      suffix = substr(line, p_close)
      if (trim(body) == "") return line
      len = length(body)
      q = ""; brk = 0; tok = ""; out = ""; n_out = 0
      for (i = 1; i <= len + 1; i++) {
        ch = (i <= len ? substr(body, i, 1) : ",")
        if (q != "") {
          tok = tok ch
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
          tok = tok ch
        } else if (ch == "[") {
          brk++
          tok = tok ch
        } else if (ch == "]") {
          if (brk > 0) brk--
          tok = tok ch
        } else if (ch == "," && brk == 0) {
          tok = trim(tok)
          if (tok != "") {
            cpos = find_kv_colon(tok)
            if (cpos > 0) {
              kraw = substr(tok, 1, cpos - 1)
              k = substr(tok, 1, cpos)
              v = trim(substr(tok, cpos + 1))
              if (substr(v, 1, 1) == "[") {
                tok = k " " rewrite_inline_list(kraw, v)
              } else {
                vclean = strip_comment(v)
                if (should_rewrite_nsp(kraw, vclean)) {
                  tok = k " " sq ns sq
                }
              }
            }
            out = (n_out > 0 ? out ", " : " ") tok
            n_out++
          }
          tok = ""
        } else {
          tok = tok ch
        }
      }
      return prefix out " " suffix
    }
    function rule_body(line,    s) {
      s = line
      sub(/^[[:space:]]*-[[:space:]]*/, "", s)
      if (substr(s, 1, 1) == sq || substr(s, 1, 1) == "\"") s = substr(s, 2)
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
      st_nsp=0; nsp_ind=0; nsp_em_ns=0; nsp_cur_key=""
      in_ng_blk=0; need_top_rules=0; f_g=0
      fip_cnt=0; rw_cnt=0; px_cnt=0
      # 已知国内外公共/被墙 DNS 精确集合（绝不含阿里私有子域 DoH 或机场私有 IP:port）
      n_pd = split("doh.pub dns.pub sm2.doh.pub dot.pub dns.alidns.com httpdns.alidns.com doh.360.cn dot.360.cn dns.weixin.qq.com dns.jd.com 223.5.5.5 223.6.6.6 119.29.29.29 119.28.28.28 1.12.12.12 120.53.53.53 114.114.114.114 114.114.115.115 180.76.76.76 180.184.1.1 180.184.2.2 101.226.4.6 218.30.118.6 123.125.81.6 140.207.198.6 2400:3200::1 2400:3200:baba::1 2402:4e00:: dns.cloudflare.com cloudflare-dns.com mozilla.cloudflare-dns.com one.one.one.one dns.google dns.google.com dns.quad9.net dns9.quad9.net dns10.quad9.net dns11.quad9.net doh.dns.sb dot.sb doh.sb dns.sb dns.adguard.com dns.adguard-dns.com unfiltered.adguard-dns.com dns.nextdns.io dns.opendns.com doh.opendns.com public.dns.iij.jp dns.twnic.tw dns.hinet.net doh.cleanbrowsing.org dns.controld.com doh.mullvad.net dns.mullvad.net 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 9.9.9.9 149.112.112.112 208.67.222.222 208.67.220.220 101.101.101.101 2606:4700:4700::1111 2606:4700:4700::1001 2001:4860:4860::8888 2001:4860:4860::8844", tmp_pd, " ")
      for (i = 1; i <= n_pd; i++) {
        if (tmp_pd[i] != "") pub_dns_map[tmp_pd[i]] = 1
      }
      if (proxy_doms != "") {
        n_px = split(proxy_doms, tmp_px, /[[:space:]]+/)
        for (i = 1; i <= n_px; i++) {
          if (tmp_px[i] != "") {
            px_cnt++
            px_arr[px_cnt] = tolower(tmp_px[i])
          }
        }
      }
      # 单点维护 fake-ip-filter：geosite:private + geosite:cn + geosite:category-ads-all（若可用）交回 AGH 解析
      add_fip_rule("geosite:private", "geosite:private")
      add_fip_rule("geosite:cn", "geosite:cn")
      if (has_ads == 1) {
        add_fip_rule("geosite:category-ads-all", "geosite:category-ads-all")
      }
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
        ind = RLENGTH
        if (ind <= nsp_ind) {
          st_nsp=0; nsp_em_ns=0; nsp_cur_key=""
        } else if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          val = $0
          sub(/^[[:space:]]*-[[:space:]]*/, "", val)
          if (!should_rewrite_nsp(nsp_cur_key, val)) {
            print
          } else if (!nsp_em_ns) {
            print substr($0, 1, ind) "- " ns
            nsp_em_ns=1
          }
          next
        } else {
          print rewrite_nsp_kv_line($0)
          next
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
      print rewrite_nsp_flow_line($0); next
    }
    in_dns && /^[[:space:]]*nameserver-policy:[[:space:]]*(#.*)?$/ {
      match($0,/^[[:space:]]*/); nsp_ind=RLENGTH; st_nsp=1; nsp_em_ns=0; nsp_cur_key=""; print; next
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
    if [ ! -f "$ov_orig" ]; then
      cp -a "$META_OVERRIDE" "$ov_orig" 2>/dev/null
    fi
    if [ "$target_ns" = "$NS5591" ]; then
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["127.0.0.1:5591"],"fallback":[],"default-nameserver":["223.5.5.5"]}}' > "$ov_tmp"
    else
      printf '%s\n' '{"dns":{"enable":true,"enhanced-mode":"fake-ip","nameserver":["223.5.5.5","119.29.29.29"],"fallback":[],"default-nameserver":["223.5.5.5"]}}' > "$ov_tmp"
    fi
    if [ -s "$ov_tmp" ] && ! cmp -s "$ov_tmp" "$META_OVERRIDE" 2>/dev/null; then
      printf '%s %s\n' "$(date +%s 2>/dev/null)" "$UUID" > "$RUN/.patch_ts" 2>/dev/null
      cat "$ov_tmp" > "$META_OVERRIDE" && changed=1
    fi
    rm -f "$ov_tmp"
  fi

  if ! cmp -s "$cfg_tmp" "$CFG" 2>/dev/null; then
    printf '%s %s\n' "$(date +%s 2>/dev/null)" "$UUID" > "$RUN/.patch_ts" 2>/dev/null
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
  local exp_ns="${1:-$NS5591}" has_ads=0 rw_list="" proxy_doms=""
  active_profile || return 1
  clash_has_geosite_ads && has_ads=1
  rw_list=$(agh_rewrite_domains)
  proxy_doms=$(clash_proxy_domains)

  if [ -f "$META_OVERRIDE" ]; then
    grep -qF "\"nameserver\":[\"${exp_ns}\"" "$META_OVERRIDE" 2>/dev/null || return 1
    if [ "$exp_ns" != "$NS5591" ]; then
      grep -qF "$NS5591" "$META_OVERRIDE" 2>/dev/null && return 1
    fi
    grep -qE "dot\.sb|doh\.sb|dns\.quad9\.net|one\.one\.one\.one|1\.0\.0\.1|1\.1\.1\.1|dns\.google|8\.8\.8\.8|8\.8\.4\.4|doh\.pub|dns\.alidns\.com|alidns\.com|public\.dns\.iij\.jp|doh\.dns\.sb|onedns\.net|openbld\.net" "$META_OVERRIDE" 2>/dev/null && return 1
  fi

  awk -v exp_ns="$exp_ns" -v marker="$PATCH_MARKER" -v has_ads="$has_ads" -v rw_list="$rw_list" -v proxy_doms="$proxy_doms" -v sq="'" '
    function trim(s) {
      sub(/^[[:space:]]+/, "", s)
      sub(/[[:space:]]+$/, "", s)
      return s
    }
    function unquote(s,    c1, c2, len) {
      s = trim(s)
      len = length(s)
      if (len >= 2) {
        c1 = substr(s, 1, 1)
        c2 = substr(s, len, 1)
        if ((c1 == sq && c2 == sq) || (c1 == "\"" && c2 == "\"")) {
          s = substr(s, 2, len - 2)
        }
      }
      return trim(s)
    }
    function strip_comment(s,    i, len, ch, q) {
      q = ""
      len = length(s)
      for (i = 1; i <= len; i++) {
        ch = substr(s, i, 1)
        if (q != "") {
          if (ch == q) q = ""
        } else {
          if (ch == sq || ch == "\"") {
            q = ch
          } else if (ch == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[[:space:]]/)) {
            return substr(s, 1, i - 1)
          }
        }
      }
      return s
    }
    function is_rcode_val(v,    u) {
      u = unquote(strip_comment(v))
      return (tolower(u) ~ /^rcode:\/\//)
    }
    function extract_dns_host(v,    u, p_end) {
      u = unquote(strip_comment(v))
      sub(/#.*$/, "", u)
      u = tolower(u)
      sub(/^(https|http|tls|quic|h3|udp|tcp|sdns):\/\//, "", u)
      sub(/\/.*$/, "", u)
      if (substr(u, 1, 1) == "[") {
        p_end = index(u, "]")
        if (p_end > 1) return substr(u, 2, p_end - 2)
        return u
      }
      sub(/:[0-9]+$/, "", u)
      return trim(u)
    }
    function is_proxy_host_key(k,    ku, i, d, kl, dl) {
      ku = tolower(unquote(k))
      if (ku == "" || ku ~ /^rule-set:/ || ku ~ /^geosite:/) return 0
      sub(/^(\*\.|\+\.|\.)/, "", ku)
      kl = length(ku)
      for (i = 1; i <= px_cnt; i++) {
        d = px_arr[i]
        dl = length(d)
        if (ku == d) return 1
        if (kl > dl && substr(ku, kl - dl) == "." d) return 1
      }
      return 0
    }
    function is_public_or_walled_dns(v,    u, h) {
      if (is_rcode_val(v)) return 0
      u = tolower(unquote(strip_comment(v)))
      if (u == "system" || u ~ /^dhcp:\/\// || u == "127.0.0.1:5591" || u == tolower(exp_ns)) return 1
      h = extract_dns_host(v)
      if (h == "") return 0
      if (h in pub_dns_map) return 1
      if (h ~ /(^|\.)(onedns\.net|openbld\.net)$/) return 1
      return 0
    }
    function is_ruleset_or_geosite_key(k,    ku) {
      ku = tolower(unquote(k))
      return (ku ~ /^(rule-set|geosite):/)
    }
    function should_rewrite_nsp(k, v) {
      if (is_rcode_val(v)) return 0
      if (is_ruleset_or_geosite_key(k)) return 1
      if (is_proxy_host_key(k)) return 0
      return is_public_or_walled_dns(v)
    }
    function is_allowed_ns(v,    u) {
      u = unquote(strip_comment(v))
      return (u == exp_ns || tolower(u) ~ /^rcode:\/\//)
    }
    function check_inline_list_ns(v,    inner, i, len, ch, q, tok, tclean) {
      inner = trim(strip_comment(v))
      if (substr(inner, 1, 1) == "[") inner = substr(inner, 2)
      if (substr(inner, length(inner), 1) == "]") inner = substr(inner, 1, length(inner) - 1)
      len = length(inner)
      q = ""; tok = ""
      for (i = 1; i <= len + 1; i++) {
        ch = (i <= len ? substr(inner, i, 1) : ",")
        if (q != "") {
          tok = tok ch
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
          tok = tok ch
        } else if (ch == ",") {
          tclean = trim(tok)
          if (tclean != "" && !is_allowed_ns(tclean)) return 0
          tok = ""
        } else {
          tok = tok ch
        }
      }
      return 1
    }
    function check_inline_list_nsp(k, v,    inner, i, len, ch, q, tok, tclean) {
      inner = trim(strip_comment(v))
      if (substr(inner, 1, 1) == "[") inner = substr(inner, 2)
      if (substr(inner, length(inner), 1) == "]") inner = substr(inner, 1, length(inner) - 1)
      len = length(inner)
      q = ""; tok = ""
      for (i = 1; i <= len + 1; i++) {
        ch = (i <= len ? substr(inner, i, 1) : ",")
        if (q != "") {
          tok = tok ch
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
          tok = tok ch
        } else if (ch == ",") {
          tclean = trim(tok)
          if (tclean != "" && should_rewrite_nsp(k, tclean) && unquote(strip_comment(tclean)) != exp_ns) return 0
          tok = ""
        } else {
          tok = tok ch
        }
      }
      return 1
    }
    function find_kv_colon(s,    i, len, ch, q, nxt) {
      q = ""
      len = length(s)
      for (i = 1; i <= len; i++) {
        ch = substr(s, i, 1)
        if (q != "") {
          if (ch == q) q = ""
        } else if (ch == sq || ch == "\"") {
          q = ch
        } else if (ch == ":") {
          nxt = (i < len ? substr(s, i + 1, 1) : "")
          if (nxt == "" || nxt ~ /[[:space:]]/) return i
        }
      }
      return 0
    }
    function check_nsp_flow(line,    p_open, p_close, body, i, len, ch, q, brk, tok, cpos, kraw, v) {
      p_open = index(line, "{")
      if (p_open == 0) return 1
      p_close = p_open; len = length(line); q = ""
      for (i = p_open + 1; i <= len; i++) {
        ch = substr(line, i, 1)
        if (q != "") { if (ch == q) q = "" }
        else if (ch == sq || ch == "\"") q = ch
        else if (ch == "}") p_close = i
      }
      if (p_close <= p_open) return 1
      body = substr(line, p_open + 1, p_close - p_open - 1)
      if (trim(body) == "") return 1
      len = length(body); q = ""; brk = 0; tok = ""
      for (i = 1; i <= len + 1; i++) {
        ch = (i <= len ? substr(body, i, 1) : ",")
        if (q != "") { tok = tok ch; if (ch == q) q = "" }
        else if (ch == sq || ch == "\"") { q = ch; tok = tok ch }
        else if (ch == "[") { brk++; tok = tok ch }
        else if (ch == "]") { if (brk > 0) brk--; tok = tok ch }
        else if (ch == "," && brk == 0) {
          tok = trim(tok)
          if (tok != "") {
            cpos = find_kv_colon(tok)
            if (cpos > 0) {
              kraw = substr(tok, 1, cpos - 1)
              v = trim(substr(tok, cpos + 1))
              if (substr(v, 1, 1) == "[") {
                if (!check_inline_list_nsp(kraw, v)) return 0
              } else if (should_rewrite_nsp(kraw, v) && unquote(strip_comment(v)) != exp_ns) {
                return 0
              }
            }
          }
          tok = ""
        } else {
          tok = tok ch
        }
      }
      return 1
    }
    function add_req_fip(pat) {
      fip_cnt++; fip_pats[fip_cnt] = pat; fip_ok[fip_cnt] = 0
    }
    function scan_fip_line(line,    k) {
      for (k = 1; k <= fip_cnt; k++) {
        if (line ~ fip_pats[k]) fip_ok[k] = 1
      }
    }
    function rule_body(line,    s) {
      s = line
      sub(/^[[:space:]]*-[[:space:]]*/, "", s)
      if (substr(s, 1, 1) == sq || substr(s, 1, 1) == "\"") s = substr(s, 2)
      return trim(s)
    }
    BEGIN {
      in_dns=0; seen_dns=0; in_sniffer=0; seen_sniffer=0; in_rules=0; seen_rules=0
      st_ns=0; seen_ns=0; ns_ok=0; bad_ns=0
      st_fb=0; bad_fb=0
      st_fip=0; fip_cnt=0
      st_nsp=0; nsp_ind=0; bad_nsp=0; nsp_cur_key=""
      bad_sniff=0
      has_marker=0; has_blk_end=0; has_rej4=0; has_rej6=0
      rw_cnt=0; px_cnt=0

      n_pd = split("doh.pub dns.pub sm2.doh.pub dot.pub dns.alidns.com httpdns.alidns.com doh.360.cn dot.360.cn dns.weixin.qq.com dns.jd.com 223.5.5.5 223.6.6.6 119.29.29.29 119.28.28.28 1.12.12.12 120.53.53.53 114.114.114.114 114.114.115.115 180.76.76.76 180.184.1.1 180.184.2.2 101.226.4.6 218.30.118.6 123.125.81.6 140.207.198.6 2400:3200::1 2400:3200:baba::1 2402:4e00:: dns.cloudflare.com cloudflare-dns.com mozilla.cloudflare-dns.com one.one.one.one dns.google dns.google.com dns.quad9.net dns9.quad9.net dns10.quad9.net dns11.quad9.net doh.dns.sb dot.sb doh.sb dns.sb dns.adguard.com dns.adguard-dns.com unfiltered.adguard-dns.com dns.nextdns.io dns.opendns.com doh.opendns.com public.dns.iij.jp dns.twnic.tw dns.hinet.net doh.cleanbrowsing.org dns.controld.com doh.mullvad.net dns.mullvad.net 1.1.1.1 1.0.0.1 8.8.8.8 8.8.4.4 9.9.9.9 149.112.112.112 208.67.222.222 208.67.220.220 101.101.101.101 2606:4700:4700::1111 2606:4700:4700::1001 2001:4860:4860::8888 2001:4860:4860::8844", tmp_pd, " ")
      for (i = 1; i <= n_pd; i++) {
        if (tmp_pd[i] != "") pub_dns_map[tmp_pd[i]] = 1
      }
      if (proxy_doms != "") {
        n_px = split(proxy_doms, tmp_px, /[[:space:]]+/)
        for (i = 1; i <= n_px; i++) {
          if (tmp_px[i] != "") {
            px_cnt++
            px_arr[px_cnt] = tolower(tmp_px[i])
          }
        }
      }

      add_req_fip("geosite:private")
      add_req_fip("geosite:cn")
      if (has_ads == 1) add_req_fip("geosite:category-ads-all")
      add_req_fip("samsungconnectivity\\.com")
      add_req_fip("mcdn\\.bilivideo\\.cn")
      add_req_fip("mcdn\\.bilivideo\\.com")
      add_req_fip("szbdyd\\.com")
      add_req_fip("wind\\.com\\.cn")
      add_req_fip("windin\\.com")
      add_req_fip("tanx\\.com")
      add_req_fip("mmstat\\.com")
      add_req_fip("outbrain\\.com")
      add_req_fip("criteo\\.com")
      add_req_fip("criteo\\.net")
      add_req_fip("pubmatic\\.com")
      add_req_fip("rubiconproject\\.com")
      add_req_fip("openx\\.net")
      add_req_fip("adnxs\\.com")
      add_req_fip("casalemedia\\.com")
      add_req_fip("bidswitch\\.net")
      add_req_fip("smartadserver\\.com")
      add_req_fip("adsrvr\\.org")
      add_req_fip("moatads\\.com")
      add_req_fip("adsafeprotected\\.com")
      add_req_fip("scorecardresearch\\.com")
      add_req_fip("quantserve\\.com")
      add_req_fip("amazon-adsystem\\.com")

      if (rw_list != "") {
        n_rw = split(rw_list, tmp_rw, /[[:space:]]+/)
        for (i = 1; i <= n_rw; i++) {
          if (tmp_rw[i] != "") {
            rw_cnt++
            rw_arr[rw_cnt] = tmp_rw[i]
            rw_ok[rw_cnt] = 0
            pat = tmp_rw[i]
            gsub(/\./, "\\.", pat)
            add_req_fip("(^|[^A-Za-z0-9._-])" pat "([^A-Za-z0-9._-]|$)")
          }
        }
      }
    }
    {
      if (index($0, marker) > 0) has_marker = 1
      if ($0 ~ /rmg_netguard_blk_end/) has_blk_end = 1
      if (st_ns == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          v = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", v)
          if (unquote(strip_comment(v)) == exp_ns) ns_ok = 1
          else bad_ns = 1
          next
        }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) next
        st_ns = 0
      }
      if (st_fb == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) { bad_fb = 1; next }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) next
        st_fb = 0
      }
      if (st_fip == 1) {
        if ($0 ~ /^[[:space:]]*-[[:space:]]/) { scan_fip_line($0); next }
        if ($0 ~ /^[[:space:]]*(#.*)?$/) next
        st_fip = 0
      }
      if (st_nsp == 1) {
        if ($0 ~ /^[[:space:]]*(#.*)?$/) next
        match($0, /^[[:space:]]*/)
        ind = RLENGTH
        if (ind <= nsp_ind) {
          st_nsp = 0; nsp_cur_key = ""
        } else if ($0 ~ /^[[:space:]]*-[[:space:]]/) {
          v = $0; sub(/^[[:space:]]*-[[:space:]]*/, "", v)
          if (should_rewrite_nsp(nsp_cur_key, v) && unquote(strip_comment(v)) != exp_ns) bad_nsp = 1
          next
        } else {
          cpos = find_kv_colon($0)
          if (cpos > 0) {
            kraw = substr($0, 1, cpos - 1)
            v = trim(substr($0, cpos + 1))
            if (v == "" || substr(v, 1, 1) == "#") {
              nsp_cur_key = kraw
            } else if (substr(v, 1, 1) == "[") {
              if (!check_inline_list_nsp(kraw, v)) bad_nsp = 1
            } else if (should_rewrite_nsp(kraw, v) && unquote(strip_comment(v)) != exp_ns) {
              bad_nsp = 1
            }
          }
          next
        }
      }
    }
    /^dns:[[:space:]]*(#.*)?$/ { in_dns=1; seen_dns=1; in_sniffer=0; in_rules=0; next }
    /^sniffer:[[:space:]]*(#.*)?$/ { in_sniffer=1; seen_sniffer=1; in_dns=0; in_rules=0; next }
    /^rules:[[:space:]]*(#.*)?$/ { in_rules=1; seen_rules=1; in_dns=0; in_sniffer=0; next }
    /^[A-Za-z0-9_-]+:/ { in_dns=0; in_sniffer=0; in_rules=0; next }
    in_sniffer && /override-destination:[[:space:]]*true/ { bad_sniff=1; next }
    in_dns && /^[[:space:]]*nameserver-policy:[[:space:]]*\{/ {
      if (!check_nsp_flow($0)) bad_nsp = 1
      next
    }
    in_dns && /^[[:space:]]*nameserver-policy:[[:space:]]*(#.*)?$/ {
      match($0, /^[[:space:]]*/); nsp_ind=RLENGTH; st_nsp=1; nsp_cur_key=""; next
    }
    in_dns && /^[[:space:]]*nameserver:[[:space:]]*\[/ {
      seen_ns=1
      v = $0; sub(/^[[:space:]]*nameserver:[[:space:]]*/, "", v)
      if (check_inline_list_ns(v) && index(v, exp_ns) > 0) ns_ok = 1
      else bad_ns = 1
      next
    }
    in_dns && /^[[:space:]]*nameserver:([[:space:]]*(#.*)?)?$/ {
      seen_ns=1; st_ns=1; next
    }
    in_dns && /^[[:space:]]*fallback:[[:space:]]*\[/ {
      v = trim(strip_comment($0))
      sub(/^[[:space:]]*fallback:[[:space:]]*/, "", v)
      if (v !~ /^\[[[:space:]]*\]$/) bad_fb = 1
      next
    }
    in_dns && /^[[:space:]]*fallback:([[:space:]]*(#.*)?)?$/ {
      st_fb=1; next
    }
    in_dns && /^[[:space:]]*fake-ip-filter:[[:space:]]*\[/ {
      scan_fip_line($0); next
    }
    in_dns && /^[[:space:]]*fake-ip-filter:([[:space:]]*(#.*)?)?$/ {
      st_fip=1; next
    }
    in_rules && /^[[:space:]]*-[[:space:]]/ {
      rb = rule_body($0)
      if (rb == "IP-CIDR,0.0.0.0/32,REJECT,no-resolve") has_rej4 = 1
      if (rb == "IP-CIDR6,::/128,REJECT,no-resolve") has_rej6 = 1
      for (i = 1; i <= rw_cnt; i++) {
        if (rb == "DOMAIN," rw_arr[i] ",DIRECT") rw_ok[i] = 1
      }
    }
    END {
      if (!seen_dns || !seen_sniffer || !seen_rules) exit 1
      if (!has_marker || !has_blk_end || !has_rej4 || !has_rej6) exit 1
      if (bad_sniff || bad_fb || bad_nsp || bad_ns) exit 1
      if (seen_ns && !ns_ok) exit 1
      for (k = 1; k <= fip_cnt; k++) {
        if (!fip_ok[k]) exit 1
      }
      for (i = 1; i <= rw_cnt; i++) {
        if (!rw_ok[i]) exit 1
      }
      exit 0
    }
  ' "$CFG" 2>/dev/null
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
      if [ ! -d /data/adb/modules/AdGuardHome ] || cmdline_has "$p" "/data/adb/modules/AdGuardHome"; then
        alive=1
      else
        kill "$p" 2>/dev/null
      fi
    fi
    if [ "$alive" = "0" ]; then
      kill_verified_ng "rmg_netguard/scripts/on_agh.sh" TERM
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
      kill_verified_ng "rmg_netguard/scripts/on_clash.sh" TERM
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
  local p port_ok=0
  p=$(agh_pid)
  [ "$p" != "0" ] && agh_port_up && port_ok=1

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

  if [ "$(mode_get)" = "auto" ] && [ "$(integ_get)" = "on" ]; then
    if [ "$port_ok" = "0" ] && active_profile && { [ ! -f "$FLAG_FB" ] || ! is_profile_patched "223.5.5.5"; }; then
      patch_clash "223.5.5.5" && touch "$FLAG_FB" && log_ev "INTEG" "AGH offline -> fallback 223.5.5.5 ($UUID)"
    elif [ "$port_ok" = "1" ] && [ -f "$FLAG_FB" ]; then
      if active_profile; then
        if patch_clash "$NS5591" && is_profile_patched "$NS5591"; then
          rm -f "$FLAG_FB" && log_ev "INTEG" "AGH online -> restored $NS5591"
        fi
      else
        rm -f "$FLAG_FB" && log_ev "INTEG" "AGH online -> cleared stale fallback flag"
      fi
    elif [ "$port_ok" = "1" ] && active_profile && ! is_profile_patched "$NS5591"; then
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
  clear_extra_if_bypass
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

# 核心 3：检测运行中的 Clash 内存配置是否落后于磁盘已补丁文件
# 基准时间取 max(service_running.lock mtime, :background/主进程 starttime)，目标时间取 max($CFG mtime, $META_OVERRIDE mtime)
clash_is_stale() {
  vpn_up || return 1
  active_profile || return 1
  local cfg_ts=0 ov_ts=0 tgt_ts=0 pid="" best_ts=0 lock_ts=0 p_ts="" btime="" ticks=""
  cfg_ts=$(stat -c %Y "$CFG" 2>/dev/null)
  case "$cfg_ts" in ''|*[!0-9]*) cfg_ts=0 ;; esac
  if [ -r "$META_OVERRIDE" ]; then
    ov_ts=$(stat -c %Y "$META_OVERRIDE" 2>/dev/null)
    case "$ov_ts" in ''|*[!0-9]*) ov_ts=0 ;; esac
  fi
  tgt_ts="$cfg_ts"
  [ "$ov_ts" -gt "$tgt_ts" ] && tgt_ts="$ov_ts"
  [ "$tgt_ts" -gt 0 ] || return 1

  local lock_file="/data/data/$META_PKG/files/service_running.lock"
  if [ -e "$lock_file" ]; then
    lock_ts=$(stat -c %Y "$lock_file" 2>/dev/null)
    case "$lock_ts" in ''|*[!0-9]*) lock_ts=0 ;; esac
    [ "$lock_ts" -gt "$best_ts" ] && best_ts="$lock_ts"
  fi

  btime=$(awk '/^btime[[:space:]]+/ { print $2; exit }' /proc/stat 2>/dev/null)
  case "$btime" in ''|*[!0-9]*) btime=0 ;; esac
  if [ "$btime" -gt 0 ]; then
    for pid in $(pidof "${META_PKG}:background" 2>/dev/null); do
      case "$pid" in ''|*[!0-9]*) continue ;; esac
      [ -r "/proc/$pid/stat" ] || continue
      ticks=$(awk '{ i = index($0, ")"); while ((j = index(substr($0, i + 1), ")")) > 0) i += j; s = substr($0, i + 2); n = split(s, a, /[[:space:]]+/); if (n >= 20) print a[20] }' "/proc/$pid/stat" 2>/dev/null)
      case "$ticks" in ''|*[!0-9]*) continue ;; esac
      p_ts=$(( btime + ticks / 100 ))
      [ "$p_ts" -gt "$best_ts" ] && best_ts="$p_ts"
    done
  fi
  [ "$best_ts" -gt 0 ] || return 1
  [ "$tgt_ts" -gt $(( best_ts + 2 )) ] && return 0
  return 1
}

# 安全无痛重载 Clash Meta（官方导出 ExternalControlActivity STOP_CLASH -> START_CLASH，不强杀进程）
clash_reload_safe() {
  local act="${META_PKG}/com.github.kr328.clash.ExternalControlActivity" i=0 down=0 up=0
  am start --activity-no-animation \
    -a "${META_PKG}.action.STOP_CLASH" \
    -n "$act" </dev/null >/dev/null 2>&1 9>&- || return 1
  while [ "$i" -lt 20 ]; do
    if ! vpn_up; then down=1; break; fi
    sleep 0.3 2>/dev/null || sleep 1
    i=$(( i + 1 ))
  done
  sleep 1
  am start --activity-no-animation \
    -a "${META_PKG}.action.START_CLASH" \
    -n "$act" </dev/null >/dev/null 2>&1 9>&- || return 1
  i=0
  while [ "$i" -lt 25 ]; do
    if vpn_up; then up=1; break; fi
    sleep 0.3 2>/dev/null || sleep 1
    i=$(( i + 1 ))
  done
  [ "$up" = "1" ] || return 1
  sleep 1
  if [ "$(mode_get)" = "auto" ]; then
    ensure_agh_direct_route
    [ "$(agh_pid)" != "0" ] && agh_port_up && ensure_tun_bypass
  fi
  log_ev "REPAIR" "reloaded Clash Meta safely via ExternalControlActivity (down=$down, up=$up)"
  if clash_is_stale; then
    return 2
  fi
  return 0
}

(return 0 2>/dev/null) || { echo "ng_clash.sh must be sourced by netguard.sh"; exit 1; }
