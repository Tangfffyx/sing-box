#!/usr/bin/env bash
# ============================================================
# 模块: 70_export.sh
# 职责: 客户端配置导出（链接生成 + 多格式输出）
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh, 20_protocol.sh,
#       30_route.sh, 40_relay.sh, 50_v2ray_api.sh
# ============================================================

# ---------- 编码工具 ----------

b64_std_no_wrap() {
  printf '%s' "${1:-}" | openssl base64 -A 2>/dev/null | tr -d '\n'
}

url_encode() {
  printf '%s' "${1:-}" | jq -sRr @uri
}

# ---------- V2RayN 链接构建器（每协议一个函数） ----------

build_v2rayn_ss_link() {
  local server="$1" port="$2" method="$3" password="$4" name="$5"
  local userinfo enc
  userinfo="${method}:${password}"
  enc="$(b64_std_no_wrap "$userinfo")"
  printf 'ss://%s@%s:%s#%s' "$enc" "$server" "$port" "$(url_encode "$name")"
}

build_v2rayn_vmess_ws_link() {
  local server="$1" uuid="$2" host="$3" path="$4" name="$5"
  local payload enc
  payload="$(jq -nc \
    --arg ps "$name" \
    --arg add "$server" \
    --arg port "443" \
    --arg id "$uuid" \
    --arg aid "0" \
    --arg scy "auto" \
    --arg net "ws" \
    --arg type "none" \
    --arg host "$host" \
    --arg path "$path" \
    --arg tls "tls" \
    --arg sni "$host" \
    '{v:"2",ps:$ps,add:$add,port:$port,id:$id,aid:$aid,scy:$scy,net:$net,type:$type,host:$host,path:$path,tls:$tls,sni:$sni}')"
  enc="$(b64_std_no_wrap "$payload")"
  printf 'vmess://%s' "$enc"
}

build_v2rayn_vless_reality_link() {
  local server="$1" port="$2" uuid="$3" sni="$4" pbk="$5" sid="$6" flow="$7" name="$8"
  printf 'vless://%s@%s:%s?encryption=none&flow=%s&security=reality&sni=%s&fp=chrome&pbk=%s&sid=%s&type=tcp#%s' \
    "$uuid" "$server" "$port" \
    "$(url_encode "$flow")" \
    "$(url_encode "$sni")" \
    "$(url_encode "$pbk")" \
    "$(url_encode "$sid")" \
    "$(url_encode "$name")"
}

build_v2rayn_vless_ws_link() {
  local server="$1" uuid="$2" host="$3" path="$4" name="$5"
  printf 'vless://%s@%s:443?encryption=none&security=tls&sni=%s&type=ws&host=%s&path=%s#%s' \
    "$uuid" "$server" \
    "$(url_encode "$host")" \
    "$(url_encode "$host")" \
    "$(url_encode "$path")" \
    "$(url_encode "$name")"
}

build_v2rayn_anytls_link() {
  local server="$1" port="$2" password="$3" sni="$4" name="$5"
  # password 不做 url_encode：AnyTLS 客户端（mihomo/QX）实际未对 userinfo 做
  # URL 解码，编码后的 %2B/%3D 会被当成字面字符导致密码不匹配。
  # base64 字符集（A-Za-z0-9+/=）在 URL userinfo 中无歧义，可直接使用。
  printf 'anytls://%s@%s:%s?sni=%s&fp=chrome&insecure=1#%s' \
    "$password" "$server" "$port" \
    "$(url_encode "$sni")" \
    "$(url_encode "$name")"
}

build_v2rayn_trojan_link() {
  local server="$1" port="$2" password="$3" sni="$4" name="$5"
  printf 'trojan://%s@%s:%s?security=tls&sni=%s&allowInsecure=1#%s' \
    "$(url_encode "$password")" "$server" "$port" \
    "$(url_encode "$sni")" \
    "$(url_encode "$name")"
}

build_v2rayn_tuic_link() {
  local server="$1" port="$2" uuid="$3" password="$4" sni="$5" name="$6"
  printf 'tuic://%s:%s@%s:%s?sni=%s&alpn=%s&allow_insecure=1&congestion_control=bbr&udp_relay_mode=native#%s' \
    "$uuid" "$(url_encode "$password")" "$server" "$port" \
    "$(url_encode "$sni")" \
    "$(url_encode "h3")" \
    "$(url_encode "$name")"
}

