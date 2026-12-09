#!/usr/bin/env bash
# ============================================================
# 模块: 65_subscription.sh
# 职责: 用户订阅链接——每台机器自带极简订阅服务（py/sub_server.py），
#       返回 base64 通用链接 + subscription-userinfo 流量/到期响应头（小火箭格式）
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh, 30_route.sh, 50_v2ray_api.sh,
#       60_user_db.sh, 63_telegram_bot.sh（python3）, 70_export.sh（链接构建）
# 数据: tokens.json {用户: {uid, token}}；index.json {tokens: {随机码: {user, uid, body}}}；
#       server.json {port}。节点内容由脚本生成，流量与到期由服务每次请求实时读用户库。
# ============================================================

# ---------- 随机码 ----------

sub_tokens_load() {
  if [ -s "$SUB_TOKENS_FILE" ] && jq -e 'type == "object"' "$SUB_TOKENS_FILE" >/dev/null 2>&1; then
    cat "$SUB_TOKENS_FILE"
  else
    echo '{}'
  fi
}

# 随机码文件专用锁：后台任务与交互操作同时补发新码时不会互相覆盖
_sub_with_tokens_lock() {
  mkdir -p "$SUB_DIR" 2>/dev/null || return 1
  chmod 700 "$SUB_DIR" 2>/dev/null || true
  (
    flock -w 10 9 || exit 1
    "$@"
  ) 9>"${SUB_DIR}/.tokens.lock"
}

# 按用户库校正随机码：沿用有效旧码；新用户、同名新号（uid 变化）补发新码；已删除用户的码作废。
# 有变化才写盘；回显校正后的 tokens JSON。
sub_tokens_reconcile() {
  _sub_with_tokens_lock _sub_tokens_reconcile_body "$@"
}

