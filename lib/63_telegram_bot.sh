#!/usr/bin/env bash
# ============================================================
# 模块: 63_telegram_bot.sh
# 职责: Telegram Bot 配置、中心服务、节点上报、绑定链接
# 依赖: 00_base.sh, 01_utils.sh, 60_user_db.sh, 80_installer.sh
# ============================================================

tg_config_min_template() {
  cat <<'JSON'
{
  "enabled": false,
  "role": "",
  "bot_token": "",
  "bot_username": "",
  "admin_chat_ids": [],
  "listen_host": "0.0.0.0",
  "listen_port": 25888,
  "center_url": "",
  "access_secret": "",
  "vps_id": "",
  "vps_name": "",
  "notify_threshold": 90,
  "expire_warn_days": 3,
  "reports": {},
  "bindings": [],
  "pending_bind_tokens": {},
  "user_settings": {},
  "notify_state": {},
  "tasks": {},
  "pending_admin_actions": {},
  "waiting_inputs": {}
}
JSON
}

tg_config_load() {
  if [ -s "$TG_CONFIG_FILE" ]; then
    if jq -e 'type == "object"' "$TG_CONFIG_FILE" >/dev/null 2>&1; then
      cat "$TG_CONFIG_FILE"
      return 0
    fi
    backup_corrupt_json_file "$TG_CONFIG_FILE"
  fi
  tg_config_min_template
}

tg_config_save() {
  with_manager_lock _tg_config_save_body "$@"
}

_tg_config_save_body() {
  local json="$1"
  atomic_write_json_file "$TG_CONFIG_FILE" "$json" "Telegram 配置"
}

tg_task_receipts_load() {
  if [ -s "$TG_TASK_RECEIPTS_FILE" ]; then
    if jq -e 'type == "object"' "$TG_TASK_RECEIPTS_FILE" >/dev/null 2>&1; then
      cat "$TG_TASK_RECEIPTS_FILE"
      return 0
    fi
    backup_corrupt_json_file "$TG_TASK_RECEIPTS_FILE"
  fi
  echo '{"tasks":{}}'
}

# Setup 流程的"持锁原子提交" helper（6.1.6 起）。
# tg_setup_center / tg_setup_agent 在用户输入完字段后，函数体内的 cfg 已经是 5 分钟前 load 的快照，
# 整个写回去会覆盖期间 Python 端写入的 reports/tasks/bindings 等字段。
# 这里在 with_manager_lock 内 reload + merge + save，确保跨进程 RMW 原子。
_tg_setup_center_commit() {
  with_manager_lock _tg_setup_center_commit_body "$@"
}

_tg_setup_center_commit_body() {
  local token="$1" admin="$2" port="$3" url="$4" secret="$5" vps_id="$6" vps_name="$7" username="$8"
  local cfg
  cfg="$(tg_config_load)"
  cfg="$(echo "$cfg" | jq \
    --arg token "$token" \
    --arg admin "$admin" \
    --argjson port "$port" \
    --arg url "$url" \
    --arg secret "$secret" \
    --arg vps_id "$vps_id" \
    --arg vps_name "$vps_name" \
    --arg username "$username" '
      .enabled = true
      | .role = "center"
      | .bot_token = $token
      | .bot_username = $username
      | .admin_chat_ids = [$admin]
      | .listen_host = "0.0.0.0"
      | .listen_port = $port
      | .center_url = $url
      | .access_secret = $secret
      | .vps_id = $vps_id
      | .vps_name = $vps_name
    ')" || return 1
  _tg_config_save_body "$cfg"
}

_tg_setup_agent_commit() {
  with_manager_lock _tg_setup_agent_commit_body "$@"
}

_tg_setup_agent_commit_body() {
  local url="$1" secret="$2" vps_id="$3" vps_name="$4"
  local cfg
  cfg="$(tg_config_load)"
  cfg="$(echo "$cfg" | jq \
    --arg url "$url" \
    --arg secret "$secret" \
    --arg vps_id "$vps_id" \
    --arg vps_name "$vps_name" '
      .enabled = true
      | .role = "agent"
      | .center_url = $url
      | .access_secret = $secret
      | .vps_id = $vps_id
      | .vps_name = $vps_name
    ')" || return 1
  _tg_config_save_body "$cfg"
}

# 通用 RMW：持锁内 reload + 应用 jq 表达式 + save。避免 cfg 5+ 分钟前快照被整体写回时覆盖 Python 期间写入的字段。
# 用法：tg_config_merge_jq '<jq 表达式>' [jq --arg/--argjson 参数...]
tg_config_merge_jq() {
  with_manager_lock _tg_config_merge_jq_body "$@"
}

_tg_config_merge_jq_body() {
  local jq_expr="$1"
  shift
  local cfg
  cfg="$(tg_config_load)"
  cfg="$(echo "$cfg" | jq "$@" "$jq_expr")" || return 1
  _tg_config_save_body "$cfg"
}

# 专用 prune helper：reports 过期清理。fast-path 检测+实际写入都在同一把锁内，避免与 /api/report 并发写竞争。
_tg_prune_reports_with_lock() {
  with_manager_lock _tg_prune_reports_body "$@"
}

