#!/usr/bin/env bash
# ============================================================
# 模块: 61_user_manager.sh
# 职责: 用户管理业务逻辑（投影、同步、自动控制）
# 依赖: 00_base.sh, 10_config.sh, 20_protocol.sh, 30_route.sh,
#       50_v2ray_api.sh, 60_user_db.sh
# ============================================================

user_manager_apply_to_json() {
  local json="$1" db_json="$2" meta_json="${3:-}"
  local work_json="$json"
  local inv_lines=() line idx entry_key proto port inbound
  work_json="$(config_normalize "$work_json")" || return 1
  mapfile -t inv_lines < <(protocol_entry_inventory_ext "$work_json")
  for line in "${inv_lines[@]}"; do
    IFS=$'\x01' read -r idx entry_key proto port <<< "$line"
    inbound="$(find_inbound_by_entry_key "$work_json" "$entry_key")"
    [ -n "$inbound" ] || continue

    # Plan credentials in one jq pass; only new credentials need external generators.
    local plan users_json missing desired new_obj
    plan="$(echo "$inbound" | jq -c --argjson db "$db_json" --arg entry "$entry_key" --arg proto "$proto" "${JQ_NODE_PART}"'
      def business($n): if ($n|contains("@")) then ($n|split("@")[1]) else "admin" end;
      . as $ib
      | [(.users // [])[] | (.name // .username // "") | node_part(.)
         | select(contains("-to-") and . != $entry)] | unique as $relays
      | def allowed($node):
          $db.users | to_entries[] | select(.key != "admin")
          | select($proto != "socks" or .value.enabled == true)
          | select(.value.allow_all_nodes == true or ((.value.nodes // []) | index($node)) != null)
          | $node + "@" + .key;
      [if $proto != "socks" or $db.users.admin.enabled == true then $entry else empty end,
       allowed($entry), ($relays[] | . as $node | $node, allowed($node))] as $desired
      | (reduce ($ib.users // [])[] as $u ({}; .[$u.name // $u.username] //= $u)) as $existing
      | [$desired[] | . as $name
          | ($db.users[business($name)].credentials[$name] // null) as $cached
          | ($existing[$name]
             // (if $cached != null then
                   (if $proto == "socks" then ($cached | del(.name) | .username = $name)
                    else ($cached | del(.username) | .name = $name) end)
                 else null end)
             // (if $proto == "socks" and node_part($name) == $entry then
                  [$ib.users[]? | select((.username // "") != "")
                   | select((node_part(.username)|contains("-to-")|not) and business(.username) == business($name))
                   | .username=$name][0] else null end)) as $object
          | {name:$name,object:$object}]
    ')" || return 1
    users_json="$(echo "$plan" | jq -c '[.[].object | select(. != null)]')" || return 1
    while IFS= read -r desired; do
      [ -n "$desired" ] || continue
      new_obj="$(build_user_object_from_inbound "$inbound" "$desired")" || return 1
      users_json="$(echo "$users_json" | jq -c --argjson obj "$new_obj" '. + [$obj]')" || return 1
    done < <(echo "$plan" | jq -r '.[] | select(.object == null) | .name')
    # Match the original desired order, including credentials just created.
    users_json="$(echo "$users_json" | jq -c --argjson plan "$plan" '
      (reduce .[] as $u ({}; .[$u.name // $u.username]=$u)) as $by_name
      | [$plan[].name | $by_name[.]]
    ')" || return 1
    work_json="$(echo "$work_json" | jq --argjson idx "$idx" --argjson users "$users_json" '.inbounds[$idx].users = $users')" || return 1
  done

  if [ -n "$meta_json" ]; then
    work_json="$(route_rebuild "$work_json" "$meta_json")" || return 1
  else
    work_json="$(route_rebuild "$work_json")" || return 1
  fi
  work_json="$(filter_disabled_auth_users "$work_json" "$db_json")" || return 1
  ensure_v2ray_api_on_json "$work_json" || return 1
}

filter_disabled_auth_users() {
  local json="$1" db_json="$2"
  local enabled_json
  enabled_json="$(echo "$db_json" | jq -c '[.users | to_entries[] | select(.value.enabled == true) | .key]')"
  echo "$json" | jq "${JQ_AUTH_USERS}"'
    def user_enabled($u):
      if ($u | contains("@")) then ($enabled | index(($u | split("@")[1]))) != null
      else ($enabled | index("admin")) != null
      end;

    .route.rules |= map(
      if (.auth_user? == null) then .
      else
        (auth_users_array | map(select(user_enabled(.)))) as $remain
        | if ($remain | length) == 0 then empty
          elif ($remain | length) == 1 then .auth_user = $remain[0]
          else .auth_user = $remain
          end
      end
    )
  ' --argjson enabled "$enabled_json"
}

# 菜单传入前后快照用于提取字段补丁；在锁内将补丁合并到最新数据。
# 同字段被其他管理操作修改时拒绝提交，避免无声覆盖。
merge_user_edit() {
  local current="$1" before="$2" after="$3" mode="${4:-edit}" target="${5:-}"
  printf '%s' "$current" | jq --argjson before "$before" --argjson after "$after" --arg mode "$mode" --arg target "$target" '
    def policy: del(.used_up_bytes,.used_down_bytes,.last_live_up_bytes,.last_live_down_bytes,.manual_added_bytes,.credentials);
    reduce ((($before.users|keys) + ($after.users|keys)) | unique[]) as $u (. ;
      ($before.users[$u]) as $old | ($after.users[$u]) as $new
      | if $old == null then
          if .users[$u] != null then error("用户已被其他操作创建: " + $u) else .users[$u]=$new end
        elif $new == null then
          if .users[$u] == null then .
          elif ((.users[$u]|policy) != ($old|policy)) then error("用户状态已变化，请重新确认删除: " + $u)
          else del(.users[$u]) end
        else
          ([$new|keys[] | select(. != "used_up_bytes" and . != "used_down_bytes" and . != "last_live_up_bytes" and . != "last_live_down_bytes" and . != "credentials")
            | . as $f | select($new[$f] != $old[$f])]) as $fields
          | if ($fields|length) == 0 and ($u != $target or $mode != "reset") then .
            elif .users[$u] == null then error("用户已被删除: " + $u)
            else reduce $fields[] as $f (. ;
              if $f == "manual_added_bytes" and $mode == "add" then
                .users[$u][$f] = ((.users[$u][$f] // 0) + ($new[$f] // 0) - ($old[$f] // 0))
                | ((.users[$u].used_up_bytes // 0) + (.users[$u].used_down_bytes // 0) + (.users[$u].manual_added_bytes // 0)) as $tot
                | if $tot < 0 then .users[$u].manual_added_bytes = (.users[$u].manual_added_bytes - $tot) else . end
              elif $f == "manual_added_bytes" and $mode == "reset" then .
              elif .users[$u][$f] != $old[$f] then error("字段已被其他操作修改: " + $u + "." + $f)
              else .users[$u][$f]=$new[$f] end)
            end
        end)
    | if $mode == "reset" then
        if .users[$target] == null then error("用户不存在") else
          .users[$target].used_up_bytes=0 | .users[$target].used_down_bytes=0 | .users[$target].manual_added_bytes=0
        end
      else . end
  '
}

# 单个用户状态实时重算（清零 / 补正 / 改套餐 / 续期共用同一套优先级）
# 优先级：1. 手动停用 > 2. 已过期 > 3. 超流量 > 4. 正常启用
user_db_reconcile_user_status() {
  local db_json="$1" username="$2" today="${3:-$(user_today_date 2>/dev/null || date +%F)}"
  printf '%s' "$db_json" | jq --arg u "$username" --arg today "$today" '
    if .users[$u] == null then .
    else
      .users[$u] |= (
        (.disabled_reason // null) as $reason
        | (.expire_at // "0") as $exp
        | (.quota_gb // 0) as $quota
        | ((.used_up_bytes // 0) + (.used_down_bytes // 0) + (.manual_added_bytes // 0)) as $used
        | if ($reason == "manual" and (.enabled != true)) then
            .enabled = false | .disabled_reason = "manual"
          elif ($exp != "0" and $today >= $exp) then
            .enabled = false | .disabled_reason = "expired"
          elif ($quota > 0 and $used >= ($quota * 1073741824)) then
            .enabled = false | .disabled_reason = "quota_exceeded"
          else
            .enabled = true | .disabled_reason = null
          end
      )
    end
  '
}

# 判断两次 user_db 变更是否会影响 sing-box 运行配置（节点凭据或路由规则）
# 返回 0 表示纯资料改动（如仅调整未触发状态变化的套餐/到期日/修正流量，或增删无节点用户），可直接落盘无需重载
user_db_runtime_projection_unchanged() {
  local old_db="$1" new_db="$2"
  jq -ne --argjson a "$old_db" --argjson b "$new_db" '
    def runtime_view:
      (.users // {})
      | with_entries(
          select(.key == "admin" or (.value.allow_all_nodes == true) or ((.value.nodes // []) | length > 0))
          | .value = {
              enabled: (.value.enabled == true),
              allow_all_nodes: (.value.allow_all_nodes == true),
              nodes: ((.value.nodes // []) | sort)
            }
        );
    ($a | runtime_view) == ($b | runtime_view)
  ' >/dev/null 2>&1
}

user_manager_commit_edit() {
  with_manager_lock _user_manager_commit_edit_body "$@"
}

_user_manager_commit_edit_body() {
  local before="$1" after="$2" mode="${3:-edit}" target="${4:-}" current_db merged
  sync_user_usage_counters || return 1
  current_db="$(user_db_load)"
  merged="$(merge_user_edit "$current_db" "$before" "$after" "$mode" "$target")" || {
    err "数据已变化或输入无效，请重新打开菜单后操作。"
    return 1
  }
  if [ -n "$target" ]; then
    merged="$(user_db_reconcile_user_status "$merged" "$target")" || return 1
  fi
  # 纯资料变更快速通道：不影响运行中节点权限/启停状态时，直接保存用户库，毫秒级完成（停服维护期间也不会意外拉起服务）
  if user_db_runtime_projection_unchanged "$current_db" "$merged"; then
    user_db_save "$merged" || {
      err "用户数据保存失败。"
      return 1
    }
    [ "${_USER_MANAGER_APPLY_QUIET_OK:-0}" = "1" ] || ok "用户变更已保存。"
    return 0
  fi
  _user_manager_apply_changes_body "$merged"
}

user_manager_apply_changes() {
  with_manager_lock _user_manager_apply_changes_body "$@"
}

_user_manager_apply_changes_body() {
  local db_json="$1" base_json="${2:-}" meta_json="${3:-}"
  if [ "${_USER_KEEP_LATEST_DB:-0}" = "1" ]; then
    sync_user_usage_counters || return 1
    db_json="$(user_db_load)"
  fi
  [ -n "$base_json" ] || base_json="$(config_load)"

  db_json="$(user_db_cleanup_missing_nodes "$db_json" "$base_json")" || return 1

  local applied_json
  applied_json="$(user_manager_apply_to_json "$base_json" "$db_json" "$meta_json")" || {
    err "分配节点生成失败。"
    return 1
  }
  db_json="$(user_db_capture_credentials_from_config "$db_json" "$applied_json")" || return 1

  local old_db_json="" had_db=0
  if user_db_exists; then
    old_db_json="$(user_db_load)"
    had_db=1
  fi
  # 抓 old_config 用于 meta_save 失败时回滚（即使调用方没传 meta_json 也无害——下面只在传了时才用）
  local old_config_json
  old_config_json="$(config_load 2>/dev/null)" || old_config_json='{}'

  user_db_save "$db_json" || {
    err "用户数据保存失败，本次修改未生效。"
    return 1
  }

  if ! _CONFIG_APPLY_QUIET_OK=1 config_apply_no_usage_sync "$applied_json"; then
    # config 失败，回滚 user_db
    if [ "$had_db" = "1" ]; then
      user_db_save "$old_db_json" || { warn "配置应用失败，用户数据也未能恢复。"; tech_detail "$USER_DB_FILE"; }
    else
      rm -f "$USER_DB_FILE" >/dev/null 2>&1 || { warn "配置应用失败，用户数据也未能清理。"; tech_detail "$USER_DB_FILE"; }
    fi
    return 1
  fi

  # config 已成功，提交 meta（如果调用方传了 meta_json）
  if [ -n "$meta_json" ]; then
    if ! meta_save "$meta_json"; then
      err "节点附加信息保存失败，正在恢复原配置和用户数据..."
      _CONFIG_APPLY_QUIET_OK=1 _CONFIG_SKIP_USAGE_SYNC=1 config_apply "$old_config_json" \
        || { err "原配置恢复失败。"; tech_detail "$CONFIG_FILE"; }
      if [ "$had_db" = "1" ]; then
        user_db_save "$old_db_json" || { warn "用户数据恢复失败。"; tech_detail "$USER_DB_FILE"; }
      else
        rm -f "$USER_DB_FILE" >/dev/null 2>&1 || { warn "用户数据清理失败。"; tech_detail "$USER_DB_FILE"; }
      fi
      return 1
    fi
  fi

  [ "${_USER_MANAGER_APPLY_QUIET_OK:-0}" = "1" ] || ok "用户变更已应用。"
  return 0
}

user_manager_runtime_sync() {
  local db_json current_json desired_json current_norm desired_norm updated_db
  db_json="$(user_db_load)"
  if [ ! -e "$USER_DB_FILE" ]; then
    user_db_save "$db_json" || return 1
  elif ! user_db_exists; then
    err "用户数据已损坏，已跳过自动同步以保护现有数据。"; tech_detail "$USER_DB_FILE"
    return 1
  fi

  current_json="$(config_load)"
  desired_json="$(user_manager_apply_to_json "$current_json" "$db_json")" || {
    err "生成用户流量统计配置失败。"
    return 1
  }

  updated_db="$(user_db_capture_credentials_from_config "$db_json" "$desired_json")" || return 1
  if [ "$(printf '%s' "$db_json" | jq -Sc .)" != "$(printf '%s' "$updated_db" | jq -Sc .)" ]; then
    user_db_save "$updated_db" || return 1
  fi

  current_norm="$(echo "$current_json" | jq -S .)"
  desired_norm="$(echo "$desired_json" | jq -S .)"
  if [ "$current_norm" != "$desired_norm" ]; then
    if _CONFIG_APPLY_QUIET_OK=1 config_apply "$desired_json"; then
      ok "配置已同步。"
    else
      err "配置同步失败。"
      return 1
    fi
  fi

  return 0
}

# ---------- 自动控制（到期/超额/重置） ----------

user_today_date() {
  TZ="${BUSINESS_TZ:-CST-8}" date +%F
}

user_current_period() {
  TZ="${BUSINESS_TZ:-CST-8}" date +%Y-%m
}

user_manager_reconcile_user_state() {
  with_manager_lock _user_manager_reconcile_user_state_body
}

_user_manager_reconcile_user_state_body() {
  init_manager_env || return 1
  user_db_exists || return 0
  local usage_sync_rc=0
  if ! sync_user_usage_counters; then
    if [ "${_USER_WATCH_ALLOW_STALE_SYNC:-0}" = "1" ]; then
      usage_sync_rc=1
    else
      return 1
    fi
  fi

  local db_json json today period today_day last_day result changed
  db_json="$(user_db_load)"
  json="$(config_load)"
  # 单一时间真理源：所有派生字段都从 today 字符串切片，避免连续调多次 date 在毫秒级跨日导致字段错位
  today="$(user_today_date)"
  period="${today:0:7}"
  today_day=$((10#${today:8:2}))
  last_day=$(awk -v y="${today:0:4}" -v m="${today:5:2}" 'BEGIN {
    split("31 28 31 30 31 30 31 31 30 31 30 31", d, " ")
    d[2] = (y%4==0 && (y%100!=0 || y%400==0)) ? 29 : 28
    print d[m+0]
  }')

  result="$(echo "$db_json" | jq --arg today "$today" --arg period "$period" --argjson today_day "$today_day" --argjson last_day "$last_day" '
    .users |= with_entries(
      .value as $v
      | ($v.expire_at // "0") as $expire
      | ($v.reset_day // 0) as $reset_day
      | ($v.last_reset_period // "") as $last_reset
      | ($v.quota_gb // 0) as $quota
      | ($v.disabled_reason // null) as $reason
      | ($expire != "0" and ($today >= $expire)) as $expired
      | (
          if ($reset_day == 32) then $last_day
          elif ($reset_day >= 1 and $reset_day <= 29) then
            (if ($reset_day > $last_day) then $last_day else $reset_day end)
          else 0 end
        ) as $effective_reset_day

      | ($period | split("-") | map(tonumber)) as $ym
      | (if $ym[1] == 1 then [($ym[0]-1),12] else [$ym[0],($ym[1]-1)] end) as $prev
      | (if $today_day >= $effective_reset_day then $period
         else (($prev[0]|tostring) + "-" + ("0" + ($prev[1]|tostring))[-2:]) end) as $due_period
      # 新建用户/调整重置日先建账，不追溯清零；已有账期则补做漏掉的重置。
      | if ($effective_reset_day > 0 and $last_reset == "") then
          .value.last_reset_period = $due_period
        else . end
      # 1. 到期检查：expire_at 为到期停用日，当天即禁用
      | if $expired then
          .value.enabled = false
          | if ($reason == "manual") then
              .value.disabled_reason = "manual"
            else
              .value.disabled_reason = "expired"
            end
        end
      # 2. 重置检查
      | if (($expired | not) and $effective_reset_day > 0 and $last_reset != "" and $last_reset < $due_period) then
          .value.used_up_bytes = 0
          | .value.used_down_bytes = 0
          | .value.manual_added_bytes = 0
          | .value.last_reset_period = $due_period
          | if ((.value.disabled_reason // null) == "quota_exceeded") then
              .value.enabled = true
              | .value.disabled_reason = null
            else . end
        else . end
      # 3. 超额检查（重置后 billable 已清零，不会误判）
      | if ($quota > 0 and .value.enabled == true) then
          ((.value.used_up_bytes // 0) + (.value.used_down_bytes // 0) + (.value.manual_added_bytes // 0)) as $current_billable
          | if ($current_billable >= ($quota * 1073741824)) then
              .value.enabled = false
              | .value.disabled_reason = "quota_exceeded"
            else . end
        else . end
    )
  ')" || return 1

  changed="$(jq -n --argjson old "$db_json" --argjson new "$result" 'if ($old == $new) then "0" else "1" end' | tr -d '"')"

  if [ "$changed" = "1" ]; then
    user_manager_apply_changes "$result" "$json" >/dev/null 2>&1 || return 1
  fi
  return "$usage_sync_rc"
}

apply_automatic_user_controls() {
  user_manager_reconcile_user_state
}

user_watch_run() {
  # cron 场景下用 flock 排他锁，避免与交互式操作并发修改文件
  local lock_fd sync_ok=1 ctrl_ok=1 err_msg="" sync_err="" ctrl_err=""
  user_db_exists || return 0
  mkdir -p "$(dirname "$SB_LOCK_FILE")" 2>/dev/null || true
  if ! has_cmd flock || ! { exec {lock_fd}>"$SB_LOCK_FILE"; } 2>/dev/null; then
    err "另一项操作正在进行，本轮后台同步已跳过。"
    return 1
  fi
  flock -n "$lock_fd" || { exec {lock_fd}>&-; return 0; }
  # 设置哨兵告知嵌套的 config_apply 已持锁，避免重入死锁
  _CONFIG_LOCK_HELD=1
  if ! sync_err="$(user_manager_background_sync 2>&1 >/dev/null)"; then
    sync_ok=0
    sync_err="$(printf '%s' "$sync_err" | tr '\r\n' ' ' | sed 's/  */ /g' | cut -c1-120)"
    err_msg="配置同步失败${sync_err:+：${sync_err}}"
  fi
  if ! ctrl_err="$(_USER_WATCH_ALLOW_STALE_SYNC=1 apply_automatic_user_controls 2>&1 >/dev/null)"; then
    ctrl_ok=0
    ctrl_err="$(printf '%s' "$ctrl_err" | tr '\r\n' ' ' | sed 's/  */ /g' | cut -c1-120)"
    err_msg="${err_msg:+${err_msg}；}自动控制失败${ctrl_err:+：${ctrl_err}}"
  fi
  if [ "$sync_ok" -eq 1 ] && [ "$ctrl_ok" -eq 1 ]; then
    user_db_record_sync_status ok >/dev/null 2>&1 || true
  else
    user_db_record_sync_status err "${err_msg:-后台同步失败}" >/dev/null 2>&1 || true
  fi
  _CONFIG_LOCK_HELD=0
  exec {lock_fd}>&-
  [ "$sync_ok" -eq 1 ] && [ "$ctrl_ok" -eq 1 ]
}

ensure_user_manager_ready() {
  init_manager_env || return 1
  if user_db_exists; then
    return 0
  fi
  if [ -e "$USER_DB_FILE" ]; then
    if [ -s "$USER_DB_FILE" ]; then
      backup_corrupt_json_file "$USER_DB_FILE" || true
    fi
    err "用户数据已损坏，为保护现有用户和流量数据，已停止自动重置。"
    tech_detail "请检查 $USER_DB_FILE，或从同目录 .corrupt.* 备份恢复"
    return 1
  fi
  user_db_save "$(user_db_min_template)" || {
    err "用户数据初始化失败。"; tech_detail "$USER_DB_FILE"
    return 1
  }
  ok "用户数据已初始化，默认启用 admin。"
  return 0
}

user_manager_background_sync() {
  user_db_exists || return 0
  init_manager_env || return 1
  user_db_cleanup_current_and_save || return 1
  user_manager_runtime_sync || return 1
  return 0
}