build_v2rayn_hysteria2_link() {
  local server="$1" port="$2" password="$3" sni="$4" obfs_type="$5" obfs_pass="$6" name="$7" hop_range="${8:-}"
  local query="sni=$(url_encode "$sni")&insecure=1"
  if [ -n "$obfs_type" ]; then
    query="${query}&obfs=$(url_encode "$obfs_type")&obfs-password=$(url_encode "$obfs_pass")"
  fi
  if [ -n "$hop_range" ]; then
    query="${query}&mport=$(url_encode "$hop_range")"
  fi
  # 按 Hysteria2 官方 URI 规范：主端口保持监听端口，跳跃范围通过 mport 参数传递。
  printf 'hysteria2://%s@%s:%s/?%s#%s' \
    "$(url_encode "$password")" "$server" "$port" "$query" "$(url_encode "$name")"
}

# mieru 作者定义的"简单分享链接"：mierus://用户名:密码@地址?profile=&port=&protocol=
# 用户名含 @（如 hann@mieru-80），必须编码；profile 用节点名，导入后一眼认得出。
build_mierus_link() {
  local server="$1" port="$2" username="$3" password="$4" name="$5"
  printf 'mierus://%s:%s@%s?profile=%s&port=%s&protocol=TCP' \
    "$(url_encode "$username")" "$(url_encode "$password")" "$server" \
    "$(url_encode "$name")" "$port"
}

# 从 meta 取某 hy2 节点的跳跃范围 "42310-45545"，没有返回空。
hy2_export_hop_range() {
  local tag="$1" meta_json="${2:-}"
  [ -n "$meta_json" ] || meta_json="$(meta_load 2>/dev/null || echo '{}')"
  hy2_hop_range_from_meta "$meta_json" "$tag"
}

# ---------- 终端二维码 ----------

print_terminal_qr() {
  local uri="${1:-}" qr_pkg="qrencode"
  [ -n "$uri" ] || return 1
  [ "${PKG_MANAGER:-}" = "apk" ] && qr_pkg="libqrencode-tools"
  if ! has_cmd qrencode; then
    if [ "${EUID:-$(id -u)}" -eq 0 ] && [ "${PKG_MANAGER:-unknown}" != "unknown" ]; then
      local _PKG_INSTALL_QUIET=1
      run_with_spinner "正在安装二维码工具 (${qr_pkg})..." install_pkg "$qr_pkg" || true
    fi
  fi
  if has_cmd qrencode; then
    qrencode -t ANSIUTF8 -m 1 "$uri" 2>/dev/null || qrencode -t UTF8 -m 1 "$uri" 2>/dev/null
    return $?
  fi
  if [ "${PKG_MANAGER:-}" = "apk" ]; then
    warn "二维码工具安装失败，请直接复制上方链接。"; tech_detail "手动安装：apk add libqrencode-tools"
  else
    warn "二维码工具安装失败，请直接复制上方链接。"; tech_detail "手动安装：apt install -y qrencode"
  fi
  return 1
}

build_socks_pairing_uri() {
  local server="$1" port="$2" username="$3" password="$4"
  local host_fmt
  host_fmt="$(format_host_for_uri "$server")"
  printf 'socks5://%s:%s@%s:%s' "$(url_encode "$username")" "$(url_encode "$password")" "$host_fmt" "$port"
}

# ---------- 导出上下文收集 ----------

export_collect_context() {
  local json="$1" force_ip="${2:-0}"
  local ip ws_domain vm_domain inventory

  ensure_public_ip_cached "$force_ip"
  ip="${_CACHED_PUBLIC_IP:-IP}"

  ws_domain="example.com"
  vm_domain="example.com"
  inventory="$(protocol_entry_inventory "$json")"

  if printf '%s\n' "$inventory" | awk -F '\x01' '$2 == "vless-ws" {found=1} END{exit !found}'; then
    read -r -p "  请输入 vless-ws 域名（回车默认 example.com）: " ws_domain
    ws_domain="$(trim_ws "${ws_domain:-}")"
    ws_domain="${ws_domain:-example.com}"
  fi
  if printf '%s\n' "$inventory" | awk -F '\x01' '$2 == "vmess-ws" {found=1} END{exit !found}'; then
    read -r -p "  请输入 vmess-ws 域名（回车默认 example.com）: " vm_domain
    vm_domain="$(trim_ws "${vm_domain:-}")"
    vm_domain="${vm_domain:-example.com}"
  fi

  jq -n --arg ip "$ip" --arg wsd "$ws_domain" --arg vmd "$vm_domain" '{ip:$ip,ws_domain:$wsd,vm_domain:$vmd}'
}

