#!/usr/bin/env bash
# ============================================================
# 模块: 64_warp.sh
# 职责: 借用外部 WireProxy SOCKS，为 sing-box 管理 WARP 网站分流
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh, 30_route.sh, 50_v2ray_api.sh
# ============================================================

WARP_PROXY_FILE="/etc/wireguard/proxy.conf"
WARP_RULE_BASE_URL="https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set"
WARP_RULE_LOOKUP_URL="https://github.com/SagerNet/sing-geosite/tree/rule-set"
WARP_SCRIPT_DOC_URL="https://gitlab.com/fscarmen/warp"
WARP_SCRIPT_RAW_URL="https://gitlab.com/fscarmen/warp/-/raw/main/menu.sh"

warp_hr() {
  ui_hr
}

warp_meta_json() {
  meta_load | jq -c '
    (.warp // {mode:"off", rules:[]})
    | .mode = (if (.mode // "off") == "all" then "all" elif (.mode // "off") == "rules" then "rules" else "off" end)
    | .rules = [
        (.rules // [])[]?
        | select((.file // "") != "")
        | .tag = ("relay-" + ((.file // "" | sub("\\.srs$"; "")) | gsub("[^A-Za-z0-9_-]"; "-")))
      ]
  '
}

warp_mode_now() {
  warp_meta_json | jq -r '.mode // "off"' 2>/dev/null || echo "off"
}

warp_meta_rules_json() {
  warp_meta_json | jq -c '[.rules[]? | select((.tag // "") != "" and (.file // "") != "")] | unique_by(.tag)'
}

warp_meta_save_obj() {
  local warp_json="$1" meta_json
  meta_json="$(meta_load)"
  meta_json="$(echo "$meta_json" | jq --argjson w "$warp_json" '.warp = $w')" || return 1
  meta_save "$meta_json"
}

warp_meta_save_rules_obj() {
  local warp_json="$1"
  warp_json="$(echo "$warp_json" | jq '
    .mode = (if (.mode // "off") == "all" then "all" elif ((.rules // []) | length) > 0 then "rules" else "off" end)
    | .rules = (.rules // [])
  ')" || return 1
  warp_meta_save_obj "$warp_json"
}

warp_meta_normalize_obj() {
  local warp_json="$1"
  echo "$warp_json" | jq -c '
    .mode = (if (.mode // "off") == "all" then "all" elif ((.rules // []) | length) > 0 then "rules" else "off" end)
    | .rules = (.rules // [])
  '
}

# ---------- 原生 WARP（sing-box 内置 WireGuard endpoint） ----------

WARP_DEFAULT_ENDPOINT_HOST="engage.cloudflareclient.com"
WARP_DEFAULT_ENDPOINT_PORT=2408
WARP_DEFAULT_PEER_PUBKEY="bmXOC+F1FxEMF9dyiK2H5/1SUtzH0JuVo51h2wPfgyo="

warp_account_from_meta() {
  local meta_json="${1:-}"
  [ -n "$meta_json" ] || meta_json="$(meta_load 2>/dev/null || echo '{}')"
  printf '%s' "$meta_json" | jq -c '.warp.account // null' 2>/dev/null || echo "null"
}

warp_native_ready() {
  local meta_json="${1:-}"
  [ -n "$meta_json" ] || meta_json="$(meta_load 2>/dev/null || echo '{}')"
  printf '%s' "$meta_json" | jq -e '
    (.warp.account // null) as $a
    | ($a | type == "object")
    and (($a.private_key // "") != "")
    and (($a.peer_public_key // "") != "")
    and (($a.address // []) | length > 0)
  ' >/dev/null 2>&1
}

warp_backend_ready() {
  warp_native_ready || warp_wireproxy_ready
}

# 生成 WireGuard X25519 密钥对（输出: priv<TAB>pub）
warp_generate_wg_keypair() {
  local out priv pub
  if has_cmd sing-box; then
    out="$(sing-box generate wg-keypair 2>/dev/null || true)"
    priv="$(printf '%s\n' "$out" | awk -F': *' '/PrivateKey/ {print $2; exit}')"
    pub="$(printf '%s\n' "$out" | awk -F': *' '/PublicKey/ {print $2; exit}')"
    if [ -n "$priv" ] && [ -n "$pub" ]; then
      printf '%s\t%s\n' "$priv" "$pub"
      return 0
    fi
  fi
  if has_cmd wg; then
    priv="$(wg genkey 2>/dev/null || true)"
    [ -n "$priv" ] && pub="$(printf '%s' "$priv" | wg pubkey 2>/dev/null || true)"
    if [ -n "$priv" ] && [ -n "$pub" ]; then
      printf '%s\t%s\n' "$priv" "$pub"
      return 0
    fi
  fi
  if has_cmd openssl; then
    local pem
    pem="$(openssl genpkey -algorithm X25519 2>/dev/null || true)"
    if [ -n "$pem" ]; then
      priv="$(printf '%s' "$pem" | openssl pkey -outform DER 2>/dev/null | tail -c 32 | openssl base64 -A 2>/dev/null || true)"
      pub="$(printf '%s' "$pem" | openssl pkey -pubout -outform DER 2>/dev/null | tail -c 32 | openssl base64 -A 2>/dev/null || true)"
      if [ -n "$priv" ] && [ -n "$pub" ]; then
        printf '%s\t%s\n' "$priv" "$pub"
        return 0
      fi
    fi
  fi
  return 1
}

# 从 Cloudflare client_id (base64 3字节) 解码成 [b0, b1, b2] JSON 数组
warp_client_id_to_reserved_json() {
  local cid="${1:-}"
  [ -n "$cid" ] || { echo '[]'; return 0; }
  printf '%s' "$cid" | openssl base64 -d -A 2>/dev/null | od -An -tu1 -N 3 2>/dev/null \
    | awk '{ if (NF >= 3) printf "[%d,%d,%d]", $1, $2, $3; else print "[]" }'
}

# 向 Cloudflare 注册免费 WARP 账号并返回 account JSON
warp_register_account_json() {
  local pair priv pub ts resp v4 v6 cid reserved peer_pub
  pair="$(warp_generate_wg_keypair)" || {
    err "无法生成 WireGuard 密钥对（请确认已安装 sing-box 或 openssl）。"
    return 1
  }
  priv="${pair%%$'\t'*}"
  pub="${pair#*$'\t'}"
  ts="$(date -u '+%Y-%m-%dT%H:%M:%S.000Z')"

  resp="$(curl -fsSL --connect-timeout 10 --max-time 20 \
    -X POST "https://api.cloudflareclient.com/v0a2158/reg" \
    -H "Content-Type: application/json; charset=UTF-8" \
    -H "CF-Client-Version: a-6.11-2223" \
    -H "User-Agent: okhttp/3.12.1" \
    -d "$(jq -nc --arg k "$pub" --arg t "$ts" '{key:$k,install_id:"",fcm_token:"",tos:$t,type:"Android",locale:"en_US"}')" 2>/dev/null || true)"
  if [ -z "$resp" ] || ! printf '%s' "$resp" | jq -e '.config.interface.addresses.v4' >/dev/null 2>&1; then
    return 1
  fi

  v4="$(printf '%s' "$resp" | jq -r '.config.interface.addresses.v4 // ""')"
  v6="$(printf '%s' "$resp" | jq -r '.config.interface.addresses.v6 // ""')"
  cid="$(printf '%s' "$resp" | jq -r '.config.client_id // ""')"
  peer_pub="$(printf '%s' "$resp" | jq -r '.config.peers[0].public_key // ""')"
  [ -n "$peer_pub" ] || peer_pub="$WARP_DEFAULT_PEER_PUBKEY"
  reserved="$(warp_client_id_to_reserved_json "$cid")"
  [[ "$reserved" =~ ^\[.*\]$ ]] || reserved='[]'

  jq -nc \
    --arg priv "$priv" \
    --arg pub "$pub" \
    --arg peer_pub "$peer_pub" \
    --arg v4 "${v4}/32" \
    --arg v6 "${v6:+${v6}/128}" \
    --arg host "$WARP_DEFAULT_ENDPOINT_HOST" \
    --argjson port "$WARP_DEFAULT_ENDPOINT_PORT" \
    --argjson reserved "$reserved" '
    {
      private_key: $priv,
      public_key: $pub,
      peer_public_key: $peer_pub,
      address: ([$v4] + (if $v6 != "" then [$v6] else [] end)),
      reserved: $reserved,
      endpoint_host: $host,
      endpoint_port: $port
    }
  '
}

warp_enable_native_account() {
  local tmp_acc acc_json meta_json warp_json
  tmp_acc="$(mktemp /tmp/sb-warp-reg.XXXXXX)" || return 1
  _do_warp_reg() { warp_register_account_json > "$1"; }
  if ! run_with_spinner "正在向 Cloudflare 注册免费 WARP 凭证..." _do_warp_reg "$tmp_acc"; then
    rm -f "$tmp_acc" 2>/dev/null || true
    err "注册 WARP 失败：可能是当前机器无法连接 api.cloudflareclient.com 或请求被限频，请稍后重试。"
    return 1
  fi
  acc_json="$(cat "$tmp_acc" 2>/dev/null || true)"
  rm -f "$tmp_acc" 2>/dev/null || true
  if ! printf '%s' "$acc_json" | jq -e '.private_key and .peer_public_key' >/dev/null 2>&1; then
    err "WARP 返回数据无效，注册失败。"
    return 1
  fi
  meta_json="$(meta_load 2>/dev/null || echo '{}')"
  warp_json="$(warp_meta_json)"
  warp_json="$(printf '%s' "$warp_json" | jq --argjson acc "$acc_json" '.account = $acc')" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  # 若已有分流规则或处于全局模式，立即把出站切换并应用到 sing-box；否则先保存凭证
  local r_cnt w_mode
  r_cnt="$(printf '%s' "$warp_json" | jq '(.rules // []) | length')"
  w_mode="$(printf '%s' "$warp_json" | jq -r '.mode // "off"')"
  if [ "$w_mode" = "all" ] || [ "${r_cnt:-0}" -gt 0 ]; then
    warp_apply_meta_json_state "$meta_json" || return 1
  else
    meta_save "$meta_json" || return 1
  fi
  return 0
}

warp_set_custom_endpoint_menu() {
  warp_native_ready || { warn "请先启用内置 WARP。"; pause; return 1; }
  local cur_host cur_port raw host port meta_json warp_json
  cur_host="$(meta_load | jq -r --arg d "$WARP_DEFAULT_ENDPOINT_HOST" '.warp.account.endpoint_host // $d')"
  cur_port="$(meta_load | jq -r --argjson d "$WARP_DEFAULT_ENDPOINT_PORT" '.warp.account.endpoint_port // $d')"
  echo -e "  当前 Endpoint：${C}${cur_host}:${cur_port}${NC}"
  read -r -p "  请输入新的 Endpoint（格式 host:port，如 162.159.192.1:2408，回车取消）: " raw
  raw="$(trim_ws "${raw:-}")"
  [ -n "$raw" ] || return 0
  if [[ "$raw" =~ ^\[([^\]]+)\]:([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[2]}"
  elif [[ "$raw" =~ ^([^:]+):([0-9]+)$ ]]; then
    host="${BASH_REMATCH[1]}"; port="${BASH_REMATCH[2]}"
  else
    warn "格式无效，应为 host:port。"
    pause
    return 1
  fi
  if ! is_valid_port "$port"; then
    warn "端口无效：$port"
    pause
    return 1
  fi
  meta_json="$(meta_load)"
  warp_json="$(warp_meta_json | jq --arg h "$host" --argjson p "$port" '.account.endpoint_host = $h | .account.endpoint_port = $p')" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  warp_apply_meta_json_state "$meta_json" || return 1
  ui_flash_ok "WARP Endpoint 已更新为 ${host}:${port}。"
}

warp_meta_replace_in_meta_json() {
  local meta_json="$1" warp_json="$2" normalized
  normalized="$(warp_meta_normalize_obj "$warp_json")" || return 1
  echo "$meta_json" | jq --argjson w "$normalized" '.warp = $w'
}

warp_rule_tag_for_file() {
  local file="$1" base tag
  base="${file%.srs}"
  tag="${base//[^A-Za-z0-9_-]/-}"
  echo "relay-${tag}"
}

warp_rule_url_for_file() {
  echo "${WARP_RULE_BASE_URL}/$1"
}

warp_rule_add_meta_to_json() {
  local warp_json="$1" name="$2" file="$3" tag url
  tag="$(warp_rule_tag_for_file "$file")"
  url="$(warp_rule_url_for_file "$file")"
  echo "$warp_json" | jq --arg name "$name" --arg file "$file" --arg tag "$tag" --arg url "$url" '
    .mode = "rules"
    | .rules = ((.rules // []) + [{name:$name,file:$file,tag:$tag,url:$url}])
    | .rules |= unique_by(.tag)
  '
}

warp_rule_remove_meta_by_tags_json_from() {
  local warp_json="$1" tags_json="$2"
  echo "$warp_json" | jq --argjson tags "$tags_json" '
    .rules = [
      (.rules // [])[]
      | (.tag // "") as $tag
      | select(($tags | index($tag)) == null)
    ]
  '
}

warp_rule_remove_meta_by_files_json_from() {
  local warp_json="$1" files_json="$2"
  echo "$warp_json" | jq --argjson files "$files_json" '
    .rules = [
      (.rules // [])[]
      | (.file // "") as $file
      | select(($files | index($file)) == null)
    ]
  '
}

warp_normalize_rule_file() {
  split_rule_normalize_file "$@"
}

warp_validate_rule_file() {
  split_rule_validate_remote_file "$@"
}

warp_rule_add_meta() {
  local name="$1" file="$2" warp_json
  warp_json="$(warp_rule_add_meta_to_json "$(warp_meta_json)" "$name" "$file")" || return 1
  warp_meta_save_rules_obj "$warp_json"
}

warp_rule_remove_meta_by_tags_json() {
  local tags_json="$1" warp_json
  warp_json="$(warp_rule_remove_meta_by_tags_json_from "$(warp_meta_json)" "$tags_json")" || return 1
  warp_meta_save_rules_obj "$warp_json"
}

warp_rule_remove_meta_by_files_json() {
  local files_json="$1" warp_json
  warp_json="$(warp_rule_remove_meta_by_files_json_from "$(warp_meta_json)" "$files_json")" || return 1
  warp_meta_save_rules_obj "$warp_json"
}

warp_rule_clear_meta() {
  warp_meta_save_obj '{"mode":"off","rules":[]}'
}

warp_init_env() {
  [ "${_WARP_ENV_READY:-0}" = "1" ] && return 0
  if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    err "请使用 root 运行此脚本。"
    return 1
  fi
  has_cmd jq || { err "未找到 jq，无法管理 WARP 分流。"; return 1; }
  has_cmd curl || { err "未找到 curl，无法校验规则文件。"; return 1; }
  _WARP_ENV_READY=1
}

warp_require_singbox() {
  has_cmd sing-box || {
    err "尚未安装 sing-box，无法写入 WARP 分流规则。"
    warn "请先在主菜单进入「安装与卸载」安装 sing-box。"
    pause
    return 1
  }
  config_ensure_exists || { pause; return 1; }
  ensure_manager_file_permissions
}

warp_proxy_conf_bind_address() {
  [ -s "$WARP_PROXY_FILE" ] || return 1
  awk -F= '
    /^[[:space:]]*BindAddress[[:space:]]*=/ {
      value=$2
      gsub(/[[:space:]]/, "", value)
      if (value != "") print value
      exit
    }
  ' "$WARP_PROXY_FILE"
}

warp_ss_line_for_addr() {
  local addr="$1"
  [ -n "$addr" ] || return 1
  has_cmd ss || return 1
  ss -nltp 2>/dev/null | awk -v a="$addr" '$4 == a && $0 ~ /wireproxy/ {print; found=1; exit} END {exit !found}'
}

warp_wireproxy_socks_addr() {
  local addr
  addr="$(warp_proxy_conf_bind_address 2>/dev/null || true)"
  if [ -n "$addr" ] && warp_ss_line_for_addr "$addr" >/dev/null 2>&1; then
    echo "$addr"
    return 0
  fi
  has_cmd ss || return 1
  ss -nltp 2>/dev/null | awk '/wireproxy/ {print $4; found=1; exit} END {exit !found}'
}

warp_wireproxy_ready() {
  warp_wireproxy_socks_addr >/dev/null 2>&1
}

warp_wireproxy_port() {
  local addr port
  addr="$(warp_wireproxy_socks_addr)" || return 1
  port="${addr##*:}"
  port="${port%]}"
  [[ "$port" =~ ^[0-9]+$ ]] || return 1
  echo "$port"
}

warp_wireproxy_display() {
  local addr
  addr="$(warp_wireproxy_socks_addr 2>/dev/null || true)"
  [ -n "$addr" ] && echo "$addr" || echo "无"
}

warp_preset_rule() {
  case "$1" in
    1) echo "AI 服务|geosite-category-ai-!cn.srs" ;;
    2) echo "Google|geosite-google.srs" ;;
    3) echo "Netflix|geosite-netflix.srs" ;;
    4) echo "Disney+|geosite-disney.srs" ;;
    5) echo "YouTube|geosite-youtube.srs" ;;
    6) echo "TikTok|geosite-tiktok.srs" ;;
    *) return 1 ;;
  esac
}

warp_rules_count() {
  warp_meta_rules_json | jq 'length'
}

warp_rules_print_summary() {
  local rules_json count
  rules_json="$(warp_meta_rules_json)"
  count="$(echo "$rules_json" | jq 'length')"
  if [ "$count" -eq 0 ]; then
    echo "当前分流至 WARP 的服务：无"
    return 0
  fi
  echo "当前分流至 WARP 的服务："
  echo "$rules_json" | jq -r '.[] | "  - \(.name)：\(.file)"'
}

warp_rules_print_numbered() {
  local idx=0 file name display
  while IFS=$'\x01' read -r file name; do
    [ -z "$file" ] && continue
    idx=$((idx+1))
    display="$(split_rule_preset_display_name "$file")"
    [ -n "$display" ] || display="$name"
    [ -n "$display" ] || display="$file"
    printf '  %s. %s：%s\n' "$idx" "$display" "$file"
  done < <(warp_meta_rules_json | jq -r '.[] | (.file // "") + "" + (.name // "")')
}

warp_config_project_json() {
  local json="$1" rules_json="$2" ready="$3" port="${4:-0}" account_json="${5:-null}"
  [ -n "$account_json" ] || account_json="null"
  echo "$json" | jq \
    --argjson rules "$rules_json" \
    --argjson ready "$ready" \
    --argjson port "$port" \
    --argjson acc "$account_json" '
    def rule_set_array:
      ((.rule_set // []) | if type == "array" then . else [.] end);
    def has_native_acc:
      ($acc | type == "object")
      and (($acc.private_key // "") != "")
      and (($acc.peer_public_key // "") != "")
      and (($acc.address // []) | length > 0);
    ($rules | map(.tag // "") | unique) as $managed_tags
    |
    .route = (.route // {"rules":[],"final":"reject"})
    | .route.rules = (.route.rules // [])
    | .route.rules = (
        .route.rules
        | map(select(
            ((.outbound // "") != "warp")
            and ((rule_set_array | any(. as $tag | ($tag | startswith("warp-geosite-")) or (($managed_tags | index($tag)) != null))) | not)
          ))
      )
    | .route.rule_set = (
        ((.route.rule_set // [])
          | map(
              (.tag // "") as $tag
              | select((($tag | startswith("warp-geosite-")) or (($managed_tags | index($tag)) != null)) | not)
            )
        )
        + (if $ready then
            ($rules | map({type:"remote", tag:.tag, format:"binary", url:.url, http_client:{version:2,detour:"direct"}}))
          else [] end)
      )
    | .outbounds = (
        ((.outbounds // []) | map(select((.tag // "") != "warp")))
        + (if ($ready and (has_native_acc | not) and ($port > 0)) then
            [{type:"socks", tag:"warp", server:"127.0.0.1", server_port:$port}]
          else [] end)
      )
    | if ($ready and has_native_acc) then
        .endpoints = (
          ((.endpoints // []) | map(select((.tag // "") != "warp")))
          + [
              {
                type: "wireguard",
                tag: "warp",
                mtu: 1280,
                address: $acc.address,
                private_key: $acc.private_key,
                peers: [
                  (
                    {
                      address: ($acc.endpoint_host // "engage.cloudflareclient.com"),
                      port: ($acc.endpoint_port // 2408),
                      public_key: $acc.peer_public_key,
                      allowed_ips: ["0.0.0.0/0", "::/0"],
                      persistent_keepalive_interval: 25
                    }
                    + (if (($acc.reserved // []) | length) == 3 then {reserved: $acc.reserved} else {} end)
                  )
                ]
              }
            ]
        )
      else
        if .endpoints? != null then
          .endpoints |= map(select((.tag // "") != "warp"))
          | if (.endpoints | length) == 0 then del(.endpoints) else . end
        else . end
      end
  '
}

warp_apply_meta_json_state() {
  local meta_json="$1" json warp_json rules_json ready port acc_json projected rebuilt w_mode
  warp_require_singbox || return 1
  warp_json="$(echo "$meta_json" | jq -c '
    (.warp // {mode:"off", rules:[]})
    | .mode = (if (.mode // "off") == "all" then "all" elif (.mode // "off") == "rules" then "rules" else "off" end)
    | .rules = [
        (.rules // [])[]?
        | select((.file // "") != "")
        | .tag = ("relay-" + ((.file // "" | sub("\\.srs$"; "")) | gsub("[^A-Za-z0-9_-]"; "-")))
      ]
  ')" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  json="$(config_load)"
  w_mode="$(echo "$warp_json" | jq -r '.mode // "off"')"
  if [ "$w_mode" = "rules" ]; then
    rules_json="$(echo "$warp_json" | jq -c '[.rules[]? | select((.tag // "") != "" and (.file // "") != "")] | unique_by(.tag)')" || return 1
  else
    rules_json='[]'
  fi
  ready=false
  port=0
  acc_json="$(warp_account_from_meta "$meta_json")"
  if warp_native_ready "$meta_json"; then
    ready=true
  elif warp_wireproxy_ready; then
    ready=true
    port="$(warp_wireproxy_port)" || return 1
    acc_json="null"
  fi
  projected="$(warp_config_project_json "$json" "$rules_json" "$ready" "$port" "$acc_json")" || return 1
  rebuilt="$(route_rebuild "$projected" "$meta_json")" || return 1
  _warp_apply_quiet() { _CONFIG_APPLY_QUIET_OK=1 config_and_meta_apply "$1" "$2"; }
  run_with_spinner "正在应用 WARP 分流配置..." _warp_apply_quiet "$rebuilt" "$meta_json"
}

warp_toggle_all_mode() {
  local meta_json warp_json cur_mode r_cnt
  warp_require_singbox || return 1
  cur_mode="$(warp_mode_now)"
  if [ "$cur_mode" = "all" ]; then
    meta_json="$(meta_load)"
    warp_json="$(warp_meta_json)"
    r_cnt="$(printf '%s' "$warp_json" | jq '(.rules // []) | length')"
    if [ "${r_cnt:-0}" -gt 0 ]; then
      warp_json="$(printf '%s' "$warp_json" | jq '.mode = "rules"')" || return 1
    else
      warp_json="$(printf '%s' "$warp_json" | jq '.mode = "off"')" || return 1
    fi
    meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
    warp_apply_meta_json_state "$meta_json" || { pause; return 1; }
    if [ "${r_cnt:-0}" -gt 0 ]; then
      ui_flash_ok "已关闭全部流量走 WARP，恢复按网站分流。"
    else
      ui_flash_ok "已关闭全部流量走 WARP，恢复直连。"
    fi
    return 0
  fi

  warp_require_wireproxy_ready || return 1
  meta_json="$(meta_load)"
  warp_json="$(warp_meta_json | jq '.mode = "all"')" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  warp_apply_meta_json_state "$meta_json" || { pause; return 1; }
  ui_flash_ok "已开启全部出口流量走 WARP（已有中转规则仍优先生效）。"
  return 0
}

warp_apply_current_state() {
  warp_apply_meta_json_state "$(meta_load)"
}

warp_require_wireproxy_ready() {
  if warp_backend_ready; then
    return 0
  fi
  # 若未就绪，允许在添加规则时直接一键注册内置 WARP
  say "检测到尚未启用内置 WARP，正在自动注册免费凭证..."
  if warp_enable_native_account; then
    ok "内置 WARP 已启用。"
    return 0
  fi
  err "WARP 未就绪，请稍后重试。"
  pause
  return 1
}

warp_add_preset_rules() {
  local raw="$1" picks=() names=() files=() pick item name file files_json meta_json relay_json warp_json was_all=0
  warp_require_singbox || return 1
  warp_require_wireproxy_ready || return 1
  [ "$(warp_mode_now)" = "all" ] && was_all=1
  mapfile -t picks < <(parse_plus_selections "$raw")
  [ "${#picks[@]}" -gt 0 ] || return 1
  for pick in "${picks[@]}"; do
    if ! [[ "$pick" =~ ^[1-6]$ ]]; then
      err "只能使用 1-6，并用 + 连接。"
      pause
      return 1
    fi
  done
  for pick in "${picks[@]}"; do
    item="$(warp_preset_rule "$pick")" || return 1
    name="${item%%|*}"
    file="${item#*|}"
    names+=("$name")
    files+=("$file")
  done
  files_json="$(split_rule_files_json_from_args "${files[@]}")" || return 1
  split_rule_confirm_relay_to_warp "$files_json" || {
    warn "已取消，未修改 WARP 分流规则。"
    pause
    return 0
  }
  meta_json="$(meta_load)"
  relay_json="$(relay_rule_remove_meta_by_files_json_from "$(relay_meta_json)" "$files_json")" || return 1
  warp_json="$(warp_meta_json)"
  for pick in "${!files[@]}"; do
    warp_json="$(warp_rule_add_meta_to_json "$warp_json" "${names[$pick]}" "${files[$pick]}")" || return 1
  done
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  warp_apply_meta_json_state "$meta_json" || return 1
  if [ "$was_all" -eq 1 ]; then
    ui_flash_ok "原为全部流量走 WARP（无需单独添加），已切回按网站分流并应用所选规则。"
  else
    ui_flash_ok "WARP 分流规则已应用。"
  fi
}

warp_custom_rule_menu() {
  local raw file name files_json meta_json relay_json warp_json was_all=0
  warp_require_singbox || return 1
  warp_require_wireproxy_ready || return 1
  [ "$(warp_mode_now)" = "all" ] && was_all=1
  clear
  print_rect_title "自定义网站规则" 50
  echo -e "  ${D}说明：填入 SagerNet 规则名（如 openai），该网站流量将走 WARP。${NC}"
  echo -e "  ${D}规则列表：${WARP_RULE_LOOKUP_URL}${NC}"
  echo ""
  read -r -p "  请输入规则名（回车返回）：" raw
  [ -n "${raw:-}" ] || return 0
  file="$(warp_normalize_rule_file "$raw")" || { pause; return 1; }
  if ! warp_validate_rule_file "$file"; then
    err "未在 SagerNet rule-set 中找到：$file"
    pause
    return 1
  fi
  name="自定义：${file%.srs}"
  files_json="$(split_rule_files_json_from_args "$file")" || return 1
  split_rule_confirm_relay_to_warp "$files_json" || {
    warn "已取消，未修改 WARP 分流规则。"
    pause
    return 0
  }
  meta_json="$(meta_load)"
  relay_json="$(relay_rule_remove_meta_by_files_json_from "$(relay_meta_json)" "$files_json")" || return 1
  warp_json="$(warp_rule_add_meta_to_json "$(warp_meta_json)" "$name" "$file")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  warp_apply_meta_json_state "$meta_json" || return 1
  if [ "$was_all" -eq 1 ]; then
    ui_flash_ok "原为全部流量走 WARP（无需单独添加），已切回按网站分流并添加：$file"
  else
    ui_flash_ok "自定义 WARP 分流已添加：$file"
  fi
}

warp_rules_delete_menu() {
  local rules_json count raw n tag tags_json has_delete_all=0 meta_json warp_json
  local -a idx=()
  local -a selected_tags=()
  rules_json="$(warp_meta_rules_json)"
  count="$(echo "$rules_json" | jq 'length')"
  [ "$count" -gt 0 ] || { warn "当前没有可删除的 WARP 分流。"; pause; return 0; }

  clear
  print_rect_title "删除分流规则" 50
  echo -e "  ${D}当前分流至 WARP 的服务：${NC}"
  warp_rules_print_numbered
  echo ""
  echo -e "  ${R}99.${NC} ${UI_TXT}删除全部分流${NC}"
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  echo -e "  ${D}提示：多个编号用 + 连接，例如 1+3${NC}"
  read -r -p "  请输入要删除的编号（回车返回）：" raw
  [ -n "${raw:-}" ] || return 0
  [ "$raw" = "0" ] && return 0

  mapfile -t idx < <(parse_plus_selections "$raw")
  [ "${#idx[@]}" -gt 0 ] || { warn "未选择任何分流。"; pause; return 0; }
  for n in "${idx[@]}"; do
    [ "$n" = "99" ] && has_delete_all=1
  done
  if [ "$has_delete_all" = "1" ]; then
    if [ "${#idx[@]}" -ne 1 ]; then
      err "删除全部分流不能和其它编号一起使用。"
      pause
      return 1
    fi
    ask_confirm_yn "确认删除全部 WARP 分流？(y/N): " || return 0
    warp_json="$(warp_meta_json | jq '.mode = "off" | .rules = []')" || return 1
    meta_json="$(warp_meta_replace_in_meta_json "$(meta_load)" "$warp_json")" || return 1
    warp_apply_meta_json_state "$meta_json" || return 1
    ui_flash_ok "已删除全部 WARP 分流。"
    return 0
  fi

  for n in "${idx[@]}"; do
    if ! [[ "$n" =~ ^[0-9]+$ ]] || [ "$n" -lt 1 ] || [ "$n" -gt "$count" ]; then
      err "编号超出范围：$n"
      pause
      return 1
    fi
    tag="$(echo "$rules_json" | jq -r --argjson i "$((n-1))" '.[$i].tag')"
    [ -n "$tag" ] && [ "$tag" != "null" ] && selected_tags+=("$tag")
  done
  tags_json="$(printf '%s\n' "${selected_tags[@]}" | jq -R . | jq -s '.')" || { pause; return 1; }
  warp_json="$(warp_rule_remove_meta_by_tags_json_from "$(warp_meta_json)" "$tags_json")" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$(meta_load)" "$warp_json")" || return 1
  warp_apply_meta_json_state "$meta_json" || return 1
  ui_flash_ok "已删除指定 WARP 分流。"
}

warp_print_header() {
  print_rect_title "WARP 分流" 54
  echo -e "  ${D}说明：让指定网站或全部出口流量改走 Cloudflare IP，其他流量不受影响。${NC}"
  echo ""
}

warp_print_status() {
  local w_mode
  w_mode="$(warp_mode_now)"
  ui_thin_hr 54
  if [ "$w_mode" = "all" ]; then
    local ep_host ep_port
    ep_host="$(meta_load 2>/dev/null | jq -r --arg d "$WARP_DEFAULT_ENDPOINT_HOST" '.warp.account.endpoint_host // $d')"
    ep_port="$(meta_load 2>/dev/null | jq -r --argjson d "$WARP_DEFAULT_ENDPOINT_PORT" '.warp.account.endpoint_port // $d')"
    ui_kv_line "当前状态" "${G}● 全部出口流量走 WARP${NC} ${D}(${ep_host}:${ep_port})${NC}"
    echo -e "            ${D}所有直连出口已走 WARP，无需单独添加；选下方网站将切回按网站分流。${NC}"
  elif warp_native_ready; then
    local ep_host ep_port
    ep_host="$(meta_load 2>/dev/null | jq -r --arg d "$WARP_DEFAULT_ENDPOINT_HOST" '.warp.account.endpoint_host // $d')"
    ep_port="$(meta_load 2>/dev/null | jq -r --argjson d "$WARP_DEFAULT_ENDPOINT_PORT" '.warp.account.endpoint_port // $d')"
    ui_kv_line "当前状态" "${G}● 已就绪${NC} ${D}(${ep_host}:${ep_port})${NC}"
    if warp_wireproxy_ready; then
      echo -e "            ${Y}! 已切换为内置 WARP，旧版外部 WireProxy 可自行卸载。${NC}"
    fi
  elif warp_wireproxy_ready; then
    ui_kv_line "当前状态" "${Y}● 旧版外部 WireProxy${NC} ${D}($(warp_wireproxy_display))${NC}"
  else
    ui_kv_line "当前状态" "${D}○ 未开启（选择下方任意项将自动配置）${NC}"
  fi
  echo ""
  split_rule_overview_lines | sed 's/^/  /'
  ui_thin_hr 54
  echo ""
}

warp_advanced_menu() {
  clear
  print_rect_title "WARP 高级设置" 50
  echo -e "  ${D}说明：若默认连接不稳定，可更换 Cloudflare 优选地址或重新注册免费凭证。${NC}"
  echo ""
  echo -e "  ${C}1.${NC} ${UI_TXT}修改 WARP 连接地址（优选 IP:端口）${NC}"
  echo -e "  ${C}2.${NC} ${UI_TXT}重新注册免费 WARP 凭证${NC}"
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  local w_sub
  read -r -p "  请选择（回车返回）: " w_sub
  case "$(trim_ws "${w_sub:-}")" in
    1) warp_set_custom_endpoint_menu || true ;;
    2)
      if warp_enable_native_account; then
        ui_flash_ok "已重新注册 WARP 凭证。"
      else
        pause
      fi
      ;;
  esac
}

warp_manager_menu() {
  local act count w_mode
  warp_init_env || { pause; return 0; }
  while true; do
    clear
    warp_print_header
    warp_print_status
    count="$(warp_rules_count)"
    w_mode="$(warp_mode_now)"

    echo -e "  ${C}1.${NC} ${UI_TXT}AI 服务${NC}"
    echo -e "  ${C}2.${NC} ${UI_TXT}Google${NC}"
    echo -e "  ${C}3.${NC} ${UI_TXT}Netflix${NC}"
    echo -e "  ${C}4.${NC} ${UI_TXT}Disney+${NC}"
    echo -e "  ${C}5.${NC} ${UI_TXT}YouTube${NC}"
    echo -e "  ${C}6.${NC} ${UI_TXT}TikTok${NC}"
    echo -e "  ${C}7.${NC} ${UI_TXT}自定义网站规则${NC}"
    if [ "$count" -gt 0 ]; then
      echo -e "  ${R}8.${NC} ${UI_TXT}删除分流规则${NC}"
    fi
    if [ "$w_mode" = "all" ]; then
      echo -e "  ${Y}9.${NC} ${UI_TXT}关闭全部流量走 WARP${NC}"
    else
      echo -e "  ${G}9.${NC} ${UI_TXT}全部出口流量走 WARP${NC}"
    fi
    echo -e "  ${D}e. 高级设置${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    echo -e "  ${D}提示：1-6 支持多选（如 1+3）${NC}"
    read -r -p "  请选择操作（回车返回）: " act
    act="$(trim_ws "${act:-}")"
    case "$act" in
      0|q|Q|"") return 0 ;;
      7) warp_custom_rule_menu || true ;;
      8) [ "$count" -gt 0 ] && warp_rules_delete_menu || { warn "当前没有可删除的分流规则。"; sleep 1; } ;;
      9) warp_toggle_all_mode || true ;;
      e|E) warp_advanced_menu || true ;;
      *)
        if [[ "$act" =~ ^[1-6]([+,\ ]+[1-6])*$ ]]; then
          warp_add_preset_rules "$act" || true
        else
          warn "无效输入：$act"
          sleep 1
        fi
        ;;
    esac
  done
}