_sub_tokens_reconcile_body() {
  local db_json="$1" tokens kept name uid
  tokens="$(sub_tokens_load)"
  kept="$(jq -nc --argjson db "$db_json" --argjson t "$tokens" '
    reduce (($db.users // {}) | to_entries[]) as $e ({};
      ($t[$e.key] // null) as $old
      | if $old != null
           and (($old.uid // "") | tostring) == (($e.value.uid // "") | tostring)
           and ((($old.token // "") | tostring) | test("^[A-Za-z0-9]{32}$"))
        then .[$e.key] = $old else . end)
  ')" || return 1
  while IFS=$'\x01' read -r name uid; do
    [ -n "$name" ] || continue
    kept="$(printf '%s' "$kept" | jq -c --arg n "$name" --arg u "$uid" --arg tk "$(random_url_safe_password 32)" \
      '.[$n] = {uid: $u, token: $tk}')" || return 1
  done < <(printf '%s' "$db_json" | jq -r --argjson t "$kept" '
    (.users // {}) | to_entries[] | select($t[.key] == null)
    | [.key, ((.value.uid // "") | tostring)] | join("\u0001")
  ')
  if [ "$(printf '%s' "$kept" | jq -Sc .)" != "$(printf '%s' "$tokens" | jq -Sc .)" ]; then
    atomic_write_json_file "$SUB_TOKENS_FILE" "$kept" "订阅随机码" >/dev/null || return 1
  fi
  printf '%s\n' "$kept"
}

# 重置某用户的随机码：旧链接立即失效
sub_reset_token() {
  local username="$1" db_json
  db_json="$(user_db_load)" || return 1
  _sub_with_tokens_lock _sub_reset_token_body "$db_json" "$username" || return 1
  sub_refresh_index >/dev/null 2>&1 || true
}

_sub_reset_token_body() {
  local db_json="$1" username="$2" tokens uid
  tokens="$(_sub_tokens_reconcile_body "$db_json")" || return 1
  uid="$(printf '%s' "$db_json" | jq -r --arg u "$username" '(.users[$u].uid // "") | tostring')"
  tokens="$(printf '%s' "$tokens" | jq -c --arg n "$username" --arg u "$uid" --arg tk "$(random_url_safe_password 32)" \
    '.[$n] = {uid: $u, token: $tk}')" || return 1
  atomic_write_json_file "$SUB_TOKENS_FILE" "$tokens" "订阅随机码" >/dev/null
}

# ---------- 订阅内容 ----------

# 当前可用的公网 IP：优先本次会话已获取的，其次 meta 缓存（后台任务不联网查询）
sub_public_ip() {
  if [ -n "${_CACHED_PUBLIC_IP:-}" ] && [ "$_CACHED_PUBLIC_IP" != "IP" ]; then
    printf '%s' "$_CACHED_PUBLIC_IP"
    return 0
  fi
  [ -s "$META_FILE" ] || return 1
  local ip
  ip="$(jq -r '.public_ip // ""' "$META_FILE" 2>/dev/null || true)"
  [ -n "$ip" ] && [ "$ip" != "null" ] && [ "$ip" != "IP" ] || return 1
  printf '%s' "$ip"
}

# 生成 index.json：每个用户 = 导出页里他的全部通用链接（不含 SOCKS 对接串），base64 打包。
# 停用用户的节点已从配置移除，沿用其上一份内容，让他在客户端里仍能看到已用满/已过期。
sub_refresh_index() {
  user_db_exists || return 0
  local json db_json meta_json tokens old_index ip host_fmt
  json="$(config_load)" || return 1
  db_json="$(user_db_load)" || return 1
  meta_json="$(meta_load 2>/dev/null || echo '{}')"
  [ -n "$meta_json" ] || meta_json='{}'
  tokens="$(sub_tokens_reconcile "$db_json")" || return 1
  ip="$(sub_public_ip)" || return 0
  host_fmt="$(format_host_for_uri "$ip")"
  old_index='{}'
  if [ -s "$SUB_INDEX_FILE" ] && jq -e 'type == "object"' "$SUB_INDEX_FILE" >/dev/null 2>&1; then
    old_index="$(cat "$SUB_INDEX_FILE")"
  fi

  local links_tmp tag proto port sni path sid method server_p obfs_type obfs_pass name uuid pass flow owner
  links_tmp="$(mktemp)" || return 1
  while IFS=$'\x01' read -r tag proto port sni path sid method server_p obfs_type obfs_pass name uuid pass flow; do
    [ -n "$name" ] || continue
    _export_build_node_lines "$tag" "$proto" "$port" "$sni" "$path" "$sid" "$method" "$server_p" \
      "$obfs_type" "$obfs_pass" "$name" "$uuid" "$pass" "$flow" "$ip" "$host_fmt" "example.com" "example.com" "$meta_json" || continue
    [ -z "$_EXP_ERROR" ] && [ "$_EXP_IS_SOCKS" -eq 0 ] && [ -n "$_EXP_LINK" ] || continue
    owner="$(user_business_name "$name")"
    printf '%s\x01%s\n' "$owner" "$_EXP_LINK" >> "$links_tmp"
  done < <(
    printf '%s\n' "$json" | jq -r "${JQ_SHARED}"'
      [.inbounds[]?] | sort_by(protocol_sort_index(.tag // "")) | .[]
      | . as $in | ($in | detect_protocol) as $proto
      | ($in.users // [])[]?
      | [($in.tag // ""), $proto, (($in.listen_port // 0) | tostring),
         ($in.tls.server_name // "www.icloud.com"), (if ($in.transport | type) == "object" then $in.transport.path else null end // "/"),
         ($in.tls.reality.short_id[0] // ""), ($in.method // "2022-blake3-aes-128-gcm"),
         ($in.password // ""), ($in.obfs.type // ""), ($in.obfs.password // ""),
         (.name // .username // ""), (.uuid // ""), (.password // ""), (.flow // "xtls-rprx-vision")]
      | join("\u0001")
    '
  )

  local -A user_links=()
  local owner_link
  while IFS= read -r owner_link; do
    [ -n "$owner_link" ] || continue
    owner="${owner_link%%$'\x01'*}"
    user_links["$owner"]+="${owner_link#*$'\x01'}"$'\n'
  done < "$links_tmp"
  rm -f "$links_tmp"

  local out='{"tokens":{}}' user uid token links body
  while IFS=$'\x01' read -r user uid token; do
    [ -n "$token" ] || continue
    links="${user_links[$user]:-}"
    links="${links%$'\n'}"
    if [ -z "$links" ] && [ "$(jq -r --arg u "$user" '.users[$u].enabled == false' <<<"$db_json")" = "true" ]; then
      body="$(jq -r --arg u "$user" --arg uid "$uid" \
        '[(.tokens // {})[] | select(.user == $u and ((.uid // "") | tostring) == $uid) | .body][0] // ""' <<<"$old_index")"
    elif [ -n "$links" ]; then
      body="$(b64_std_no_wrap "$links")"
    else
      body=""
    fi
    out="$(jq -c --arg tk "$token" --arg u "$user" --arg uid "$uid" --arg b "$body" \
      '.tokens[$tk] = {user: $u, uid: $uid, body: $b}' <<<"$out")" || return 1
  done < <(jq -r 'to_entries[] | [.key, ((.value.uid // "") | tostring), (.value.token // "")] | join("\u0001")' <<<"$tokens")

  if [ "$(jq -Sc . <<<"$out")" != "$(jq -Sc . <<<"$old_index")" ]; then
    atomic_write_json_file "$SUB_INDEX_FILE" "$out" "订阅内容" >/dev/null || return 1
  fi
  return 0
}

# ---------- 订阅服务 ----------

sub_server_port() {
  local port=""
  [ -s "$SUB_SERVER_FILE" ] && port="$(jq -r '.port // ""' "$SUB_SERVER_FILE" 2>/dev/null || true)"
  [[ "$port" =~ ^[0-9]+$ ]] && [ "$port" -ge 1 ] && [ "$port" -le 65535 ] || return 1
  printf '%s' "$port"
}

_sub_port_free() {
  local port="$1" json
  json="$(config_load 2>/dev/null || echo '{}')"
  config_port_in_use_by_layer "$json" "$port" tcp && return 1
  [ -z "$(system_port_owner "$port" tcp 2>/dev/null || true)" ]
}

# 端口：固定 25889；被占用时换一个空闲高位端口；定下来后写入 server.json 不再变
sub_ensure_port() {
  sub_server_port >/dev/null && return 0
  local port="" candidate tries=0
  if _sub_port_free "$SUB_DEFAULT_PORT"; then
    port="$SUB_DEFAULT_PORT"
  else
    while [ "$tries" -lt 40 ]; do
      candidate=$(( 10000 + (RANDOM * 32768 + RANDOM) % 40000 ))
      if _sub_port_free "$candidate"; then port="$candidate"; break; fi
      tries=$((tries + 1))
    done
  fi
  [ -n "$port" ] || return 1
  atomic_write_json_file "$SUB_SERVER_FILE" "$(jq -nc --argjson p "$port" '{port: $p}')" "订阅服务设置" >/dev/null
}

sub_write_app() {
  mkdir -p "$(dirname "$SUB_APP")"
  local repo_py=""
  if [ -n "${BASH_SOURCE[0]:-}" ]; then
    repo_py="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/py/sub_server.py"
  fi
  if [ -n "$repo_py" ] && [ -f "$repo_py" ]; then
    cp -f "$repo_py" "$SUB_APP"
  else
    cat > "$SUB_APP" <<'PY'
# __EMBED_PY__:py/sub_server.py
PY
  fi
  chmod 700 "$SUB_APP" >/dev/null 2>&1 || true
}

sub_service_installed() {
  case "$INIT_SYSTEM" in
    systemd) [ -f "/etc/systemd/system/${SUB_SERVICE}.service" ] ;;
    openrc) [ -f "/etc/init.d/${SUB_SERVICE}" ] ;;
    *) return 1 ;;
  esac
}

sub_service_running() {
  case "$INIT_SYSTEM" in
    systemd) systemctl is-active --quiet "$SUB_SERVICE" 2>/dev/null ;;
    openrc) openrc_service_running "$SUB_SERVICE" ;;
    *) return 1 ;;
  esac
}

# 安装/刷新并启动订阅服务（装 sing-box 时调用；更新脚本后重写程序并重启）
sub_install_service() {
  tg_require_python3 || return 1
  user_db_exists || ensure_user_manager_ready >/dev/null 2>&1 || true
  sub_ensure_port || { err "未能为订阅服务找到空闲端口。"; return 1; }
  sub_write_app || return 1
  sub_refresh_index >/dev/null 2>&1 || true
  case "$INIT_SYSTEM" in
    systemd)
      cat > "/etc/systemd/system/${SUB_SERVICE}.service" <<EOF
[Unit]
Description=Sing-box User Subscription
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/env python3 ${SUB_APP} ${SUB_DIR} ${USER_DB_FILE}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl enable "$SUB_SERVICE" >/dev/null 2>&1 || true
      systemctl restart "$SUB_SERVICE" || return 1
      ;;
    openrc)
      cat > "/etc/init.d/${SUB_SERVICE}" <<EOF
#!/sbin/openrc-run
description="Sing-box User Subscription"
command="/usr/bin/env"
command_args="python3 ${SUB_APP} ${SUB_DIR} ${USER_DB_FILE}"
command_background=true
pidfile="/run/${SUB_SERVICE}.pid"
depend() {
  need net
}
EOF
      chmod +x "/etc/init.d/${SUB_SERVICE}"
      openrc_enable_service "$SUB_SERVICE" default >/dev/null 2>&1 || true
      rc-service "$SUB_SERVICE" restart >/dev/null 2>&1 || return 1
      ;;
    *)
      err "无法识别系统的服务管理方式，无法开启订阅服务。"; tech_detail "需要 systemd 或 OpenRC"
      return 1
      ;;
  esac
}

sub_stop_service() {
  case "$INIT_SYSTEM" in
    systemd)
      systemctl stop "$SUB_SERVICE" >/dev/null 2>&1 || true
      systemctl disable "$SUB_SERVICE" >/dev/null 2>&1 || true
      rm -f "/etc/systemd/system/${SUB_SERVICE}.service" >/dev/null 2>&1 || true
      systemctl daemon-reload >/dev/null 2>&1 || true
      ;;
    openrc)
      openrc_stop_service "$SUB_SERVICE" >/dev/null 2>&1 || true
      openrc_disable_service "$SUB_SERVICE" default >/dev/null 2>&1 || true
      rm -f "/etc/init.d/${SUB_SERVICE}" >/dev/null 2>&1 || true
      ;;
  esac
  rm -f "$SUB_APP" >/dev/null 2>&1 || true
}

# 后台任务与改动后调用：服务已开启才刷新内容，从不在后台安装
sub_refresh_if_enabled() {
  sub_server_port >/dev/null || return 0
  sub_refresh_index
}

# ---------- 展示 ----------

# 显示某用户的订阅链接：老机器首次显示时补开服务；内容在后台刷新，不让页面等待。
# 成功时回显链接，失败回显空。
sub_url_for_user() {
  local username="$1" ip port token db_json
  user_db_exists || return 1
  if ! sub_service_installed || ! sub_server_port >/dev/null; then
    if [ -t 1 ] && [ -t 2 ]; then
      run_with_spinner "正在开启订阅服务..." sub_install_service >&2 || return 1
    else
      sub_install_service >/dev/null 2>&1 || return 1
    fi
  fi
  ip="$(sub_public_ip)" || return 1
  port="$(sub_server_port)" || return 1
  db_json="$(user_db_load)" || return 1
  token="$(sub_tokens_reconcile "$db_json" | jq -r --arg u "$username" '.[$u].token // ""')"
  [ -n "$token" ] || return 1
  ( sub_refresh_index >/dev/null 2>&1 & ) >/dev/null 2>&1
  printf 'http://%s:%s/%s' "$(format_host_for_uri "$ip")" "$port" "$token"
}