# 公共单节点导出数据生成（安装完成页、首页导出、用户详情导出共用，确保三处参数完全一致）
# 输出通过全局变量返回：_EXP_LINK / _EXP_CLASH / _EXP_QX / _EXP_ERROR / _EXP_IS_SOCKS
_export_build_node_lines() {
  local tag="$1" proto="$2" port="$3" sni="$4" path="$5" sid="$6" method="$7" server_p="$8"
  local obfs_type="$9" obfs_pass="${10}" out_name="${11}" uuid="${12}" pass="${13}" flow="${14}"
  local ip="${15}" host_fmt="${16}" ws_domain="${17}" vm_domain="${18}" meta_json="${19}"
  local pw_out="" hop_range="" reality_public_key=""

  _EXP_LINK=""
  _EXP_CLASH=""
  _EXP_QX=""
  _EXP_ERROR=""
  _EXP_IS_SOCKS=0

  case "$proto" in
    vless-reality)
      [ -z "$uuid" ] && return 1
      reality_public_key="$(printf '%s\n' "$meta_json" | jq -r --arg t "$tag" '.[$t].public_key // ""')"
      if [ -z "$reality_public_key" ] || [ "$reality_public_key" = "PUBLIC_KEY_MISSING" ]; then
        _EXP_ERROR="缺少 Reality 公钥，暂无法导出链接与二维码（建议卸载后重新安装该节点）"
        return 0
      fi
      _EXP_LINK="$(build_v2rayn_vless_reality_link "$host_fmt" "$port" "$uuid" "$sni" "$reality_public_key" "$sid" "$flow" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: vless, server: \"${ip}\", port: ${port}, uuid: \"${uuid}\", network: tcp, udp: true, tls: true, flow: ${flow}, servername: \"${sni}\", reality-opts: {public-key: \"${reality_public_key}\", short-id: \"${sid}\"}, client-fingerprint: chrome}"
      _EXP_QX="vless=${host_fmt}:${port}, method=none, password=${uuid}, obfs=over-tls, obfs-host=${sni}, reality-base64-pubkey=${reality_public_key}, reality-hex-shortid=${sid}, vless-flow=${flow}, udp-relay=true, tag=${out_name}"
      ;;
    anytls)
      [ -z "$pass" ] && return 1
      _EXP_LINK="$(build_v2rayn_anytls_link "$host_fmt" "$port" "$pass" "$sni" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: anytls, server: \"${ip}\", port: ${port}, password: \"${pass}\", client-fingerprint: chrome, udp: true, sni: \"${sni}\", skip-cert-verify: true}"
      _EXP_QX="anytls=${host_fmt}:${port}, password=${pass}, over-tls=true, tls-host=${sni}, tls-verification=false, udp-relay=true, tag=${out_name}"
      ;;
    shadowsocks)
      [ -z "$pass" ] && return 1
      if [ -n "$server_p" ]; then pw_out="${server_p}:${pass}"; else pw_out="$pass"; fi
      _EXP_LINK="$(build_v2rayn_ss_link "$host_fmt" "$port" "$method" "$pw_out" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: ss, server: \"${ip}\", port: ${port}, cipher: ${method}, password: \"${pw_out}\", udp: true}"
      _EXP_QX="shadowsocks=${host_fmt}:${port}, method=${method}, password=${pw_out}, udp-relay=true, tag=${out_name}"
      ;;
    trojan)
      [ -z "$pass" ] && return 1
      _EXP_LINK="$(build_v2rayn_trojan_link "$host_fmt" "$port" "$pass" "$sni" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: trojan, server: \"${ip}\", port: ${port}, password: \"${pass}\", client-fingerprint: chrome, udp: true, sni: \"${sni}\", skip-cert-verify: true}"
      _EXP_QX="trojan=${host_fmt}:${port}, password=${pass}, over-tls=true, tls-host=${sni}, tls-verification=false, fast-open=false, udp-relay=true, tag=${out_name}"
      ;;
    vmess-ws)
      [ -z "$uuid" ] && return 1
      _EXP_LINK="$(build_v2rayn_vmess_ws_link "$ip" "$uuid" "$vm_domain" "${path}" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: vmess, server: \"${ip}\", port: 443, uuid: \"${uuid}\", alterId: 0, cipher: auto, udp: true, tls: true, network: ws, servername: \"${vm_domain}\", ws-opts: {path: \"${path}\", headers: {Host: \"${vm_domain}\"}}}"
      _EXP_QX="vmess=${host_fmt}:443, method=chacha20-poly1305, password=${uuid}, obfs=wss, obfs-host=${vm_domain}, obfs-uri=${path}, fast-open=false, udp-relay=true, tag=${out_name}"
      ;;
    vless-ws)
      [ -z "$uuid" ] && return 1
      _EXP_LINK="$(build_v2rayn_vless_ws_link "$host_fmt" "$uuid" "$ws_domain" "${path}" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: vless, server: \"${ip}\", port: 443, uuid: \"${uuid}\", udp: true, tls: true, network: ws, servername: \"${ws_domain}\", ws-opts: {path: \"${path}\", headers: {Host: \"${ws_domain}\"}}}"
      _EXP_QX="vless=${host_fmt}:443, method=none, password=${uuid}, obfs=wss, obfs-host=${ws_domain}, obfs-uri=${path}, fast-open=false, udp-relay=true, tag=${out_name}"
      ;;
    hysteria2)
      [ -z "$pass" ] && return 1
      hop_range="$(hy2_export_hop_range "$tag" "$meta_json")"
      _EXP_LINK="$(build_v2rayn_hysteria2_link "$host_fmt" "$port" "$pass" "$sni" "$obfs_type" "$obfs_pass" "$out_name" "$hop_range")"
      _EXP_CLASH="- {name: \"${out_name}\", type: hysteria2, server: \"${ip}\", port: ${port}, password: \"${pass}\", sni: \"${sni}\", skip-cert-verify: true"
      [ -n "$obfs_type" ] && _EXP_CLASH="${_EXP_CLASH}, obfs: ${obfs_type}, obfs-password: \"${obfs_pass}\""
      [ -n "$hop_range" ] && _EXP_CLASH="${_EXP_CLASH}, ports: \"${hop_range}\", hop-interval: 30"
      _EXP_CLASH="${_EXP_CLASH}}"
      _EXP_QX="hysteria2=${host_fmt}:${port}, password=${pass}, tls-host=${sni}, tls-verification=false, udp-relay=true"
      [ -n "$hop_range" ] && _EXP_QX="${_EXP_QX}, port-hopping=${hop_range}, port-hopping-interval=30"
      [ "$obfs_type" = "gecko" ] && _EXP_QX="${_EXP_QX}, gecko-password=${obfs_pass}"
      [ "$obfs_type" = "salamander" ] && _EXP_QX="${_EXP_QX}, salamander-password=${obfs_pass}"
      _EXP_QX="${_EXP_QX}, tag=${out_name}"
      ;;
    tuic)
      [ -z "$uuid" ] && return 1
      [ -z "$pass" ] && return 1
      _EXP_LINK="$(build_v2rayn_tuic_link "$host_fmt" "$port" "$uuid" "$pass" "$sni" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: tuic, server: \"${ip}\", port: ${port}, uuid: \"${uuid}\", password: \"${pass}\", alpn: [h3], disable-sni: false, reduce-rtt: false, udp-relay-mode: native, congestion-controller: bbr, skip-cert-verify: true, sni: \"${sni}\"}"
      ;;
    mieru)
      [ -z "$out_name" ] && return 1
      [ -z "$pass" ] && return 1
      _EXP_LINK="$(build_mierus_link "$host_fmt" "$port" "$out_name" "$pass" "$out_name")"
      _EXP_CLASH="- {name: \"${out_name}\", type: mieru, server: \"${ip}\", port: ${port}, transport: TCP, udp: true, username: \"${out_name}\", password: \"${pass}\"}"
      _EXP_QX="mieru=${host_fmt}:${port}, username=${out_name}, password=${pass}, fast-open=false, udp-relay=true, udp-over-tcp=true, tag=${out_name}"
      ;;
    socks)
      [ -z "$out_name" ] && return 1
      [ -z "$pass" ] && return 1
      _EXP_IS_SOCKS=1
      _EXP_LINK="$(build_socks_pairing_uri "$ip" "$port" "$out_name" "$pass")"
      ;;
    *)
      return 1
      ;;
  esac
  return 0
}