_tg_prune_reports_body() {
  local now="$1"
  local cfg removed pruned
  cfg="$(tg_config_load)"
  removed="$(echo "$cfg" | jq -r --argjson now "$now" '
    [(.reports // {}) | to_entries[] | select(($now - (.value.received_at // $now)) > 900)] | length
  ')" || return 1
  if [ "${removed:-0}" -le 0 ]; then
    echo 0
    return 0
  fi
  pruned="$(echo "$cfg" | jq --argjson now "$now" '
    .reports = ((.reports // {}) | with_entries(select(($now - (.value.received_at // $now)) <= 900)))
  ')" || return 1
  _tg_config_save_body "$pruned" || return 1
  echo "$removed"
}

tg_task_receipts_save() {
  local json="$1"
  atomic_write_json_file "$TG_TASK_RECEIPTS_FILE" "$json" "Telegram 任务回执"
}

tg_task_receipt_get() {
  local task_id="$1"
  [ -n "$task_id" ] || return 1
  tg_task_receipts_load | jq -c --arg id "$task_id" '.tasks[$id] // empty'
}

# 预留 receipt 占位：写入成功才允许执行任务，避免崩溃后无法识别已开过头的任务
tg_task_receipt_reserve() {
  local task_id="$1" now receipts
  [ -n "$task_id" ] || return 1
  now="$(date +%s)"
  receipts="$(tg_task_receipts_load | jq --arg id "$task_id" --argjson now "$now" '
    .tasks = (.tasks // {})
    | .tasks[$id] = {status:"running", started_at:$now}
    | .tasks |= with_entries(select(($now - (.value.completed_at // .value.started_at // $now)) <= 604800))
  ')" || return 1
  tg_task_receipts_save "$receipts"
}

# 任务执行结束后落盘最终结果；保存失败必须返回非零，由调用方决定是否上报主控
tg_task_receipt_finalize() {
  local task_id="$1" ok_value="$2" message="$3" now receipts ok_bool
  [ -n "$task_id" ] || return 1
  if [ "$ok_value" = "true" ]; then ok_bool="true"; else ok_bool="false"; fi
  now="$(date +%s)"
  receipts="$(tg_task_receipts_load | jq --arg id "$task_id" --arg message "$message" --argjson ok "$ok_bool" --argjson now "$now" '
    .tasks = (.tasks // {})
    | .tasks[$id] = {status:"done", ok:$ok, message:$message, completed_at:$now}
    | .tasks |= with_entries(select(($now - (.value.completed_at // .value.started_at // $now)) <= 604800))
  ')" || return 1
  tg_task_receipts_save "$receipts"
}

tg_config_enabled_value() {
  local cfg="$1"
  echo "$cfg" | jq -r '
    if has("enabled") then
      (.enabled == true)
    else
      ((.role // "") == "center" or (.role // "") == "agent")
    end
  '
}

tg_config_is_enabled() {
  local cfg="${1:-}"
  [ -n "$cfg" ] || cfg="$(tg_config_load)"
  [ "$(tg_config_enabled_value "$cfg")" = "true" ]
}

tg_mark_disabled_keep_config() {
  [ -s "$TG_CONFIG_FILE" ] || return 0
  tg_config_merge_jq '.enabled = false'
}

tg_generate_secret() {
  local raw
  raw="$(openssl rand -hex 16 2>/dev/null || true)"
  [ -n "$raw" ] || raw="$(date +%s%N | sha256sum | awk '{print $1}' | cut -c1-32)"
  echo "sb_tg_${raw}"
}

tg_normalize_url() {
  local url="${1:-}"
  url="${url%/}"
  echo "$url"
}

tg_api_request() {
  local token="$1" method="$2" payload="${3:-}"
  [ -n "$payload" ] || payload='{}'
  [ -n "$token" ] || return 1
  curl -fsS --connect-timeout 10 --max-time 20 \
    -H "Content-Type: application/json" \
    -d "$payload" \
    "https://api.telegram.org/bot${token}/${method}"
}

tg_bot_username_from_token() {
  local token="$1" resp
  resp="$(tg_api_request "$token" "getMe" '{}')" || return 1
  echo "$resp" | jq -r '.result.username // empty'
}

tg_send_message() {
  local token="$1" chat_id="$2" text="$3"
  local payload
  [ -n "$chat_id" ] || return 1
  payload="$(jq -n --arg chat_id "$chat_id" --arg text "$text" \
    '{chat_id:$chat_id,text:$text,disable_web_page_preview:true}')"
  tg_api_request "$token" "sendMessage" "$payload" >/dev/null
}

tg_generate_vps_id() {
  local raw
  raw="$(openssl rand -hex 4 2>/dev/null || true)"
  [ -n "$raw" ] || raw="$(date +%s%N | sha256sum | awk '{print $1}' | cut -c1-8)"
  echo "node_${raw}"
}

tg_require_python3() {
  if has_cmd python3; then
    return 0
  fi
  warn "未检测到 python3，开始安装..."
  install_pkg python3
}

tg_write_center_app() {
  mkdir -p "$(dirname "$TG_CENTER_APP")"
  local repo_py=""
  if [ -n "${BASH_SOURCE[0]:-}" ]; then
    repo_py="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2>/dev/null && pwd)/py/tg_center_bot.py"
  fi
  if [ -n "$repo_py" ] && [ -f "$repo_py" ]; then
    cp -f "$repo_py" "$TG_CENTER_APP"
  else
    cat > "$TG_CENTER_APP" <<'PY'
# __EMBED_PY__:py/tg_center_bot.py
PY
  fi
  chmod 700 "$TG_CENTER_APP" >/dev/null 2>&1 || true
}

tg_install_center_service() {
  tg_require_python3 || return 1
  tg_write_center_app || return 1
  case "$INIT_SYSTEM" in
    systemd)
      cat > "/etc/systemd/system/${TG_CENTER_SERVICE}.service" <<EOF
[Unit]
Description=Sing-box Telegram Bot Center
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=/usr/bin/env python3 ${TG_CENTER_APP} ${TG_CONFIG_FILE}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=multi-user.target
EOF
      systemctl daemon-reload >/dev/null 2>&1 || true
      systemctl enable "$TG_CENTER_SERVICE" >/dev/null 2>&1 || true
      systemctl restart "$TG_CENTER_SERVICE"
      ;;
    openrc)
      cat > "/etc/init.d/${TG_CENTER_SERVICE}" <<EOF
#!/sbin/openrc-run
description="Sing-box Telegram Bot Center"
command="/usr/bin/env"
command_args="python3 ${TG_CENTER_APP} ${TG_CONFIG_FILE}"
command_background=true
pidfile="/run/${TG_CENTER_SERVICE}.pid"
depend() {
  need net
}
EOF
      chmod +x "/etc/init.d/${TG_CENTER_SERVICE}"
      openrc_enable_service "$TG_CENTER_SERVICE" default >/dev/null 2>&1 || true
      rc-service "$TG_CENTER_SERVICE" restart
      ;;
    *)
      err "未识别的 init 系统，无法安装主控服务。"
      return 1
      ;;
  esac
}

tg_stop_center_service() {
  case "$INIT_SYSTEM" in
    systemd)
      systemctl stop "$TG_CENTER_SERVICE" >/dev/null 2>&1 || true
      systemctl disable "$TG_CENTER_SERVICE" >/dev/null 2>&1 || true
      rm -f "/etc/systemd/system/${TG_CENTER_SERVICE}.service" >/dev/null 2>&1 || true
      systemctl daemon-reload >/dev/null 2>&1 || true
      ;;
    openrc)
      openrc_stop_service "$TG_CENTER_SERVICE" >/dev/null 2>&1 || true
      openrc_disable_service "$TG_CENTER_SERVICE" default >/dev/null 2>&1 || true
      rm -f "/etc/init.d/${TG_CENTER_SERVICE}" >/dev/null 2>&1 || true
      ;;
  esac
}

install_tg_agent_cron() {
  # 6.0.9 起 TG 上报已合并到 periodic-sync cron，无需独立 cron。
  # 函数保留为 no-op 以保持现有调用点兼容；TG 是否上报由 enabled 标记 + tg_agent_sync 内部自检决定。
  return 0
}
remove_tg_agent_cron()  { _remove_cron_job "$TG_AGENT_CRON_MARK"; }

tg_collect_report_json() {
  local cfg="$1" db_json
  db_json="$(user_db_load)"
  echo "$db_json" | jq \
    --arg vps_id "$(echo "$cfg" | jq -r '.vps_id // ""')" \
    --arg vps_name "$(echo "$cfg" | jq -r '.vps_name // ""')" \
    '
      {
        vps_id: $vps_id,
        vps_name: $vps_name,
        data_updated_at_text: (.meta.data_updated_at_text // ""),
        updated_at_text: (.meta.data_updated_at_text // ""),
        users: [
          .users
          | to_entries[]
          | {
              username: .key,
              uid: (.value.uid // ""),
              enabled: (.value.enabled // false),
              disabled_reason: (.value.disabled_reason // null),
              quota_gb: (.value.quota_gb // 0),
              used_up_bytes: (.value.used_up_bytes // 0),
              used_down_bytes: (.value.used_down_bytes // 0),
              manual_added_bytes: (.value.manual_added_bytes // 0),
              last_reset_period: (.value.last_reset_period // ""),
              reset_day: (.value.reset_day // 0),
              expire_at: (.value.expire_at // "0")
            }
        ]
      }
    '
}

tg_center_api_post() {
  local url="$1" secret="$2" path="$3" payload="$4" max_time="${5:-20}"
  curl -sS --connect-timeout 10 --max-time "$max_time" \
    -H "Content-Type: application/json" \
    -H "X-SB-TG-Secret: ${secret}" \
    -d "$payload" \
    "${url%/}${path}"
}

tg_post_report() {
  local cfg="$1" center_url="$2" secret="$3" payload resp
  payload="$(tg_collect_report_json "$cfg")" || return 1
  resp="$(tg_center_api_post "$center_url" "$secret" "/api/report" "$payload" 2>/dev/null)" || return 1
  echo "$resp" | jq -e '.ok == true' >/dev/null 2>&1
}

tg_post_task_result() {
  local center_url="$1" secret="$2" task_id="$3" vps_id="$4" ok_value="$5" message="$6" payload
  payload="$(jq -n \
    --arg task_id "$task_id" \
    --arg vps_id "$vps_id" \
    --arg message "$message" \
    --argjson ok "$ok_value" \
    '{task_id:$task_id,vps_id:$vps_id,ok:$ok,message:$message}')"
  tg_center_api_post "$center_url" "$secret" "/api/tasks/result" "$payload" >/dev/null 2>&1 || true
}

tg_poll_tasks() {
  local center_url="$1" secret="$2" vps_id="$3" wait_seconds="${4:-0}" payload resp max_time=15
  [[ "$wait_seconds" =~ ^[0-9]+$ ]] || wait_seconds=0
  [ "$wait_seconds" -gt 0 ] && max_time=$((wait_seconds + 10))
  payload="$(jq -n --arg vps_id "$vps_id" --argjson wait "$wait_seconds" '{vps_id:$vps_id,wait_seconds:$wait}')"
  resp="$(tg_center_api_post "$center_url" "$secret" "/api/tasks/poll" "$payload" "$max_time" 2>/dev/null)" || return 1
  echo "$resp" | jq -c '.tasks // []'
}

tg_task_apply_db() {
  local new_db="$1" json
  json="$(config_load)" || return 1
  _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_apply_changes "$new_db" "$json" >/dev/null 2>&1
}

tg_task_exec_set_enabled() {
  local db_json="$1" username="$2" enabled="$3" new_db
  if [ "$enabled" = "true" ]; then
    local today exp qgb used
    today="$(user_today_date)"
    IFS=$'\x01' read -r exp qgb used < <(
      printf '%s\n' "$db_json" | jq -r --arg u "$username" '
        .users[$u] as $v
        | [($v.expire_at // "0"), (($v.quota_gb // 0) | tostring), (((($v.used_up_bytes // 0) + ($v.used_down_bytes // 0) + ($v.manual_added_bytes // 0))) | tostring)] | join("\u0001")
      '
    )
    if [ "$exp" != "0" ] && [[ ! "$exp" > "$today" ]]; then
      echo "无法启用：该用户已过期（${exp}），请先续期或修改到期日。"
      return 1
    fi
    if [ "${qgb:-0}" -gt 0 ] && [ "${used:-0}" -ge $((qgb * 1073741824)) ]; then
      echo "无法启用：该用户已超流量，请先清零流量或调大套餐。"
      return 1
    fi
    new_db="$(echo "$db_json" | jq --arg u "$username" '.users[$u].enabled = true | .users[$u].disabled_reason = null')" || return 1
    tg_task_apply_db "$new_db" && echo "用户已启用。"
  else
    new_db="$(echo "$db_json" | jq --arg u "$username" '.users[$u].enabled = false | .users[$u].disabled_reason = "manual"')" || return 1
    tg_task_apply_db "$new_db" && echo "用户已停用。"
  fi
}

tg_task_exec_set_quota() {
  local db_json="$1" username="$2" quota="$3" new_db text
  [[ "$quota" =~ ^[0-9]+$ ]] || return 1
  new_db="$(echo "$db_json" | jq --arg u "$username" --argjson quota "$quota" '.users[$u].quota_gb = $quota')" || return 1
  new_db="$(user_db_reconcile_user_status "$new_db" "$username")" || return 1
  if [ "$quota" = "0" ]; then text="不限"; else text="${quota}GB"; fi
  tg_task_apply_db "$new_db" && echo "流量上限已修改为 ${text}。"
}

tg_task_exec_renew() {
  local db_json="$1" username="$2" months="$3" current_expire today base_date expired=0 new_expire new_db
  [[ "$months" =~ ^[0-9]+$ ]] && [ "$months" -ge 1 ] || return 1
  current_expire="$(echo "$db_json" | jq -r --arg u "$username" '.users[$u].expire_at // "0"')"
  [ "$current_expire" != "0" ] || { echo "永久用户无需续期。"; return 1; }
  today="$(user_today_date)"
  if user_expire_is_past "$today" "$current_expire"; then
    expired=1
    base_date="$today"
  else
    base_date="$current_expire"
  fi
  new_expire="$(user_date_add_months "$base_date" "$months")" || return 1
  new_db="$(echo "$db_json" | jq --arg u "$username" --arg exp "$new_expire" --argjson expired "$expired" '
    .users[$u].expire_at = $exp
    | if $expired == 1 then
        .users[$u].used_up_bytes = 0
        | .users[$u].used_down_bytes = 0
        | .users[$u].manual_added_bytes = 0
        | .users[$u].last_reset_period = ""
      else . end
  ')" || return 1
  new_db="$(user_db_reconcile_user_status "$new_db" "$username" "$today")" || return 1
  tg_task_apply_db "$new_db" && echo "已续期至 ${new_expire}。"
}

tg_task_exec_reset_usage() {
  local db_json="$1" username="$2" new_db
  new_db="$(echo "$db_json" | jq --arg u "$username" '
    .users[$u].used_up_bytes = 0
    | .users[$u].used_down_bytes = 0
    | .users[$u].manual_added_bytes = 0
  ')" || return 1
  new_db="$(user_db_reconcile_user_status "$new_db" "$username")" || return 1
  tg_task_apply_db "$new_db" && echo "已用流量已清零。"
}

tg_task_exec_add_usage() {
  local db_json="$1" username="$2" bytes="$3" new_db
  [[ "$bytes" =~ ^-?[0-9]+$ ]] || return 1
  new_db="$(echo "$db_json" | jq --arg u "$username" --argjson add "$bytes" '
    .users[$u].manual_added_bytes = ((.users[$u].manual_added_bytes // 0) + $add)
    | ((.users[$u].used_up_bytes // 0) + (.users[$u].used_down_bytes // 0) + .users[$u].manual_added_bytes) as $total
    | if $total < 0 then
        .users[$u].manual_added_bytes = (.users[$u].manual_added_bytes - $total)
      else . end
  ')" || return 1
  new_db="$(user_db_reconcile_user_status "$new_db" "$username")" || return 1
  tg_task_apply_db "$new_db" && echo "修正流量已更新：$(format_bytes_human "$bytes")。"
}

tg_task_exec_set_expire() {
  local db_json="$1" username="$2" expire_at="$3" norm_exp new_db
  if [ "$expire_at" != "0" ]; then
    norm_exp="$(normalize_ymd_date "$expire_at")" || return 1
    expire_at="$norm_exp"
  fi
  new_db="$(echo "$db_json" | jq --arg u "$username" --arg exp "$expire_at" '.users[$u].expire_at = $exp')" || return 1
  new_db="$(user_db_reconcile_user_status "$new_db" "$username")" || return 1
  tg_task_apply_db "$new_db" && echo "到期日已修改为 $(expire_text "$expire_at")。"
}

tg_task_exec_set_reset_day() {
  local db_json="$1" username="$2" reset_day="$3" new_db
  [[ "$reset_day" =~ ^[0-9]+$ ]] || return 1
  if [ "$reset_day" != "0" ] && [ "$reset_day" != "32" ] && { [ "$reset_day" -lt 1 ] || [ "$reset_day" -gt 29 ]; }; then
    return 1
  fi
  new_db="$(echo "$db_json" | jq --arg u "$username" --argjson reset "$reset_day" '
    (.users[$u].reset_day // 0) as $old_reset
    | .users[$u].reset_day = $reset
    | if ($old_reset != $reset) then .users[$u].last_reset_period = "" else . end
  ')" || return 1
  tg_task_apply_db "$new_db" && echo "重置日已修改为 $(reset_day_text "$reset_day")。"
}

tg_execute_task() {
  with_manager_lock _tg_execute_task_body "$@"
}

_tg_execute_task_body() {
  local task="$1" action username db_json exists params result
  action="$(echo "$task" | jq -r '.action // empty')"
  username="$(echo "$task" | jq -r '.username // empty')"
  [ -n "$action" ] && [ -n "$username" ] || { echo "任务参数不完整。"; return 1; }
  user_db_exists || { echo "用户数据库不存在。"; return 1; }
  sync_user_usage_counters || return 1
  db_json="$(user_db_load)"
  exists="$(echo "$db_json" | jq -r --arg u "$username" 'if .users[$u] then "1" else "0" end')"
  [ "$exists" = "1" ] || { echo "用户不存在：$username"; return 1; }
  params="$(echo "$task" | jq -c '.params // {}')"
  case "$action" in
    set_enabled)
      tg_task_exec_set_enabled "$db_json" "$username" "$(echo "$params" | jq -r '.enabled // false')" ;;
    set_quota)
      tg_task_exec_set_quota "$db_json" "$username" "$(echo "$params" | jq -r '.quota_gb // empty')" ;;
    renew)
      tg_task_exec_renew "$db_json" "$username" "$(echo "$params" | jq -r '.months // empty')" ;;
    reset_usage)
      tg_task_exec_reset_usage "$db_json" "$username" ;;
    add_usage)
      tg_task_exec_add_usage "$db_json" "$username" "$(echo "$params" | jq -r '.bytes // empty')" ;;
    set_expire)
      tg_task_exec_set_expire "$db_json" "$username" "$(echo "$params" | jq -r '.expire_at // empty')" ;;
    set_reset_day)
      tg_task_exec_set_reset_day "$db_json" "$username" "$(echo "$params" | jq -r '.reset_day // empty')" ;;
    *)
      echo "不支持的任务类型：$action"
      return 1
      ;;
  esac
}

tg_process_tasks() {
  local cfg="$1" center_url="$2" secret="$3" vps_id="$4" wait_seconds="${5:-0}" tasks task task_id msg ok_value receipt receipt_status
  TG_TASKS_REPORTED_STATE=0
  tasks="$(tg_poll_tasks "$center_url" "$secret" "$vps_id" "$wait_seconds")" || return 0
  echo "$tasks" | jq -e 'length > 0' >/dev/null 2>&1 || return 0
  while IFS= read -r task; do
    [ -n "$task" ] || continue
    task_id="$(echo "$task" | jq -r '.id // empty')"
    [ -n "$task_id" ] || continue

    receipt="$(tg_task_receipt_get "$task_id" 2>/dev/null || true)"
    receipt_status="$(echo "${receipt:-}" | jq -r '.status // ""' 2>/dev/null || true)"

    if [ "$receipt_status" = "done" ]; then
      # 历史已完成任务：只重发结果，不再执行
      ok_value="$(echo "$receipt" | jq -r 'if (.ok // false) then "true" else "false" end')"
      msg="$(echo "$receipt" | jq -r '.message // "执行成功。"')"
    elif [ "$receipt_status" = "running" ]; then
      # 上一次执行后崩在落盘前；为安全起见不重复执行，标记失败让主控判断
      ok_value=false
      msg="任务上一次执行未完整落盘，已拒绝重复执行，请人工确认。"
      tg_task_receipt_finalize "$task_id" false "$msg" >/dev/null 2>&1 || true
    else
      # 新任务：先预留 receipt 占位，预留失败就拒绝执行（保证落盘可查）
      if ! tg_task_receipt_reserve "$task_id" >/dev/null 2>&1; then
        # 预留失败说明本地存储不可用，跳过本轮，等下次 poll 重试
        continue
      fi
      if msg="$(tg_execute_task "$task" 2>&1)"; then
        ok_value=true
      else
        ok_value=false
        [ -n "$msg" ] || msg="执行失败。"
      fi
      # 落盘最终结果；落盘失败时绝不上报成功
      if ! tg_task_receipt_finalize "$task_id" "$ok_value" "$msg" >/dev/null 2>&1; then
        warn "任务回执落盘失败：$task_id（不上报，等待下次重试）"
        continue
      fi
      if [ "$ok_value" = "true" ]; then
        tg_prepare_report_state
        if tg_post_report "$cfg" "$center_url" "$secret"; then
          TG_TASKS_REPORTED_STATE=1
        fi
      fi
    fi

    tg_post_task_result "$center_url" "$secret" "$task_id" "$vps_id" "$ok_value" "$msg"
  done < <(echo "$tasks" | jq -c '.[]')
}

tg_prepare_report_state() {
  if user_manager_reconcile_user_state >/dev/null 2>&1; then
    return 0
  fi
  sync_user_usage_counters >/dev/null 2>&1 || true
}

tg_agent_sync_once() {
  local cfg enabled role center_url secret vps_id
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  [ "$enabled" = "true" ] || return 1
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$role" = "center" ] || [ "$role" = "agent" ] || return 1
  user_db_exists || return 1
  if [ "$role" = "center" ]; then
    center_url="http://127.0.0.1:$(echo "$cfg" | jq -r '.listen_port // 25888')"
  else
    center_url="$(echo "$cfg" | jq -r '.center_url // empty')"
  fi
  secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  vps_id="$(echo "$cfg" | jq -r '.vps_id // empty')"
  [ -n "$center_url" ] && [ -n "$secret" ] || return 1
  [ -n "$vps_id" ] || return 1
  tg_process_tasks "$cfg" "$center_url" "$secret" "$vps_id" || true
  if [ "${TG_TASKS_REPORTED_STATE:-0}" != "1" ]; then
    tg_prepare_report_state
    tg_post_report "$cfg" "$center_url" "$secret" || return 1
  fi
}

tg_agent_poll_tasks_once() {
  local wait_seconds="${1:-0}"
  local cfg enabled role center_url secret vps_id
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  [ "$enabled" = "true" ] || return 1
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$role" = "center" ] || [ "$role" = "agent" ] || return 1
  user_db_exists || return 1
  if [ "$role" = "center" ]; then
    center_url="http://127.0.0.1:$(echo "$cfg" | jq -r '.listen_port // 25888')"
  else
    center_url="$(echo "$cfg" | jq -r '.center_url // empty')"
  fi
  secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  vps_id="$(echo "$cfg" | jq -r '.vps_id // empty')"
  [ -n "$center_url" ] && [ -n "$secret" ] && [ -n "$vps_id" ] || return 1
  tg_process_tasks "$cfg" "$center_url" "$secret" "$vps_id" "$wait_seconds" || true
}

# 直接做一次状态上报（带 HTTP 状态码诊断），不与后台长轮询抢同一把锁
tg_report_once_with_reason() {
  local cfg enabled role center_url secret vps_id payload tmp_body http_code curl_rc=0
  _TG_LAST_REPORT_ERR=""
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  [ "$enabled" = "true" ] || { _TG_LAST_REPORT_ERR="TG Bot 当前未处于启用状态"; return 1; }
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$role" = "center" ] || [ "$role" = "agent" ] || { _TG_LAST_REPORT_ERR="未配置角色"; return 1; }
  if ! user_db_exists; then
    _TG_LAST_REPORT_ERR="尚未初始化用户数据库（请先安装 sing-box）"
    return 1
  fi
  if [ "$role" = "center" ]; then
    center_url="http://127.0.0.1:$(echo "$cfg" | jq -r '.listen_port // 25888')"
  else
    center_url="$(echo "$cfg" | jq -r '.center_url // empty')"
  fi
  secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  vps_id="$(echo "$cfg" | jq -r '.vps_id // empty')"
  [ -n "$center_url" ] && [ -n "$secret" ] && [ -n "$vps_id" ] || { _TG_LAST_REPORT_ERR="主控地址或接入密钥为空"; return 1; }

  tg_prepare_report_state
  payload="$(tg_collect_report_json "$cfg")" || { _TG_LAST_REPORT_ERR="采集本机用户数据失败"; return 1; }
  tmp_body="$(mktemp /tmp/sb-tg-rep.XXXXXX)" || return 1
  http_code="$(curl -sS --connect-timeout 6 --max-time 10 \
    -o "$tmp_body" -w '%{http_code}' \
    -H "Content-Type: application/json" \
    -H "X-SB-TG-Secret: ${secret}" \
    -d "$payload" \
    "${center_url%/}/api/report" 2>/dev/null)" || curl_rc=$?
  if [ "$curl_rc" -eq 0 ] && [ "$http_code" = "200" ] && jq -e '.ok == true' "$tmp_body" >/dev/null 2>&1; then
    rm -f "$tmp_body" >/dev/null 2>&1 || true
    return 0
  fi
  rm -f "$tmp_body" >/dev/null 2>&1 || true
  case "$http_code" in
    403) _TG_LAST_REPORT_ERR="接入密钥不匹配（HTTP 403），请重新核对接入串" ;;
    404) _TG_LAST_REPORT_ERR="主控机接口版本不匹配（HTTP 404），请先更新主控机脚本" ;;
    000|"") _TG_LAST_REPORT_ERR="无法连接主控机 ${center_url}（超时或被拒绝），请检查主控服务与防火墙端口" ;;
    *) _TG_LAST_REPORT_ERR="主控机返回异常状态（HTTP ${http_code}）" ;;
  esac
  return 1
}

tg_agent_sync_now() {
  local i
  for i in 1 2 3; do
    if tg_report_once_with_reason; then
      return 0
    fi
    # 密钥错误或未装 sing-box 无需重试，立刻返回
    if [[ "${_TG_LAST_REPORT_ERR:-}" == *"403"* ]] || [[ "${_TG_LAST_REPORT_ERR:-}" == *"用户数据库"* ]]; then
      return 1
    fi
    sleep 1
  done
  return 1
}

tg_ensure_unified_sync_cron() {
  # 已写入统一后台任务且无旧 TG 任务残留时直接跳过，避免打开菜单反复重写 crontab
  if _cron_job_installed "$PERIODIC_SYNC_CRON_MARK" && ! _cron_job_installed "$TG_AGENT_CRON_MARK"; then
    return 0
  fi
  install_periodic_sync_cron >/dev/null 2>&1 || return 1
  remove_tg_agent_cron >/dev/null 2>&1 || true
  return 0
}

# 生成探针式一键接入串（sb-tg://<secret>@<host>:<port>）
tg_build_join_uri() {
  local center_url="$1" secret="$2" scheme="sb-tg" rest
  [ -n "$center_url" ] && [ -n "$secret" ] || return 1
  if [[ "$center_url" == https://* ]]; then
    scheme="sb-tgs"
    rest="${center_url#https://}"
  else
    rest="${center_url#http://}"
  fi
  rest="${rest%/}"
  printf '%s://%s@%s' "$scheme" "$secret" "$rest"
}

# 解析一键接入串，写入 _TG_PARSED_URL 与 _TG_PARSED_SECRET
tg_parse_join_uri() {
  local raw
  raw="$(trim_ws "${1:-}")"
  _TG_PARSED_URL=""
  _TG_PARSED_SECRET=""
  local proto="http" rest
  if [[ "$raw" == sb-tgs://* ]]; then
    proto="https"
    rest="${raw#sb-tgs://}"
  elif [[ "$raw" == sb-tg://* ]]; then
    proto="http"
    rest="${raw#sb-tg://}"
  else
    return 1
  fi
  [[ "$rest" == *"@"* ]] || return 1
  _TG_PARSED_SECRET="${rest%%@*}"
  local hostport="${rest#*@}"
  hostport="${hostport%/}"
  [ -n "$_TG_PARSED_SECRET" ] && [ -n "$hostport" ] || return 1
  _TG_PARSED_URL="${proto}://${hostport}"
  return 0
}

tg_agent_sync() {
  local cfg lock_fd lock_dir start_ts now_ts elapsed wait_s
  cfg="$(tg_config_load)"
  tg_config_is_enabled "$cfg" || return 0
  mkdir -p "$(dirname "$TG_AGENT_LOCK_FILE")" 2>/dev/null || true
  if has_cmd flock && { exec {lock_fd}>"$TG_AGENT_LOCK_FILE"; } 2>/dev/null; then
    flock -n "$lock_fd" || { exec {lock_fd}>&-; return 0; }
  else
    lock_fd=""
    lock_dir="${TG_AGENT_LOCK_FILE}.d"
    mkdir "$lock_dir" 2>/dev/null || return 0
  fi

  start_ts="$(date +%s)"
  tg_agent_sync_once >/dev/null 2>&1 || true

  # 在 3 分钟后台周期内持续用长轮询等待主控唤醒（1~2 秒实时生效、空闲零空转）
  while true; do
    cfg="$(tg_config_load)"
    tg_config_is_enabled "$cfg" || break
    now_ts="$(date +%s)"
    elapsed=$((now_ts - start_ts))
    [ "$elapsed" -ge 165 ] && break
    wait_s=$((165 - elapsed))
    [ "$wait_s" -gt 25 ] && wait_s=25
    [ "$wait_s" -lt 1 ] && break
    if ! tg_agent_poll_tasks_once "$wait_s"; then
      sleep 5
    fi
  done

  [ -n "${lock_fd:-}" ] && exec {lock_fd}>&-
  [ -n "${lock_dir:-}" ] && rmdir "$lock_dir" 2>/dev/null || true
}

tg_refresh_after_singbox_install() {
  local cfg enabled role
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$enabled" = "true" ] || return 0
  [ "$role" = "center" ] || [ "$role" = "agent" ] || return 0

  if [ "$role" = "center" ]; then
    if ! tg_install_center_service; then
      warn "TG Bot 主控服务刷新失败，请稍后进入 Telegram Bot 检查。"
      return 0
    fi
  fi
  tg_ensure_unified_sync_cron || warn "后台同步任务刷新失败。"
  if tg_agent_sync_now; then
    ok "TG Bot 已刷新，本机数据已立即上报。"
  else
    warn "TG Bot 已刷新，但本机立即上报失败，后台任务会继续自动上报。"
  fi
}

tg_start_existing_config() {
  local cfg role
  cfg="$(tg_config_load)"
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$role" = "center" ] || [ "$role" = "agent" ] || { warn "未找到可启动的 TG Bot 配置。"; return 1; }
  if [ "$role" = "center" ]; then
    run_with_spinner "正在启动主控机服务..." tg_install_center_service || { err "主控机服务启动失败。"; return 1; }
  fi
  tg_ensure_unified_sync_cron || { err "后台同步任务写入失败。"; return 1; }
  tg_config_merge_jq '.enabled = true' || { err "TG Bot 配置保存失败。"; return 1; }
  local _err_file
  _err_file="$(mktemp /tmp/sb-tg-err.XXXXXX)" || _err_file=""
  _do_tg_report_now() {
    if tg_agent_sync_now; then
      return 0
    fi
    [ -n "$1" ] && printf '%s' "${_TG_LAST_REPORT_ERR:-}" > "$1"
    return 1
  }
  if run_with_spinner "正在向主控机上报本机状态..." _do_tg_report_now "$_err_file"; then
    rm -f "$_err_file" >/dev/null 2>&1 || true
    ok "TG Bot 已启动并完成首次上报，在 Telegram 机器人中点击「刷新」即可查看。"
  else
    local _reason=""
    [ -n "$_err_file" ] && [ -s "$_err_file" ] && _reason="$(cat "$_err_file" 2>/dev/null || true)"
    rm -f "$_err_file" >/dev/null 2>&1 || true
    warn "TG Bot 已启动，但首次上报失败${_reason:+（${_reason}）}。"
  fi
}

tg_setup_center() {
  local cfg token admin_id port public_url secret vps_id vps_name username join_uri
  local cur_token cur_admin cur_port cur_vps_name cur_username
  clear
  print_rect_title "把本机设为主控机" 56
  echo -e "  ${B}配置前请准备以下 2 项信息（仅主控机需要填一次）：${NC}"
  echo -e "    ${D}1. Bot Token ：在 Telegram 搜索 @BotFather，发送 /newbot 创建机器人即可获得${NC}"
  echo -e "    ${D}2. 管理员 ID ：在 Telegram 搜索 @userinfobot，发送任意消息即可看到纯数字 ID${NC}"
  echo ""
  echo -e "  ${B}注意事项：${NC}"
  echo -e "    ${D}• 请先打开你创建的机器人并点击「开始 / Start」，否则机器人无法主动给你发消息${NC}"
  echo -e "    ${D}• 若有其他 VPS 要接入，请确保本机防火墙放行下方设置的监听端口（默认 25888）${NC}"
  echo ""
  cfg="$(tg_config_load)"
  cur_token="$(echo "$cfg" | jq -r '.bot_token // empty')"
  cur_admin="$(echo "$cfg" | jq -r '.admin_chat_ids[0] // empty')"
  cur_port="$(echo "$cfg" | jq -r '.listen_port // empty')"
  cur_vps_name="$(echo "$cfg" | jq -r '.vps_name // empty')"
  cur_username="$(echo "$cfg" | jq -r '.bot_username // empty')"

  if [ -n "$cur_token" ]; then
    read -r -p "  Bot Token（回车保持当前值）: " token
    [ -n "$token" ] || token="$cur_token"
  else
    read -r -p "  Bot Token（回车返回）: " token
    [ -n "$token" ] || { warn "已返回。"; pause; return 1; }
  fi

  if [ -n "$cur_admin" ]; then
    read -r -p "  管理员 TG ID（回车保持当前值）: " admin_id
    [ -n "$admin_id" ] || admin_id="$cur_admin"
  else
    read -r -p "  管理员 TG ID（回车返回）: " admin_id
    [ -n "$admin_id" ] || { warn "已返回。"; pause; return 1; }
  fi
  [[ "$admin_id" =~ ^[0-9]+$ ]] || { warn "管理员 TG ID 必须是数字。"; pause; return 1; }

  if [ -n "$cur_port" ]; then
    read -r -p "  主控监听端口（回车保持当前值: ${cur_port}）: " port
    port="${port:-$cur_port}"
  else
    read -r -p "  主控监听端口（默认: 25888）: " port
    port="${port:-25888}"
  fi
  is_valid_port "$port" || { warn "端口无效。"; pause; return 1; }

  if [ -n "$cur_vps_name" ]; then
    read -r -p "  本机名称（支持中文，回车保持当前值: ${cur_vps_name}）: " vps_name
    [ -n "$vps_name" ] || vps_name="$cur_vps_name"
  else
    read -r -p "  本机名称（支持中文，如 香港CN2，回车返回）: " vps_name
    [ -n "$vps_name" ] || { warn "本机名称不能为空。"; pause; return 1; }
  fi

  echo ""
  ensure_public_ip_cached 0
  local pub_ip="${_CACHED_PUBLIC_IP:-}" pub_host
  [ -n "$pub_ip" ] && [ "$pub_ip" != "IP" ] || pub_ip="$(get_public_ip)"
  pub_host="$(format_host_for_uri "$pub_ip")"
  public_url="$(tg_normalize_url "http://${pub_host}:${port}")"
  if [ "$token" = "$cur_token" ] && [ -n "$cur_username" ]; then
    username="$cur_username"
  else
    local _u_tmp
    _u_tmp="$(mktemp /tmp/sb-tg-botu.XXXXXX)" || _u_tmp=""
    _fetch_tg_botu() { tg_bot_username_from_token "$1" > "$2"; }
    run_with_spinner "正在校验 Bot Token..." _fetch_tg_botu "$token" "$_u_tmp" || true
    username="$(cat "$_u_tmp" 2>/dev/null || true)"
    rm -f "$_u_tmp" >/dev/null 2>&1 || true
    [ -n "$username" ] || { warn "Bot Token 校验失败，无法获取 Bot 用户名。"; pause; return 1; }
  fi
  secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  [ -n "$secret" ] || secret="$(tg_generate_secret)"
  vps_id="$(echo "$cfg" | jq -r '.vps_id // empty')"
  [ -n "$vps_id" ] || vps_id="$(tg_generate_vps_id)"
  if ! _tg_setup_center_commit "$token" "$admin_id" "$port" "$public_url" "$secret" "$vps_id" "$vps_name" "$username"; then
    err "TG Bot 配置保存失败。"
    pause
    return 1
  fi
  run_with_spinner "正在部署并启动主控机服务..." tg_install_center_service || { err "主控机服务启动失败。"; pause; return 1; }
  tg_ensure_unified_sync_cron || warn "后台同步任务写入失败。"
  local _err_file
  _err_file="$(mktemp /tmp/sb-tg-err.XXXXXX)" || _err_file=""
  _do_tg_report_now() {
    if tg_agent_sync_now; then
      return 0
    fi
    [ -n "$1" ] && printf '%s' "${_TG_LAST_REPORT_ERR:-}" > "$1"
    return 1
  }
  if run_with_spinner "正在向主控机上报本机状态..." _do_tg_report_now "$_err_file"; then
    rm -f "$_err_file" >/dev/null 2>&1 || true
    ok "本机数据已上报，在 Telegram 机器人中发送 /start 或点击「刷新」即可查看。"
  else
    local _reason=""
    [ -n "$_err_file" ] && [ -s "$_err_file" ] && _reason="$(cat "$_err_file" 2>/dev/null || true)"
    rm -f "$_err_file" >/dev/null 2>&1 || true
    warn "主控机已启动，但首次上报失败${_reason:+（${_reason}）}，后台任务会继续自动重试。"
  fi
  join_uri="$(tg_build_join_uri "$public_url" "$secret" 2>/dev/null || true)"
  echo ""
  ok "主控机已就绪！"
  param_echo "Bot 用户名" "@${username}"
  [ -n "$join_uri" ] && param_echo "被控机接入串" "$join_uri"
  echo -e "  ${D}提示：复制上方接入串到其他 VPS 的「接入主控机」粘贴即可一键接入。${NC}"
  echo ""
  pause
}

tg_setup_agent() {
  local cfg raw center_url secret vps_id vps_name
  local cur_url cur_secret cur_vps_name
  clear
  print_rect_title "把本机接入主控机" 56
  echo -e "  ${B}接入步骤（3 秒完成）：${NC}"
  echo -e "    ${D}1. 先在「主控机」的 Telegram Bot 页面复制以 sb-tg:// 开头的「接入串」${NC}"
  echo -e "    ${D}2. 在下方直接粘贴该接入串，并给当前这台 VPS 起一个好认的名字（如 日本东京）${NC}"
  echo -e "    ${D}3. 确保主控机已放行监听端口（默认 25888），接入后即可在主控机器人里统一管理${NC}"
  echo ""
  cfg="$(tg_config_load)"
  cur_url="$(echo "$cfg" | jq -r '.center_url // empty')"
  cur_secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  cur_vps_name="$(echo "$cfg" | jq -r '.vps_name // empty')"

  read -r -p "  粘贴接入串（或直接回车手动填写 / 保留原配置）: " raw
  raw="$(trim_ws "${raw:-}")"
  if [ -n "$raw" ] && tg_parse_join_uri "$raw"; then
    center_url="$_TG_PARSED_URL"
    secret="$_TG_PARSED_SECRET"
    ok "已解析主控机地址：${center_url}"
  else
    if [ -n "$raw" ] && [[ "$raw" != http://* ]] && [[ "$raw" != https://* ]]; then
      warn "未识别为接入串格式，请手动填写主控地址和密钥。"
    fi
    if [ -n "$raw" ] && { [[ "$raw" == http://* ]] || [[ "$raw" == https://* ]]; }; then
      center_url="$raw"
    elif [ -n "$cur_url" ]; then
      read -r -p "  主控地址（回车保持当前值: ${cur_url}）: " center_url
      [ -n "$center_url" ] || center_url="$cur_url"
    else
      read -r -p "  主控地址（如 http://1.2.3.4:25888，回车返回）: " center_url
    fi
    center_url="$(tg_normalize_url "$center_url")"
    [ -n "$center_url" ] || { warn "已返回。"; pause; return 1; }

    if [ -n "$cur_secret" ]; then
      read -r -p "  接入密钥（回车保持当前值）: " secret
      [ -n "$secret" ] || secret="$cur_secret"
    else
      read -r -p "  接入密钥（回车返回）: " secret
      [ -n "$secret" ] || { warn "接入密钥不能为空。"; pause; return 1; }
    fi
  fi

  if [ -n "$cur_vps_name" ]; then
    read -r -p "  本机名称（支持中文，回车保持当前值: ${cur_vps_name}）: " vps_name
    [ -n "$vps_name" ] || vps_name="$cur_vps_name"
  else
    read -r -p "  本机名称（支持中文，如 日本东京，回车返回）: " vps_name
    [ -n "$vps_name" ] || { warn "本机名称不能为空。"; pause; return 1; }
  fi

  echo ""
  vps_id="$(echo "$cfg" | jq -r '.vps_id // empty')"
  [ -n "$vps_id" ] || vps_id="$(tg_generate_vps_id)"
  if ! _tg_setup_agent_commit "$center_url" "$secret" "$vps_id" "$vps_name"; then
    err "TG Bot 配置保存失败。"
    pause
    return 1
  fi
  tg_ensure_unified_sync_cron || { err "后台同步任务写入失败。"; pause; return 1; }
  local _err_file
  _err_file="$(mktemp /tmp/sb-tg-err.XXXXXX)" || _err_file=""
  _do_tg_report_now() {
    if tg_agent_sync_now; then
      return 0
    fi
    [ -n "$1" ] && printf '%s' "${_TG_LAST_REPORT_ERR:-}" > "$1"
    return 1
  }
  if run_with_spinner "正在向主控机上报本机状态..." _do_tg_report_now "$_err_file"; then
    rm -f "$_err_file" >/dev/null 2>&1 || true
    ok "已接入主控机，在 Telegram 机器人中点击「刷新」即可查看；若暂未显示，请稍候片刻再刷新。"
  else
    local _reason=""
    [ -n "$_err_file" ] && [ -s "$_err_file" ] && _reason="$(cat "$_err_file" 2>/dev/null || true)"
    rm -f "$_err_file" >/dev/null 2>&1 || true
    warn "已保存配置，但首次上报失败${_reason:+（${_reason}）}。"
  fi
  echo ""
  pause
}

tg_generate_bind_link_menu() {
  local cfg enabled role center_url secret db_json usernames=() ans username payload resp link
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$enabled" = "true" ] && { [ "$role" = "center" ] || [ "$role" = "agent" ]; } || { warn "请先设为主控机或接入主控机。"; pause; return 0; }
  user_db_exists || { warn "用户数据库不存在，请先安装并创建用户。"; pause; return 0; }
  db_json="$(user_db_load)"
  mapfile -t usernames < <(echo "$db_json" | jq -r '.users | keys[] | select(. != "admin")')
  [ ${#usernames[@]} -gt 0 ] || { warn "当前没有可绑定的普通用户。"; pause; return 0; }
  clear
  print_rect_title "生成用户查流量链接" 56
  echo -e "  ${B}使用说明：${NC}"
  echo -e "    ${D}1. 在下方选择要绑定的拼车用户，脚本会生成一条 10 分钟内有效的一次性链接${NC}"
  echo -e "    ${D}2. 把链接发给对方，对方直接粘贴发送给机器人（或在 Telegram 中点开）即可完成绑定${NC}"
  echo -e "    ${D}3. 绑定后对方只能查看自己的流量、套餐与到期日，并接收 90% 流量与临期提醒，看不到其他用户${NC}"
  echo ""
  local i=1
  for username in "${usernames[@]}"; do
    echo -e "  ${C}${i}.${NC} ${UI_TXT}${username}${NC}"
    i=$((i+1))
  done
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  read -r -p "  请选择用户（回车返回）: " ans
  [ -z "${ans:-}" ] || [ "$ans" = "0" ] && return 0
  if ! [[ "$ans" =~ ^[0-9]+$ ]] || [ "$ans" -lt 1 ] || [ "$ans" -gt "${#usernames[@]}" ]; then
    warn "无效输入：$ans"
    pause
    return 0
  fi
  username="${usernames[$((ans-1))]}"
  if [ "$role" = "center" ]; then
    center_url="http://127.0.0.1:$(echo "$cfg" | jq -r '.listen_port // 25888')"
  else
    center_url="$(echo "$cfg" | jq -r '.center_url // empty')"
  fi
  secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  local _u_uid
  _u_uid="$(echo "$db_json" | jq -r --arg u "$username" '.users[$u].uid // ""')"
  payload="$(echo "$cfg" | jq -n \
    --arg vps_id "$(echo "$cfg" | jq -r '.vps_id // empty')" \
    --arg vps_name "$(echo "$cfg" | jq -r '.vps_name // empty')" \
    --arg username "$username" \
    --arg account_uid "$_u_uid" \
    '{vps_id:$vps_id,vps_name:$vps_name,username:$username,account_uid:$account_uid}')"
  resp="$(tg_center_api_post "$center_url" "$secret" "/api/bind-token" "$payload" 2>/dev/null || true)"
  link="$(echo "$resp" | jq -r '.link // empty' 2>/dev/null || true)"
  echo ""
  if [ -n "$link" ]; then
    ok "查询绑定链接已生成（有效期 10 分钟）："
    param_echo "用户" "$username"
    param_echo "链接" "$link"
  else
    err "链接生成失败，请检查主控机服务与接入密钥。"
  fi
  echo ""
  pause
}

tg_notify_test() {
  local cfg enabled role center_url secret payload resp ok_value err_msg
  cfg="$(tg_config_load)"
  enabled="$(tg_config_enabled_value "$cfg")"
  role="$(echo "$cfg" | jq -r '.role // empty')"
  [ "$enabled" = "true" ] && { [ "$role" = "center" ] || [ "$role" = "agent" ]; } || { warn "请先设为主控机或接入主控机。"; pause; return 0; }
  if [ "$role" = "center" ]; then
    center_url="http://127.0.0.1:$(echo "$cfg" | jq -r '.listen_port // 25888')"
    secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  else
    center_url="$(echo "$cfg" | jq -r '.center_url // empty')"
    secret="$(echo "$cfg" | jq -r '.access_secret // empty')"
  fi
  payload="$(echo "$cfg" | jq -n \
    --arg vps_id "$(echo "$cfg" | jq -r '.vps_id // empty')" \
    --arg vps_name "$(echo "$cfg" | jq -r '.vps_name // empty')" \
    '{vps_id:$vps_id,vps_name:$vps_name}')"
  resp="$(tg_center_api_post "$center_url" "$secret" "/api/test" "$payload" 2>/dev/null || true)"
  ok_value="$(echo "$resp" | jq -r '.ok // false' 2>/dev/null || echo false)"
  if [ "$ok_value" = "true" ]; then
    ui_flash_ok "测试消息已发送到管理员 Telegram。"
  else
    err_msg="$(echo "$resp" | jq -r '(.errors // []) | join("; ")' 2>/dev/null || true)"
    [ -n "$err_msg" ] || err_msg="请检查主控机服务、Bot Token、管理员 TG ID，且管理员需先向 Bot 发送 /start。"
    err "发送测试消息失败：$err_msg"
    pause
  fi
}

tg_prune_offline_reports() {
  local now
  now="$(date +%s)"
  _tg_prune_reports_with_lock "$now"
}

tg_disable_menu() {
  clear
  print_rect_title "卸载 TG Bot" 48
  echo -e "  ${C}1.${NC} ${UI_TXT}仅停用（保留配置与用户绑定）${NC}"
  echo -e "  ${R}2.${NC} ${UI_TXT}彻底卸载（清空全部 TG 配置）${NC}"
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  local mode
  read -r -p "  请选择操作（回车返回）: " mode
  case "${mode:-}" in
    1)
      ask_confirm_yn "  确认停用 TG Bot 并保留配置吗？[y/N]: " || return 0
      remove_tg_agent_cron || true
      tg_stop_center_service || true
      rm -f "$TG_CENTER_APP" >/dev/null 2>&1 || true
      rmdir "${TG_AGENT_LOCK_FILE}.d" >/dev/null 2>&1 || true
      tg_mark_disabled_keep_config || warn "TG Bot 配置状态保存失败。"
      ui_flash_ok "TG Bot 已停用，配置与绑定关系已保留。"
      ;;
    2)
      ask_confirm_yes "  输入 yes 确认彻底卸载并清空全部 TG 配置（回车取消）: " || return 0
      remove_tg_agent_cron || true
      tg_stop_center_service || true
      rm -f "$TG_CENTER_APP" "$TG_CONFIG_FILE" "$TG_TASK_RECEIPTS_FILE" >/dev/null 2>&1 || true
      rmdir "${TG_AGENT_LOCK_FILE}.d" >/dev/null 2>&1 || true
      ui_flash_ok "TG Bot 已彻底卸载并清空全部配置。"
      ;;
    ""|0|q|Q) return 0 ;;
    *) warn "无效输入：$mode"; sleep 1 ;;
  esac
}

telegram_bot_manager_menu() {
  while true; do
    clear
    print_rect_title "Telegram Bot" 56
    local cfg enabled role role_label vps_name center_url access_secret join_uri
    cfg="$(tg_config_load)"
    enabled="$(tg_config_enabled_value "$cfg")"
    role="$(echo "$cfg" | jq -r '.role // ""')"
    vps_name="$(echo "$cfg" | jq -r '.vps_name // ""')"
    center_url="$(echo "$cfg" | jq -r '.center_url // ""')"
    access_secret="$(echo "$cfg" | jq -r '.access_secret // ""')"
    if [ "$enabled" = "true" ] && { [ "$role" = "center" ] || [ "$role" = "agent" ]; }; then
      tg_ensure_unified_sync_cron || true
    fi

    if [ "$role" = "center" ]; then
      echo -e "  ${D}本机是主控机（同时管理本机用户）。复制下方「接入串」到其他 VPS 即可接入。${NC}"
      echo ""
    elif [ "$role" = "agent" ]; then
      echo -e "  ${D}本机是被控机，数据与远程管理已接入主控机。${NC}"
      echo ""
    else
      echo -e "  ${UI_TXT}通过 Telegram 机器人集中管理多台 VPS 的用户流量（类似 VPS 探针）：${NC}"
      echo -e "    ${D}• 管理员：随时查所有机器流量、远程停用/续期/改套餐，接收失联与到期提醒${NC}"
      echo -e "    ${D}• 拼车用户：绑定后可自助查自己的流量，自动收到超额和到期提醒${NC}"
      echo ""
      echo -e "  ${B}快速上手（共 4 步）：${NC}"
      echo -e "    ${D}第 1 步：挑 1 台稳定的 VPS，选「1. 把本机设为主控机」（只需填一次机器人信息）${NC}"
      echo -e "    ${D}第 2 步：在主控机复制「接入串」，去其他 VPS 选「2. 把本机接入主控机」粘贴即可${NC}"
      echo -e "    ${D}第 3 步：在任意一台机器选「生成用户查流量链接」，把链接发给拼车用户${NC}"
      echo -e "    ${D}第 4 步：拼车用户把链接直接粘贴发送给 TG Bot，即可自助查询流量与接收提醒${NC}"
      echo ""
    fi

    case "$role" in
      center)
        if [ "$enabled" = "true" ]; then
          role_label="${G}● 主控机（运行中）${NC}"
        else
          role_label="${Y}○ 主控机（已停用）${NC}"
        fi
        ;;
      agent)
        if [ "$enabled" = "true" ]; then
          role_label="${G}● 被控机（运行中）${NC}"
        else
          role_label="${Y}○ 被控机（已停用）${NC}"
        fi
        ;;
      *)
        role_label="${D}○ 未启用${NC}"
        ;;
    esac

    join_uri=""
    if [ "$role" = "center" ] && [ -n "$center_url" ] && [ -n "$access_secret" ]; then
      join_uri="$(tg_build_join_uri "$center_url" "$access_secret" 2>/dev/null || true)"
    fi

    local _tg_sum _tg_line _tg_w _tg_max=56
    _tg_sum="$(ui_kv_line "当前角色" "$role_label")"
    [ -n "$vps_name" ] && _tg_sum="${_tg_sum}"$'\n'"$(ui_kv_line "本机名称" "${W}${vps_name}${NC}")"
    if [ "$role" = "agent" ] && [ -n "$center_url" ]; then
      _tg_sum="${_tg_sum}"$'\n'"$(ui_kv_line "主控地址" "${UI_TXT}${center_url}${NC}")"
    fi
    if [ -n "$join_uri" ]; then
      _tg_sum="${_tg_sum}"$'\n'"$(ui_kv_line "接入串" "${C}${join_uri}${NC}")"
    fi
    while IFS= read -r _tg_line; do
      _tg_w="$(text_display_width "$_tg_line")"
      _tg_w=$((_tg_w - 2))
      [ "$_tg_w" -gt "$_tg_max" ] && _tg_max="$_tg_w"
    done <<< "$_tg_sum"
    ui_thin_hr "$_tg_max"
    printf '%s\n' "$_tg_sum"
    ui_thin_hr "$_tg_max"
    echo ""

    local act
    if [ "$role" = "center" ] || [ "$role" = "agent" ]; then
      local opt1_label
      if [ "$role" = "center" ]; then
        [ "$enabled" = "true" ] && opt1_label="修改主控机设置" || opt1_label="启动主控机"
      else
        [ "$enabled" = "true" ] && opt1_label="修改被控机设置" || opt1_label="启动被控机"
      fi
      echo -e "  ${C}1.${NC} ${UI_TXT}${opt1_label}${NC}"
      echo -e "  ${C}2.${NC} ${UI_TXT}生成用户查流量链接${NC}"
      echo -e "  ${C}3.${NC} ${UI_TXT}给管理员发测试消息${NC}"
      echo -e "  ${R}4.${NC} ${UI_TXT}卸载 TG Bot${NC}"
      echo -e "  ${D}0. 返回${NC}"
      echo ""
      read -r -p "  请选择操作（回车返回）: " act
      case "${act:-}" in
        1)
          if [ "$enabled" != "true" ]; then
            tg_start_existing_config && pause
            continue
          fi
          if [ "$role" = "center" ]; then tg_setup_center; else tg_setup_agent; fi
          ;;
        2) tg_generate_bind_link_menu ;;
        3) tg_notify_test ;;
        4) tg_disable_menu ;;
        0|q|Q|"") return 0 ;;
        *) warn "无效输入：$act"; sleep 1 ;;
      esac
    else
      echo -e "  ${C}1.${NC} ${UI_TXT}把本机设为主控机${NC}"
      echo -e "  ${C}2.${NC} ${UI_TXT}把本机接入主控机${NC}"
      echo -e "  ${D}0. 返回${NC}"
      echo ""
      read -r -p "  请选择操作（回车返回）: " act
      case "${act:-}" in
        1) tg_setup_center ;;
        2) tg_setup_agent ;;
        0|q|Q|"") return 0 ;;
        *) warn "无效输入：$act"; sleep 1 ;;
      esac
    fi
  done
}
