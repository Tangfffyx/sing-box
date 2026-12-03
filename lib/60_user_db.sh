#!/usr/bin/env bash
# ============================================================
# 模块: 60_user_db.sh
# 职责: 用户数据库 CRUD（纯数据操作，不含 UI）
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh (with_manager_lock)
# ============================================================

user_db_min_template() {
  cat <<'JSON'
{
  "enabled": true,
  "meta": {
    "data_updated_at_text": ""
  },
  "users": {
    "admin": {
      "enabled": true,
      "disabled_reason": null,
      "quota_gb": 0,
      "used_up_bytes": 0,
      "used_down_bytes": 0,
      "manual_added_bytes": 0,
      "last_live_up_bytes": 0,
      "last_live_down_bytes": 0,
      "last_reset_period": "",
      "reset_day": 0,
      "expire_at": "0",
      "allow_all_nodes": true,
      "nodes": []
    }
  }
}
JSON
}

user_db_exists() {
  [ -s "$USER_DB_FILE" ] && jq -e '.enabled == true and (.users.admin != null)' "$USER_DB_FILE" >/dev/null 2>&1
}

user_db_load() {
  if user_db_exists; then
    cat "$USER_DB_FILE"
    return 0
  fi
  if [ -s "$USER_DB_FILE" ] && ! jq -e . "$USER_DB_FILE" >/dev/null 2>&1; then
    backup_corrupt_json_file "$USER_DB_FILE"
  fi
  user_db_min_template
}

user_db_save() {
  with_manager_lock _user_db_save_body "$@"
}

user_db_touch_data_updated_at() {
  with_manager_lock _user_db_touch_data_updated_at_body "$@"
}

_user_db_touch_data_updated_at_body() {
  user_db_exists || return 0
  local db_json now_text
  db_json="$(user_db_load)"
  now_text="$(date '+%Y-%m-%d %H:%M:%S')"
  db_json="$(printf '%s\n' "$db_json" | jq --arg now "$now_text" '
    .meta = (.meta // {})
    | .meta.data_updated_at_text = $now
    | .meta.last_sync_ok_at = $now
    | .meta.last_sync_error = ""
  ')" || return 1
  user_db_save "$db_json"
}

user_db_record_sync_status() {
  with_manager_lock _user_db_record_sync_status_body "$@"
}

_user_db_record_sync_status_body() {
  user_db_exists || return 0
  local status="${1:-ok}" reason="${2:-}" db_json now_text
  db_json="$(user_db_load)"
  now_text="$(date '+%Y-%m-%d %H:%M:%S')"
  if [ "$status" = "ok" ]; then
    db_json="$(printf '%s\n' "$db_json" | jq --arg now "$now_text" '
      .meta = (.meta // {})
      | .meta.data_updated_at_text = $now
      | .meta.last_sync_ok_at = $now
      | .meta.last_sync_error = ""
    ')" || return 1
  else
    db_json="$(printf '%s\n' "$db_json" | jq --arg now "$now_text" --arg err "$reason" '
      .meta = (.meta // {})
      | .meta.last_sync_error = $err
      | .meta.last_sync_error_at = $now
    ')" || return 1
  fi
  user_db_save "$db_json"
}

# 把当前运行配置中的用户凭据缓存到 user_db（仅补充/更新，不删除已停用或暂撤权用户的旧凭据）
user_db_capture_credentials_from_config() {
  local db_json="$1" config_json="$2"
  printf '%s\n' "$db_json" | jq --argjson cfg "$config_json" '
    reduce ($cfg.inbounds[]? | .users[]?) as $u (. ;
      ($u.name // $u.username // "") as $full
      | if $full == "" then .
        else
          (if ($full | contains("@")) then ($full | split("@")[1]) else "admin" end) as $biz
          | if .users[$biz] != null then
              .users[$biz].credentials = ((.users[$biz].credentials // {}) + {($full): $u})
            else . end
        end
    )
  '
}

_user_db_save_body() {
  local db_json="$1"
  mkdir -p /etc/sing-box 2>/dev/null || true
  atomic_write_json_file "$USER_DB_FILE" "$db_json" "用户数据库"
}

user_billable_bytes() {
  local db_json="$1" username="$2"
  echo "$db_json" | jq -r --arg u "$username" '
    (.users[$u].used_up_bytes // 0)
    + (.users[$u].used_down_bytes // 0)
    + (.users[$u].manual_added_bytes // 0)
  '
}

package_text_for_user() {
  local db_json="$1" username="$2"
  local quota
  quota="$(echo "$db_json" | jq -r --arg u "$username" '.users[$u].quota_gb // 0')"
  if [ "$quota" = "0" ]; then
    echo "不限"
  else
    echo "${quota}GB"
  fi
}

user_db_enabled_users() {
  local db_json="$1"
  echo "$db_json" | jq -r '.users | to_entries[] | select(.value.enabled == true) | .key' | awk 'NF'
}

user_db_all_users() {
  local db_json="$1"
  echo "$db_json" | jq -r '.users | to_entries[] | .key' | awk 'NF'
}

user_db_user_exists() {
  local db_json="$1" username="$2"
  echo "$db_json" | jq -e --arg u "$username" '.users[$u] != null' >/dev/null 2>&1
}

user_db_user_is_enabled() {
  local db_json="$1" username="$2"
  echo "$db_json" | jq -e --arg u "$username" '.users[$u].enabled == true' >/dev/null 2>&1
}

user_db_user_allow_node() {
  local db_json="$1" username="$2" node_key="$3"
  echo "$db_json" | jq -e --arg u "$username" --arg n "$node_key" '
    (.users[$u].allow_all_nodes == true) or ((.users[$u].nodes // []) | index($n) != null)
  ' >/dev/null 2>&1
}

# 节点添加时的扩展点（当前设计：新节点只给 admin，不自动分配给其他用户）
user_db_on_node_added() {
  local db_json="$1" node_key="$2"
  echo "$db_json"
}

user_db_cleanup_missing_nodes() {
  local db_json="$1" json="$2"
  local available_json
  available_json="$(
    list_all_node_keys "$json" | jq -R . | jq -s '.'
  )"
  echo "$db_json" | jq --argjson available "$available_json" "${JQ_NODE_PART}"'
    .users |= with_entries(
      .value.nodes = (
        (.value.nodes // [])
        | [.[] | . as $n | select(($available | index($n)) != null)]
        | unique
      )
      | if (.value.credentials // null | type) == "object" then
          .value.credentials |= with_entries(
            node_part(.key) as $np
            | select(($available | index($np)) != null)
          )
        else . end
    )
  '
}

user_db_cleanup_current_and_save() {
  with_manager_lock _user_db_cleanup_current_and_save_body "$@"
}

_user_db_cleanup_current_and_save_body() {
  local db_json json cleaned
  user_db_exists || return 0
  db_json="$(user_db_load)"
  json="$(config_load)"
  cleaned="$(user_db_cleanup_missing_nodes "$db_json" "$json")" || return 1
  user_db_save "$cleaned"
  return 0
}