# 独立清屏二维码视图（导出页与装完节点展示页共用）
show_qr_codes_page() {
  local title="$1" qr_idx_file="$2"
  local qr_id qr_label qr_uri _ret
  clear
  print_rect_title "${title:-节点二维码}" 46
  while IFS=$'\x01' read -r qr_id qr_label qr_uri; do
    [ -n "$qr_uri" ] || continue
    echo -e "\n  ${C}▸ ${qr_label}${NC}"
    print_terminal_qr "$qr_uri" || true
  done < "$qr_idx_file"
  echo ""
  read -r -p "  按回车返回: " _ret || true
}

# 渲染单个节点卡片（只输出链接，不直接刷二维码；可选把可扫码项追加到 $4 文件）
export_single_node_after_install() {
  local json="$1" entry_key="$2" meta_json="${3:-}" qr_out_file="${4:-}"
  [ -n "$meta_json" ] || meta_json="$(meta_load 2>/dev/null || echo '{}')"
  ensure_public_ip_cached 0
  local ip="${_CACHED_PUBLIC_IP:-IP}"
  if [ -z "$ip" ] || [ "$ip" = "IP" ]; then
    warn "未能获取本机公网 IP，暂不生成链接；请检查网络后在「导出配置」中查看。"
    return 0
  fi
  local host_fmt
  host_fmt="$(format_host_for_uri "$ip")"
  local row tag proto port sni path sid method server_p obfs_type obfs_pass name uuid pass flow
  row="$(printf '%s\n' "$json" | jq -r --arg ek "$entry_key" "${JQ_SHARED}"'
    .inbounds[]? | select((.tag // "") == $ek)
    | . as $in | ($in | detect_protocol) as $proto
    | ($in.users // [])[0]? // {}
    | [
        ($in.tag // ""), $proto, (($in.listen_port // 0) | tostring),
        ($in.tls.server_name // "www.icloud.com"), (if ($in.transport | type) == "object" then $in.transport.path else null end // "/"),
        ($in.tls.reality.short_id[0] // ""), ($in.method // "2022-blake3-aes-128-gcm"),
        ($in.password // ""), ($in.obfs.type // ""), ($in.obfs.password // ""),
        (.name // .username // ""), (.uuid // ""), (.password // ""), (.flow // "xtls-rprx-vision")
      ] | join("\u0001")
  ' | head -n1)"
  [ -n "$row" ] || return 0
  IFS=$'\x01' read -r tag proto port sni path sid method server_p obfs_type obfs_pass name uuid pass flow <<< "$row"

  _export_build_node_lines "$tag" "$proto" "$port" "$sni" "$path" "$sid" "$method" "$server_p" \
    "$obfs_type" "$obfs_pass" "$name" "$uuid" "$pass" "$flow" "$ip" "$host_fmt" "example.com" "example.com" "$meta_json" || return 0

  if [ -n "$_EXP_ERROR" ]; then
    echo -e "\n  ${C}▸ ${name}${NC}"
    warn "$_EXP_ERROR"
    return 0
  fi

  if [ "$_EXP_IS_SOCKS" -eq 1 ]; then
    echo -e "\n  ${C}▸ ${name}${NC} ${D}（中转对接串，请复制粘贴到中转机）${NC}"
    echo -e "    ${G}${_EXP_LINK}${NC}"
    return 0
  fi

  echo -e "\n  ${C}▸ ${name}${NC}"
  [ -n "$_EXP_LINK" ]  && echo -e "    ${D}通用${NC}  ${_EXP_LINK}"
  [ -n "$_EXP_CLASH" ] && echo -e "    ${D}Clash${NC} ${_EXP_CLASH}"
  [ -n "$_EXP_QX" ]    && echo -e "    ${D}QX${NC}    ${_EXP_QX}"
  if [ -n "$qr_out_file" ] && [ -n "$_EXP_LINK" ]; then
    printf '0\x01%s\x01%s\n' "$name" "$_EXP_LINK" >> "$qr_out_file"
  fi
}

# 装完节点后统一展示本次新增节点链接（默认不显示二维码，按 m 进入独立二维码页）
export_nodes_after_install() {
  local json="$1" meta_json="$2"
  shift 2
  local -a keys=("$@")
  [ "${#keys[@]}" -gt 0 ] || return 0

  local qr_tmp body_tmp k act
  qr_tmp="$(mktemp)"
  body_tmp="$(mktemp)"
  _after_install_cleanup() {
    rm -f "$qr_tmp" "$body_tmp" >/dev/null 2>&1 || true
  }
  trap '_after_install_cleanup; trap - RETURN' RETURN

  # 管理员订阅链接：放在最上面，二维码页排第一
  local sub_url=""
  ensure_public_ip_cached 0
  sub_url="$(sub_url_for_user admin || true)"
  if [ -n "$sub_url" ]; then
    {
      echo -e "\n  ${C}▸ 订阅链接${NC}"
      echo -e "    ${G}${sub_url}${NC}"
      echo -e "    ${D}重置订阅：用户管理 → 管理用户 → 重置订阅${NC}"
    } >> "$body_tmp"
    printf '0\x01%s\x01%s\n' "订阅链接" "$sub_url" >> "$qr_tmp"
  fi

  for k in "${keys[@]}"; do
    export_single_node_after_install "$json" "$k" "$meta_json" "$qr_tmp" >> "$body_tmp" || true
  done

  if [ ! -t 0 ] || [ ! -t 1 ]; then
    cat "$body_tmp"
    echo ""
    return 0
  fi

  if [ ! -s "$qr_tmp" ]; then
    cat "$body_tmp"
    echo ""
    pause
    return 0
  fi

  local first_render=1
  while true; do
    if [ "$first_render" -eq 1 ]; then
      first_render=0
      cat "$body_tmp"
    else
      clear
      print_rect_title "节点配置" 50
      cat "$body_tmp"
    fi
    echo ""
    read -r -p "  输入 m 查看二维码，回车返回: " act || return 0
    act="$(trim_ws "${act:-}")"
    case "$act" in
      ""|0|q|Q) return 0 ;;
      m|M)
        show_qr_codes_page "节点二维码" "$qr_tmp"
        ;;
      *)
        warn "无效输入：$act"
        sleep 1
        ;;
    esac
  done
}

# ---------- 主导出函数 ----------

export_configs() {
  local filter_user="${1:-}" locked_user=0
  [ "$filter_user" = "__admin__" ] && filter_user="admin"
  [ -n "$filter_user" ] && locked_user=1
  init_manager_env || { pause; return 0; }

  local json meta_json ctx ip ws_domain vm_domain relay_users_nl db_json=""
  local tag proto port sni path sid method server_p obfs_type obfs_pass
  local name uuid pass flow out_name target_file business_user safe_user
  json="$(config_load)"
  meta_json="$(meta_load 2>/dev/null || echo '{}')"
  [ -n "$meta_json" ] || meta_json='{}'
  if user_db_exists; then
    db_json="$(user_db_load 2>/dev/null || true)"
  fi

  local -a biz_users=()
  if [ -n "$db_json" ]; then
    mapfile -t biz_users < <(printf '%s\n' "$db_json" | jq -r '.users | keys[] | select(. != "admin")' 2>/dev/null)
  fi

  # 交互模式从主菜单进入时默认直接显示管理员节点，减少一步选择
  if [ "$locked_user" -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then
    filter_user="admin"
  fi

  ctx="$(export_collect_context "$json")"
  IFS=$'\x01' read -r ip ws_domain vm_domain < <(
    printf '%s\n' "$ctx" | jq -r '[.ip, .ws_domain, .vm_domain] | join("\u0001")'
  )

  # 缺少公网 IP 时绝不输出字面量 IP 假链接和废二维码
  if [ -z "$ip" ] || [ "$ip" = "IP" ]; then
    clear
    print_rect_title "导出配置" 50
    err "未能获取本机公网 IP，暂未生成链接和二维码。"
    warn "请检查服务器网络连接后重试。"
    pause
    return 0
  fi

  relay_users_nl="$(relay_list_table "$json" | awk -F '\x01' 'NF >= 2 {print $2}' | awk 'NF' | sort -u)"

  local direct_tmp relay_tmp user_dir qr_idx_file
  direct_tmp="$(mktemp)"
  relay_tmp="$(mktemp)"
  user_dir="$(mktemp -d)"
  qr_idx_file="$(mktemp)"
  _export_cleanup() {
    rm -rf "$user_dir" >/dev/null 2>&1 || true
    rm -f "$direct_tmp" "$relay_tmp" "$qr_idx_file" >/dev/null 2>&1 || true
  }
  trap '_export_cleanup; trap - RETURN' RETURN

  local host_fmt
  host_fmt="$(format_host_for_uri "$ip")"
  local can_switch_users=0
  if [ "$locked_user" -eq 0 ] && [ "${#biz_users[@]}" -gt 0 ]; then
    can_switch_users=1
  fi

  while true; do
    : > "$direct_tmp"
    : > "$relay_tmp"
    : > "$qr_idx_file"
    rm -f "$user_dir"/*.tmp 2>/dev/null || true

    clear
    print_rect_title "导出配置" 50

    # 若指定导出某个已停用用户，显式提醒避免误以为当前可直接连
    if [ -n "$filter_user" ] && [ -n "$db_json" ]; then
      local _u_en _u_reason _u_st_text
      IFS=$'\x01' read -r _u_en _u_reason < <(
        printf '%s\n' "$db_json" | jq -r --arg u "$filter_user" '
          (.users[$u] // null) as $v
          | if $v == null then "missing\u0001"
            else [($v.enabled | tostring), ($v.disabled_reason // "")] | join("\u0001") end
        '
      )
      if [ "$_u_en" = "false" ]; then
        case "$_u_reason" in
          quota_exceeded|quota) _u_st_text="超流量停用" ;;
          expired) _u_st_text="已过期停用" ;;
          *) _u_st_text="手动停用" ;;
        esac
        echo ""
        warn "注意：用户 ${filter_user} 当前处于【${_u_st_text}】状态，以下链接在重新启用前无法连接。"
      fi
    fi

    local qr_seq=0
    _register_qr_entry() {
      local label="$1" uri="$2"
      qr_seq=$((qr_seq + 1))
      printf '%s\x01%s\x01%s\n' "$qr_seq" "$label" "$uri" >> "$qr_idx_file"
    }

    # 订阅链接：放在最上面，二维码页排第一
    if [ -n "$filter_user" ]; then
      local sub_url=""
      sub_url="$(sub_url_for_user "$filter_user" || true)"
      echo -e "\n  ${C}▸ 订阅链接${NC}"
      if [ -n "$sub_url" ]; then
        echo -e "    ${G}${sub_url}${NC}"
        echo -e "    ${D}重置订阅：用户管理 → 管理用户 → 重置订阅${NC}"
        _register_qr_entry "订阅链接" "$sub_url"
      else
        echo -e "    ${Y}! 订阅服务暂未开启成功，稍后重新进入本页会自动重试。${NC}"
      fi
    fi

    # 单次 jq 展开全部 inbound × user，减少高频子进程 fork
    while IFS=$'\x01' read -r tag proto port sni path sid method server_p obfs_type obfs_pass name uuid pass flow; do
      [ -z "$name" ] && continue
      out_name="$name"

      if [[ "$name" == *"@"* ]]; then
        business_user="$(user_business_name "$name")"
        if [ -n "$filter_user" ] && [ "$filter_user" != "$business_user" ]; then
          continue
        fi
        safe_user="$(printf '%s' "$business_user" | tr '/ ' '__')"
        target_file="${user_dir}/${safe_user}.tmp"
      else
        if [ -n "$filter_user" ] && [ "$filter_user" != "admin" ]; then
          continue
        fi
        if printf '%s\n' "$relay_users_nl" | grep -Fxq "$name"; then
          target_file="$relay_tmp"
        else
          target_file="$direct_tmp"
        fi
      fi

      _export_build_node_lines "$tag" "$proto" "$port" "$sni" "$path" "$sid" "$method" "$server_p" \
        "$obfs_type" "$obfs_pass" "$out_name" "$uuid" "$pass" "$flow" "$ip" "$host_fmt" "$ws_domain" "$vm_domain" "$meta_json" || continue

      if [ -n "$_EXP_ERROR" ]; then
        {
          echo -e "\n  ${Y}▸ ${out_name}${NC}"
          echo -e "    ${Y}! ${_EXP_ERROR}${NC}"
        } >> "$target_file"
        continue
      fi

      if [ "$_EXP_IS_SOCKS" -eq 1 ]; then
        {
          echo -e "\n  ${C}▸ ${out_name}${NC} ${D}（中转对接串，请复制粘贴到中转机）${NC}"
          echo -e "    ${D}对接串${NC} ${_EXP_LINK}"
        } >> "$target_file"
        continue
      fi

      _register_qr_entry "$out_name" "$_EXP_LINK"
      {
        echo -e "\n  ${C}▸ ${out_name}${NC}"
        [ -n "$_EXP_LINK" ]  && echo -e "    ${D}通用${NC}  ${_EXP_LINK}"
        [ -n "$_EXP_CLASH" ] && echo -e "    ${D}Clash${NC} ${_EXP_CLASH}"
        [ -n "$_EXP_QX" ]    && echo -e "    ${D}QX${NC}    ${_EXP_QX}"
      } >> "$target_file"
    done < <(
      printf '%s\n' "$json" | jq -r "${JQ_SHARED}"'
        [.inbounds[]?]
        | sort_by(protocol_sort_index(.tag // ""))
        | .[]
        | . as $in
        | ($in | detect_protocol) as $proto
        | ($in.users // [])[]?
        | [
            ($in.tag // ""),
            $proto,
            (($in.listen_port // 0) | tostring),
            ($in.tls.server_name // "www.icloud.com"),
            (if ($in.transport | type) == "object" then $in.transport.path else null end // "/"),
            ($in.tls.reality.short_id[0] // ""),
            ($in.method // "2022-blake3-aes-128-gcm"),
            ($in.password // ""),
            ($in.obfs.type // ""),
            ($in.obfs.password // ""),
            (.name // .username // ""),
            (.uuid // ""),
            (.password // ""),
            (.flow // "xtls-rprx-vision")
          ] | join("\u0001")
      '
    )

    if [ -z "$filter_user" ] || [ "$filter_user" = "admin" ]; then
      echo -e "\n  ${B}直连节点${NC}"
      if [ -s "$direct_tmp" ]; then
        cat "$direct_tmp"
      else
        echo -e "    ${D}暂无直连节点${NC}"
      fi

      if [ -s "$relay_tmp" ] || [ -z "$filter_user" ]; then
        echo -e "\n  ${B}中转节点${NC}"
        if [ -s "$relay_tmp" ]; then
          cat "$relay_tmp"
        else
          echo -e "    ${D}暂无中转节点${NC}"
        fi
      fi
    fi

    if [ "$filter_user" != "admin" ]; then
      local user_file printed=0 user_name
      while IFS= read -r user_file; do
        [ -n "$user_file" ] || continue
        printed=1
        user_name="$(basename "$user_file" .tmp)"
        echo -e "\n  ${B}用户：${user_name}${NC}"
        cat "$user_file"
      done < <(find "$user_dir" -maxdepth 1 -type f -name '*.tmp' 2>/dev/null | LC_ALL=C sort)

      if [ "$printed" -eq 0 ] && [ -n "$filter_user" ]; then
        echo -e "\n  ${Y}用户 ${filter_user} 暂无可用节点（请确认已分配节点且已启用）。${NC}"
      elif [ "$printed" -eq 0 ]; then
        echo -e "\n  ${B}用户节点${NC}"
        echo -e "    ${D}暂无其他用户节点${NC}"
      fi
    fi

    echo ""
    if [ ! -t 0 ] || [ ! -t 1 ]; then
      pause
      break
    fi

    # 交互模式：数字切换用户，m 进入独立清屏二维码页
    if [ "$can_switch_users" -eq 1 ]; then
      local u_idx=2 u_name cur_mark=""
      [ "$filter_user" = "admin" ] && cur_mark="${G}(当前)${NC}" || cur_mark=""
      echo -e "  ${C}1.${NC} ${UI_TXT}管理员${NC} ${cur_mark}"
      for u_name in "${biz_users[@]}"; do
        [ "$filter_user" = "$u_name" ] && cur_mark="${G}(当前)${NC}" || cur_mark=""
        echo -e "  ${C}${u_idx}.${NC} ${UI_TXT}${u_name}${NC} ${cur_mark}"
        u_idx=$((u_idx + 1))
      done
      echo ""
    fi

    local act switched=0
    while true; do
      if [ "$can_switch_users" -eq 1 ]; then
        read -r -p "  输入用户编号切换，输入 m 查看二维码，回车返回: " act || return 0
      else
        read -r -p "  输入 m 查看二维码，回车返回: " act || return 0
      fi
      act="$(trim_ws "${act:-}")"
      case "$act" in
        ""|0|q|Q) return 0 ;;
        m|M)
          if [ "$qr_seq" -le 0 ]; then
            warn "当前暂无可生成二维码的节点。"
          else
            show_qr_codes_page "节点二维码" "$qr_idx_file"
            switched=1
            break
          fi
          ;;
        *)
          if [ "$can_switch_users" -eq 1 ] && [[ "$act" =~ ^[0-9]+$ ]]; then
            if [ "$act" -eq 1 ]; then
              filter_user="admin"
              switched=1
              break
            elif [ "$act" -ge 2 ] && [ "$act" -le $((${#biz_users[@]} + 1)) ]; then
              filter_user="${biz_users[$((act - 2))]}"
              switched=1
              break
            fi
          fi
          warn "无效输入：$act"
          ;;
      esac
    done
    [ "$switched" -eq 1 ] || break
  done
}
