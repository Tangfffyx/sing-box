#!/usr/bin/env bash
# ============================================================
# 模块: 62_user_menu.sh
# 职责: 用户管理交互菜单（纯 UI 层）
# 依赖: 00_base.sh, 01_utils.sh, 60_user_db.sh, 61_user_manager.sh
# ============================================================

user_package_invalid_return() {
  ui_echo "  ${Y}!${NC} 输入无效，未作修改。"
}

show_user_status_table() {
  local db_json="$1" page="${2:-1}" page_size="${3:-0}"
  local term_cols=80 narrow=0
  if [ -n "${COLUMNS:-}" ] && [[ "${COLUMNS}" =~ ^[0-9]+$ ]]; then
    term_cols="$COLUMNS"
  elif [ -t 1 ] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || echo 80)"
  fi
  [ "$term_cols" -lt 70 ] && narrow=1

  # 单次 jq + 单次 awk 完成整张表的格式化、宽度计算与分页（零逐行子进程）
  printf '%s\n' "$db_json" | jq -r '
    .users
    | to_entries
    | .[]
    | (.value.enabled == true) as $en
    | (.value.disabled_reason // "") as $reason
    | (if $en then "正常"
       elif $reason == "quota_exceeded" or $reason == "quota" then "超流量停用"
       elif $reason == "expired" then "已过期停用"
       else "手动停用" end) as $st
    | ((.value.used_up_bytes // 0) + (.value.used_down_bytes // 0) + (.value.manual_added_bytes // 0)) as $used
    | (.value.quota_gb // 0) as $qgb
    | [
        .key,
        $st,
        ($used | tostring),
        ($qgb | tostring),
        (if (.value.reset_day // 0) == 0 then "不重置" elif (.value.reset_day // 0) == 32 then "月底" else ((.value.reset_day|tostring) + "号") end),
        (if (.value.expire_at // "0") == "0" then "永久" else (.value.expire_at // "0") end)
      ] | join("\u0001")
  ' | LC_ALL=C awk -F $'\x01' \
    -v narrow="$narrow" \
    -v page="$page" \
    -v page_size="$page_size" \
    -v c_w="$W" -v c_g="$G" -v c_y="$Y" -v c_r="$R" -v c_d="$D" -v c_nc="$NC" '
    function dwidth(s,    t, n, i, c, b3, w) {
      t = s
      gsub(/\033\[[0-9;]*[A-Za-z]/, "", t)
      gsub(/\\033\[[0-9;]*[A-Za-z]/, "", t)
      n = length(t); i = 1; w = 0
      while (i <= n) {
        c = substr(t, i, 1)
        if (c >= " " && c <= "~") { w += 1; i += 1 }
        else {
          b3 = substr(t, i, 3)
          if (b3 == "─" || b3 == "█" || b3 == "░" || b3 == "▸" || b3 == "•" || b3 == "✓" || b3 == "✗" || b3 == "—") {
            w += 1; i += 3
          } else if (c >= "\360") { w += 2; i += 4 }
          else if (c >= "\340") { w += 2; i += 3 }
          else if (c >= "\300") { w += 1; i += 2 }
          else { i += 1 }
        }
      }
      return w
    }
    function fmt_bytes(b) {
      if (b < 1073741824) return sprintf("%.1f MB", b / 1048576.0)
      if (b < 1099511627776) return sprintf("%.1f GB", b / 1073741824.0)
      return sprintf("%.1f TB", b / 1099511627776.0)
    }
    function mini_bar(pct, width,    filled, i, out) {
      if (pct < 0) pct = 0
      if (pct > 100) pct = 100
      filled = int((pct * width + 50) / 100)
      if (filled > width) filled = width
      out = ""
      for (i = 0; i < filled; i++) out = out "█"
      for (i = filled; i < width; i++) out = out "░"
      return out
    }
    function pad_cell(text, target,    cur, p, sp, i) {
      cur = dwidth(text)
      if (cur >= target) return text
      p = target - cur
      sp = ""
      for (i = 0; i < p; i++) sp = sp " "
      return text sp
    }
    BEGIN {
      if (narrow) {
        ncols = 3
        h[1] = "用户名"; h[2] = "状态"; h[3] = "已用/上限"
      } else {
        ncols = 6
        h[1] = "用户名"; h[2] = "状态"; h[3] = "已用 / 流量上限"; h[4] = "进度"; h[5] = "重置日"; h[6] = "到期日"
      }
      for (k = 1; k <= ncols; k++) maxw[k] = dwidth(h[k])
      total = 0
    }
    NF >= 6 {
      total++
      raw_name[total] = $1
      raw_st[total] = $2
      raw_used[total] = $3 + 0
      raw_qgb[total] = $4 + 0
      raw_reset[total] = $5
      raw_expire[total] = $6
    }
    END {
      if (page_size > 0 && total > page_size) {
        total_pages = int((total + page_size - 1) / page_size)
        if (page < 1) page = 1
        if (page > total_pages) page = total_pages
        start_i = (page - 1) * page_size + 1
        end_i = start_i + page_size - 1
        if (end_i > total) end_i = total
      } else {
        total_pages = 1
        page = 1
        start_i = 1
        end_i = total
      }

      shown = 0
      for (idx = start_i; idx <= end_i; idx++) {
        shown++
        name = raw_name[idx]
        st = raw_st[idx]
        used = raw_used[idx]
        qgb = raw_qgb[idx]

        if (st == "正常") st_col = c_g st c_nc
        else if (st == "超流量停用" || st == "已过期停用") st_col = c_r st c_nc
        else st_col = c_d st c_nc

        used_txt = fmt_bytes(used)
        if (qgb > 0) {
          usage_col = narrow ? (used_txt "/" qgb "G") : (used_txt " / " qgb "GB")
          pct = int((used * 100.0) / (qgb * 1073741824.0) + 0.5)
          if (pct < 0) pct = 0
          if (pct > 100) pct = 100
          b = mini_bar(pct, 8) " " pct "%"
          if (pct >= 100) bar_col = c_r b c_nc
          else if (pct >= 80) bar_col = c_y b c_nc
          else bar_col = c_g b c_nc
        } else {
          usage_col = narrow ? (used_txt "/不限") : (used_txt " / 不限")
          bar_col = "—"
        }

        cell[shown, 1] = name
        cell[shown, 2] = st_col
        cell[shown, 3] = usage_col
        if (!narrow) {
          cell[shown, 4] = bar_col
          cell[shown, 5] = raw_reset[idx]
          cell[shown, 6] = raw_expire[idx]
        }
        for (k = 1; k <= ncols; k++) {
          cw = dwidth(cell[shown, k])
          if (cw > maxw[k]) maxw[k] = cw
        }
      }

      gap = narrow ? 1 : 2
      total_w = 0
      for (k = 1; k <= ncols; k++) {
        colw[k] = maxw[k] + (k < ncols ? gap : 0)
        total_w += colw[k]
      }
      if (!narrow && total_w < 56) total_w = 56
      div = ""
      for (i = 0; i < total_w; i++) div = div "─"

      hdr = ""
      for (k = 1; k <= ncols; k++) hdr = hdr pad_cell(h[k], colw[k])
      printf "  %s%s%s\n", c_d, hdr, c_nc
      printf "  %s%s%s\n", c_d, div, c_nc

      for (r = 1; r <= shown; r++) {
        line = ""
        for (k = 1; k <= ncols; k++) line = line pad_cell(cell[r, k], colw[k])
        printf "  %s\n", line
      }
      printf "  %s%s%s\n\n", c_d, div, c_nc
      if (total_pages > 1) {
        printf "  %s第 %d / %d 页（共 %d 位用户，输入 n 下一页 / p 上一页）%s\n\n", c_d, page, total_pages, total, c_nc
      }
    }
  '
}

show_user_detail_card() {
  local db_json="$1" username="$2"
  local up down manual total qgb reset_day expire_at enabled reason
  IFS=$'\x01' read -r up down manual total qgb reset_day expire_at enabled reason < <(
    printf '%s\n' "$db_json" | jq -r --arg u "$username" '
      .users[$u] as $v
      | [
          (($v.used_up_bytes // 0) | tostring),
          (($v.used_down_bytes // 0) | tostring),
          (($v.manual_added_bytes // 0) | tostring),
          ((($v.used_up_bytes // 0) + ($v.used_down_bytes // 0) + ($v.manual_added_bytes // 0)) | tostring),
          (($v.quota_gb // 0) | tostring),
          (($v.reset_day // 0) | tostring),
          ($v.expire_at // "0"),
          (($v.enabled == true) | tostring),
          ($v.disabled_reason // "")
        ] | join("\u0001")
    '
  )
  local st_txt quota_txt
  if [ "$enabled" = "true" ]; then
    st_txt="${G}正常${NC}"
  elif [ "$reason" = "quota_exceeded" ] || [ "$reason" = "quota" ]; then
    st_txt="${R}超流量停用${NC}"
  elif [ "$reason" = "expired" ]; then
    st_txt="${R}已过期停用${NC}"
  else
    st_txt="${D}手动停用${NC}"
  fi
  if [ "${qgb:-0}" -gt 0 ] 2>/dev/null; then
    quota_txt="$(format_bytes_human "$total") / ${qgb} GB"
  else
    quota_txt="$(format_bytes_human "$total") / 不限"
  fi

  local col_reset col_expire col_up col_down col_manual col_total
  col_reset="$(pad_display_text "${D}重置日${NC} ${C}$(reset_day_text "$reset_day")${NC}" 20)"
  col_expire="${D}到期日${NC} ${C}$(expire_text "$expire_at")${NC}"
  col_up="$(pad_display_text "${D}上传${NC} ${C}$(format_bytes_human "$up")${NC}" 20)"
  col_down="$(pad_display_text "${D}下载${NC} ${C}$(format_bytes_human "$down")${NC}" 18)"
  col_manual="$(pad_display_text "${D}修正${NC} ${C}$(format_bytes_human "$manual")${NC}" 18)"
  col_total="${D}合计${NC} ${W}$(format_bytes_human "$total")${NC}"

  ui_kv_line "用户状态" "${W}${username}${NC}  ${st_txt}"
  ui_kv_line "流量上限" "${W}${quota_txt}${NC}"
  ui_kv_line "账期设置" "${col_reset}${col_expire}"
  ui_kv_line "流量明细" "${col_up}${col_down}${col_manual}${col_total}"
}

# 单用户摘要带（两条等宽冷灰细横线包住当前用户卡片，自动按内容最宽处算满横线）
show_user_summary_box() {
  local db_json="$1" username="$2" with_nodes="${3:-0}"
  local content line w max_w=56
  content="$(show_user_detail_card "$db_json" "$username")"
  if [ "$with_nodes" = "1" ]; then
    content="${content}"$'\n'"$(show_user_allowed_nodes "$db_json" "$username")"
  fi
  while IFS= read -r line; do
    w="$(text_display_width "$line")"
    w=$((w - 2))
    [ "$w" -gt "$max_w" ] && max_w="$w"
  done <<< "$content"
  ui_thin_hr "$max_w"
  printf '%s\n' "$content"
  ui_thin_hr "$max_w"
}

prompt_reset_day() {
  local outvar="$1" val
  while true; do
    ui_echo "  ${D}0 不重置 · 1-29 指定日期 · 32 月底${NC}"
    read -r -p "  请输入重置日: " val
    case "$val" in
      0|32) printf -v "$outvar" '%s' "$val"; return 0 ;;
      '') ui_echo "  ${Y}!${NC} 请输入 0、1-29 或 32。" ;;
      *)
        if [[ "$val" =~ ^[0-9]+$ ]] && [ "$val" -ge 1 ] && [ "$val" -le 29 ]; then
          printf -v "$outvar" '%s' "$val"
          return 0
        fi
        ui_echo "  ${Y}!${NC} 请输入 0、1-29 或 32。"
        ;;
    esac
  done
}

prompt_expire_date() {
  local outvar="$1" val norm today
  today="$(user_today_date 2>/dev/null || date +%F)"
  while true; do
    read -r -p "  请输入到期日（格式：YYYY-MM-DD，输入 0 表示永久，回车返回）: " val || return 1
    val="$(trim_ws "${val:-}")"
    if [ -z "$val" ]; then
      return 1
    fi
    if [ "$val" = "0" ]; then
      printf -v "$outvar" '%s' '0'
      return 0
    fi
    if norm="$(normalize_ymd_date "$val")"; then
      if [[ ! "$norm" > "$today" ]]; then
        ui_echo "  ${Y}!${NC} 到期日必须晚于今天（今天为 ${today}），输入 0 表示永久，请重新输入。"
        continue
      fi
      printf -v "$outvar" '%s' "$norm"
      return 0
    fi
    ui_echo "  ${Y}!${NC} 日期不合法（示例：2026-12-05，输入 0 表示永久，回车返回），请重新输入。"
  done
}

select_nodes_multi() {
  local json="$1" outvar="$2"
  local nodes=()
  # 节点按协议顺序排序
  mapfile -t nodes < <(list_all_node_keys "$json")
  if [ ${#nodes[@]} -eq 0 ]; then
    printf -v "$outvar" '%s' '[]'
    return 0
  fi
  ui_echo "  ${D}请选择可用节点（多个用 + 连接，0 清除全部，回车跳过）：${NC}"
  local i=1 node
  for node in "${nodes[@]}"; do
    ui_echo "  ${C}${i}.${NC} ${UI_TXT}${node}${NC}"
    i=$((i+1))
  done
  local ans part selected=()
  read -r -p "  请输入编号: " ans
  [ -z "${ans:-}" ] && { printf -v "$outvar" '%s' '__SKIP__'; return 0; }
  mapfile -t picks < <(parse_plus_selections "$ans")
  if [ ${#picks[@]} -eq 1 ] && [ "${picks[0]}" = "0" ]; then
    printf -v "$outvar" '%s' '[]'
    return 0
  fi
  for part in "${picks[@]}"; do
    if [[ "$part" =~ ^[0-9]+$ ]] && [ "$part" -ge 1 ] && [ "$part" -le "${#nodes[@]}" ]; then
      selected+=("${nodes[$((part-1))]}")
    fi
  done
  if [ ${#selected[@]} -gt 0 ]; then
    local picks_json
    picks_json="$(printf '%s\n' "${selected[@]}" | awk 'NF' | sort -u | jq -R . | jq -s '.')"
    printf -v "$outvar" '%s' "$picks_json"
  else
    printf -v "$outvar" '%s' '[]'
  fi
}

show_user_allowed_nodes() {
  local db_json="$1" username="$2"
  if echo "$db_json" | jq -e --arg u "$username" '.users[$u].allow_all_nodes == true' >/dev/null 2>&1; then
    ui_kv_line "允许节点" "${UI_TXT}全部节点${NC}"
    return 0
  fi

  local has_node=0 node
  while IFS= read -r node; do
    [ -n "$node" ] || continue
    if [ "$has_node" -eq 0 ]; then
      ui_kv_line "允许节点" "${UI_TXT}${node}${NC}"
    else
      printf '            %b%s%b\n' "$UI_TXT" "$node" "$NC"
    fi
    has_node=1
  done < <(echo "$db_json" | jq -r --arg u "$username" '.users[$u].nodes[]? // empty' | sort_node_keys_by_protocol)
  [ "$has_node" -eq 1 ] || ui_kv_line "允许节点" "${D}无${NC}"
}

user_add_menu() {
  local db_json json username quota reset_day expire_at ans nodes_json allow_all_json before_db
  db_json="$(user_db_load)"
  before_db="$db_json"
  json="$(config_load)"
  clear
  print_rect_title "新增用户" 56
  show_user_status_table "$db_json"
  read -r -p "  请输入用户名（回车返回）: " username
  [ -n "${username:-}" ] || return 0
  if ! is_valid_user_name "$username"; then
    warn "用户名仅允许字母、数字、点、下划线、短横线。"
    pause
    return 1
  fi
  [ "$username" = "admin" ] && { warn "admin 为系统默认用户，不能新增。"; pause; return 1; }
  if user_db_user_exists "$db_json" "$username"; then
    warn "用户已存在：$username"
    pause
    return 1
  fi
  ui_echo "  ${Y}折算成单向流量填入：双向 800G 填 400，单向 500G 填 500${NC}"
  read -r -p "  请输入流量上限（GB，输入 0 表示不限，回车返回）: " quota
  [ -n "${quota:-}" ] || return 0
  [[ "$quota" =~ ^[0-9]+$ ]] || { warn "输入无效，未作修改。"; pause; return 0; }
  prompt_reset_day reset_day
  prompt_expire_date expire_at || return 0

  # 分配节点（按协议顺序展示）
  allow_all_json='false'
  nodes_json='[]'
  ui_section "分配节点" >&2
  select_nodes_multi "$json" nodes_json
  if [ "$nodes_json" = "__SKIP__" ]; then
    nodes_json='[]'
    ui_echo "  已跳过分配节点，默认不分配节点。"
  fi

  local account_uid
  account_uid="$(random_url_safe_password 10)"
  db_json="$(echo "$db_json" | jq --arg u "$username" --arg uid "$account_uid" --argjson quota "$quota" --argjson reset "$reset_day" --arg expire "$expire_at" --argjson allow "$allow_all_json" --argjson nodes "$nodes_json" '
    .users[$u] = {
      uid: $uid,
      enabled: true,
      disabled_reason: null,
      quota_gb: $quota,
      used_up_bytes: 0,
      used_down_bytes: 0,
      manual_added_bytes: 0,
      last_live_up_bytes: 0,
      last_live_down_bytes: 0,
      last_reset_period: "",
      reset_day: $reset,
      expire_at: $expire,
      allow_all_nodes: $allow,
      nodes: $nodes
    }
  ')"
  if run_with_spinner "正在保存用户并应用配置..." _user_commit_quiet "$before_db" "$db_json"; then
    _LAST_USAGE_SYNC_TS="$(date +%s)"
    ok "用户 ${username} 已添加。"
  else
    pause
    return 1
  fi
  echo ""
  if ask_confirm_default_yes "是否立即导出用户 ${username} 的节点配置？[Y/n]: "; then
    export_configs "$username" || true
  fi
}

_user_commit_quiet() {
  _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_commit_edit "$@"
}

user_manage_permission_menu() {
  local db_json="$1" username="$2" json="$3"
  local cleaned_db_json
  cleaned_db_json="$(user_db_cleanup_missing_nodes "$db_json" "$json")" || cleaned_db_json="$db_json"
  db_json="$cleaned_db_json"
  local current_nodes_json
  local nodes=() node i raw picks=() invalid=0 sel idx selected_json new_db

  clear >&2
  print_rect_title "分配节点" 56 >&2
  show_user_summary_box "$db_json" "$username" 1 >&2
  ui_echo ""
  ui_echo "  ${D}说明：选择该用户可使用的节点，支持多选（用 + 连接，如 1+2）。${NC}"
  ui_echo ""

  # 节点列表按协议顺序排序
  mapfile -t nodes < <(list_all_node_keys "$json")
  ui_echo "  ${D}可选节点${NC}"
  ui_echo "  ${R}0.${NC} ${UI_TXT}清除全部节点${NC}"
  i=1
  for node in "${nodes[@]}"; do
    ui_echo "  ${C}${i}.${NC} ${UI_TXT}${node}${NC}"
    i=$((i+1))
  done
  ui_echo ""
  read -r -p "  请输入编号（多个用 + 连接，回车返回）: " raw
  [ -z "${raw:-}" ] && return 1
  mapfile -t picks < <(parse_plus_selections "$raw")
  [ ${#picks[@]} -eq 0 ] && return 1

  # 选择 0 = 清除全部
  if [ ${#picks[@]} -eq 1 ] && [ "${picks[0]}" = "0" ]; then
    new_db="$(echo "$db_json" | jq --arg u "$username" '.users[$u].allow_all_nodes = false | .users[$u].nodes = []')"
    echo "$new_db"
    return 0
  fi

  for sel in "${picks[@]}"; do
    if ! [[ "$sel" =~ ^[0-9]+$ ]]; then invalid=1; break; fi
    if [ "$sel" -lt 1 ] || [ "$sel" -gt ${#nodes[@]} ]; then invalid=1; break; fi
  done

  if [ $invalid -eq 1 ]; then
    ui_echo "  ${Y}!${NC} 输入无效，未作修改。"
    pause >&2
    return 1
  fi

  selected_json="$({
    for sel in "${picks[@]}"; do
      idx=$((sel-1))
      if [ $idx -ge 0 ] && [ $idx -lt ${#nodes[@]} ]; then
        echo "${nodes[$idx]}"
      fi
    done
  } | awk 'NF' | LC_ALL=C sort -u | jq -R . | jq -s '.')"

  new_db="$(echo "$db_json" | jq --arg u "$username" --argjson nodes "$selected_json" '.users[$u].allow_all_nodes = false | .users[$u].nodes = $nodes')"
  echo "$new_db"
}

user_manage_package_menu() {
  local db_json="$1" username="$2"
  local current_quota current_reset current_expire quota_in reset_in expire_in quota_val reset_val expire_val
  clear >&2
  print_rect_title "套餐设置" 56 >&2
  show_user_summary_box "$db_json" "$username" 0 >&2
  ui_echo ""
  ui_echo "  ${D}说明：依次调整流量上限、重置日和到期日，直接回车保留原值。${NC}"
  ui_echo ""

  IFS=$'\x01' read -r current_quota current_reset current_expire < <(
    echo "$db_json" | jq -r --arg u "$username" '
      [((.users[$u].quota_gb // 0) | tostring),
       ((.users[$u].reset_day // 0) | tostring),
       (.users[$u].expire_at // "0")] | join("\u0001")
    '
  )

  ui_echo "  当前流量上限：${C}${current_quota} GB${NC}"
  ui_echo "  ${Y}折算成单向流量填入：双向 800G 填 400，单向 500G 填 500${NC}"
  ui_echo "  ${D}单位为 GB，输入 0 表示不限，回车保持当前值${NC}"
  read -r -p "  请输入流量上限: " quota_in
  if [ -z "$quota_in" ]; then
    quota_val="$current_quota"
  elif [[ "$quota_in" =~ ^[0-9]+$ ]]; then
    quota_val="$quota_in"
  else
    user_package_invalid_return; pause >&2; return 1
  fi

  ui_echo ""
  ui_echo "  当前重置日：${C}$(reset_day_text "$current_reset")${NC}"
  ui_echo "  ${D}0 不重置 · 1-29 指定日期 · 32 月底 · 回车保持当前值${NC}"
  read -r -p "  请输入重置日: " reset_in
  if [ -z "$reset_in" ]; then
    reset_val="$current_reset"
  elif [ "$reset_in" = "0" ] || [ "$reset_in" = "32" ]; then
    reset_val="$reset_in"
  elif [[ "$reset_in" =~ ^[0-9]+$ ]] && [ "$reset_in" -ge 1 ] && [ "$reset_in" -le 29 ]; then
    reset_val="$reset_in"
  else
    user_package_invalid_return; pause >&2; return 1
  fi

  ui_echo ""
  ui_echo "  当前到期日：${C}$(expire_text "$current_expire")${NC}"
  ui_echo "  ${D}格式 YYYY-MM-DD，输入 0 表示永久，回车保持当前值${NC}"
  local expire_norm
  while true; do
    read -r -p "  请输入到期日: " expire_in || return 1
    expire_in="$(trim_ws "${expire_in:-}")"
    if [ -z "$expire_in" ]; then
      expire_val="$current_expire"
      break
    elif [ "$expire_in" = "0" ]; then
      expire_val="0"
      break
    elif expire_norm="$(normalize_ymd_date "$expire_in")"; then
      expire_val="$expire_norm"
      break
    else
      ui_echo "  ${Y}!${NC} 日期不合法（示例：2026-12-05，输入 0 表示永久，回车保持当前值），请重新输入。"
    fi
  done

  if [ "$quota_val" = "$current_quota" ] && [ "$reset_val" = "$current_reset" ] && [ "$expire_val" = "$current_expire" ]; then
    ui_echo "  ${C}•${NC} 未检测到改动，按任意键返回。"
    pause >&2
    return 1
  fi

  local next_db
  next_db="$(echo "$db_json" | jq --arg u "$username" --argjson quota "$quota_val" --argjson reset "$reset_val" --arg exp "$expire_val" '
    (.users[$u].reset_day // 0) as $old_reset
    | .users[$u].quota_gb = $quota
    | .users[$u].reset_day = $reset
    | .users[$u].expire_at = $exp
    | if ($old_reset != $reset) then .users[$u].last_reset_period = "" else . end
  ')" || return 1
  user_db_reconcile_user_status "$next_db" "$username"
}

user_add_usage_menu() {
  local db_json="$1" username="$2" raw bytes next_db
  clear >&2
  print_rect_title "修正流量" 56 >&2
  show_user_summary_box "$db_json" "$username" 0 >&2
  ui_echo ""
  ui_echo "  ${D}说明：流量统计有偏差时可手动增减，支持正负数（如 +5GB 或 -100MB）。${NC}"
  ui_echo ""
  read -r -p "  请输入修正流量（带单位 MB/GB/TB，回车返回）: " raw
  [ -n "${raw:-}" ] || return 1
  bytes="$(parse_traffic_to_bytes "$raw")" || {
    warn "输入无效，未作修改。"
    pause >&2
    return 1
  }
  next_db="$(echo "$db_json" | jq --arg u "$username" --argjson add "$bytes" '
    .users[$u].manual_added_bytes = ((.users[$u].manual_added_bytes // 0) + $add)
    # 防止总用量变成负数：确保 used_up + used_down + manual_added >= 0
    | ((.users[$u].used_up_bytes // 0) + (.users[$u].used_down_bytes // 0) + .users[$u].manual_added_bytes) as $total
    | if $total < 0 then
        .users[$u].manual_added_bytes = (.users[$u].manual_added_bytes - $total)
      else . end
  ')" || return 1
  user_db_reconcile_user_status "$next_db" "$username"
}

user_reset_usage_menu() {
  local db_json="$1" username="$2" next_db
  clear >&2
  print_rect_title "清零流量" 56 >&2
  show_user_summary_box "$db_json" "$username" 0 >&2
  ui_echo ""
  ui_echo "  ${D}说明：将已用流量归零，不影响流量上限与到期日。${NC}"
  ui_echo ""
  local ans
  ask_confirm_yes "  输入 yes 确认清零该用户流量（回车取消）: " || return 1
  next_db="$(echo "$db_json" | jq --arg u "$username" '
    .users[$u].used_up_bytes = 0
    | .users[$u].used_down_bytes = 0
    | .users[$u].manual_added_bytes = 0
  ')" || return 1
  user_db_reconcile_user_status "$next_db" "$username"
}

user_date_add_months() {
  local base_date="$1" months="$2"
  awk -v base="$base_date" -v add="$months" '
    function leap(y) { return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) }
    function dim(y, m) {
      if (m == 2) return leap(y) ? 29 : 28
      if (m == 4 || m == 6 || m == 9 || m == 11) return 30
      return 31
    }
    BEGIN {
      split(base, a, "-")
      y = a[1] + 0; m = a[2] + 0; d = a[3] + 0; add += 0
      if (y < 1 || m < 1 || m > 12 || d < 1 || d > dim(y, m) || add < 1) exit 1
      is_eom = (d == dim(y, m))
      total = y * 12 + (m - 1) + add
      ty = int(total / 12)
      tm = (total % 12) + 1
      td = is_eom ? dim(ty, tm) : d
      if (td > dim(ty, tm)) td = dim(ty, tm)
      printf "%04d-%02d-%02d\n", ty, tm, td
    }
  '
}

user_expire_is_past() {
  local today="$1" expire_at="$2"
  [ "$expire_at" != "0" ] && { [[ "$today" > "$expire_at" ]] || [[ "$today" == "$expire_at" ]]; }
}

user_renew_menu() {
  local db_json="$1" username="$2"
  local current_expire today base_date expired=0 choice months custom_months new_expire

  clear >&2
  print_rect_title "一键续期" 56 >&2
  show_user_summary_box "$db_json" "$username" 0 >&2
  ui_echo ""
  ui_echo "  ${D}说明：未过期按原到期日顺延；已过期按今天起算并自动清零流量。${NC}"
  ui_echo ""

  current_expire="$(echo "$db_json" | jq -r --arg u "$username" '.users[$u].expire_at // "0"')"
  if [ "$current_expire" = "0" ]; then
    warn "永久用户无需续期。"
    pause >&2
    return 1
  fi

  today="$(user_today_date)"
  if user_expire_is_past "$today" "$current_expire"; then
    expired=1
    base_date="$today"
    warn "用户已过期：按今天起算续期，并自动清零流量。"
  else
    base_date="$current_expire"
  fi

  ui_echo "  当前到期日：${C}$(expire_text "$current_expire")${NC}    续期起点：${W}${base_date}${NC}"
  ui_echo ""
  ui_echo "  ${C}1.${NC} ${UI_TXT}续期一个月${NC}"
  ui_echo "  ${C}2.${NC} ${UI_TXT}续期一个季度${NC}"
  ui_echo "  ${C}3.${NC} ${UI_TXT}自定义续期月数${NC}"
  ui_echo "  ${D}0. 返回${NC}"
  ui_echo ""
  read -r -p "  请选择操作（回车返回）: " choice
  case "${choice:-}" in
    1) months=1 ;;
    2) months=3 ;;
    3)
      read -r -p "  填写需要续期的月数（回车返回）: " custom_months
      [ -n "${custom_months:-}" ] || return 1
      if ! [[ "$custom_months" =~ ^[0-9]+$ ]] || [ "$custom_months" -lt 1 ]; then
        user_package_invalid_return
        pause >&2
        return 1
      fi
      months="$custom_months"
      ;;
    0|q|Q|"") return 1 ;;
    *)
      user_package_invalid_return
      pause >&2
      return 1
      ;;
  esac

  new_expire="$(user_date_add_months "$base_date" "$months")" || {
    err "续期日期计算失败，未作修改。"
    pause >&2
    return 1
  }
  param_echo "续期后到期日" "$new_expire"
  ask_confirm_yn "确认续期？[y/N]: " || return 1

  local next_db was_manual=0
  if echo "$db_json" | jq -e --arg u "$username" '(.users[$u].enabled != true) and ((.users[$u].disabled_reason // "") == "manual")' >/dev/null 2>&1; then
    was_manual=1
  fi
  next_db="$(echo "$db_json" | jq --arg u "$username" --arg exp "$new_expire" --argjson expired "$expired" '
    .users[$u].expire_at = $exp
    | if $expired == 1 then
        .users[$u].used_up_bytes = 0
        | .users[$u].used_down_bytes = 0
        | .users[$u].manual_added_bytes = 0
        | .users[$u].last_reset_period = ""
      else . end
  ')" || return 1
  if [ "$was_manual" -eq 1 ]; then
    ui_flash_warn "续期已完成；该用户此前为手动停用，如需恢复请手动启用。"
  fi
  user_db_reconcile_user_status "$next_db" "$username" "$today"
}

user_manage_single() {
  local username="$1"
  local db_json json act new_db mode is_admin=0
  [ "$username" = "admin" ] && is_admin=1
  while true; do
    sync_user_usage_counters_cached 10 >/dev/null 2>&1 || true
    db_json="$(user_db_load)"
    clear
    print_rect_title "管理用户" 56
    show_user_summary_box "$db_json" "$username" 1
    echo ""
    local toggle_txt
    if user_db_user_is_enabled "$db_json" "$username"; then
      toggle_txt="停用用户"
    else
      toggle_txt="启用用户"
    fi
    echo -e "  ${C}1.${NC} ${UI_TXT}${toggle_txt}${NC}"
    [ $is_admin -eq 0 ] && echo -e "  ${C}2.${NC} ${UI_TXT}分配节点${NC}"
    echo -e "  ${C}3.${NC} ${UI_TXT}套餐设置${NC}"
    echo -e "  ${C}4.${NC} ${UI_TXT}清零流量${NC}"
    echo -e "  ${C}5.${NC} ${UI_TXT}修正流量${NC}"
    echo -e "  ${C}6.${NC} ${UI_TXT}一键续期${NC}"
    echo -e "  ${C}7.${NC} ${UI_TXT}导出配置${NC}"
    echo -e "  ${C}8.${NC} ${UI_TXT}重置订阅${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    read -r -p "  请选择操作（回车返回）: " act
    case "${act:-}" in
      1)
        if user_db_user_is_enabled "$db_json" "$username"; then
          ask_confirm_yn "  确认停用用户 ${username}？[y/N]: " || continue
          new_db="$(printf '%s\n' "$db_json" | jq --arg u "$username" '.users[$u].enabled = false | .users[$u].disabled_reason = "manual"')"
          if run_with_spinner "正在停用用户并应用配置..." _user_commit_quiet "$db_json" "$new_db" edit "$username"; then
            _LAST_USAGE_SYNC_TS="$(date +%s)"
            ui_flash_ok "已停用用户 ${username}。"
          else
            pause
          fi
        else
          local _chk_today _chk_exp _chk_qgb _chk_used
          _chk_today="$(user_today_date)"
          IFS=$'\x01' read -r _chk_exp _chk_qgb _chk_used < <(
            printf '%s\n' "$db_json" | jq -r --arg u "$username" '
              .users[$u] as $v
              | [($v.expire_at // "0"), (($v.quota_gb // 0) | tostring), (((($v.used_up_bytes // 0) + ($v.used_down_bytes // 0) + ($v.manual_added_bytes // 0))) | tostring)] | join("\u0001")
            '
          )
          if [ "$_chk_exp" != "0" ] && [[ ! "$_chk_exp" > "$_chk_today" ]]; then
            ui_flash_warn "无法启用：该用户已过期（${_chk_exp}），请先续期或修改到期日。"
          elif [ "${_chk_qgb:-0}" -gt 0 ] && [ "${_chk_used:-0}" -ge $((_chk_qgb * 1073741824)) ]; then
            ui_flash_warn "无法启用：该用户已超流量，请先清零流量或调大流量上限。"
          else
            ask_confirm_yn "  确认启用用户 ${username}？[y/N]: " || continue
            new_db="$(printf '%s\n' "$db_json" | jq --arg u "$username" '.users[$u].enabled = true | .users[$u].disabled_reason = null')"
            if run_with_spinner "正在启用用户并应用配置..." _user_commit_quiet "$db_json" "$new_db" edit "$username"; then
              _LAST_USAGE_SYNC_TS="$(date +%s)"
              ui_flash_ok "已启用用户 ${username}。"
            else
              pause
            fi
          fi
        fi
        ;;
      2)
        if [ $is_admin -eq 1 ]; then
          warn "无效输入：$act"; sleep 1
        else
          json="$(config_load)"
          new_db="$(user_manage_permission_menu "$db_json" "$username" "$json")" || new_db=""
          if json_is_object "$new_db"; then
            if run_with_spinner "正在应用节点分配..." _user_commit_quiet "$db_json" "$new_db" edit "$username"; then
              _LAST_USAGE_SYNC_TS="$(date +%s)"
              ui_flash_ok "节点分配已更新。"
            else
              pause
            fi
          fi
        fi
        ;;
      3)
        new_db="$(user_manage_package_menu "$db_json" "$username")" || new_db=""
        if json_is_object "$new_db"; then
          if run_with_spinner "正在保存套餐设置..." _user_commit_quiet "$db_json" "$new_db" edit "$username"; then
            _LAST_USAGE_SYNC_TS="$(date +%s)"
            ui_flash_ok "套餐设置已保存。"
          else
            pause
          fi
        fi
        ;;
      4)
        new_db="$(user_reset_usage_menu "$db_json" "$username")" || new_db=""
        if json_is_object "$new_db"; then
          if run_with_spinner "正在清零流量..." _user_commit_quiet "$db_json" "$new_db" reset "$username"; then
            _LAST_USAGE_SYNC_TS="$(date +%s)"
            ui_flash_ok "已清零流量。"
          else
            pause
          fi
        fi
        ;;
      5)
        new_db="$(user_add_usage_menu "$db_json" "$username")" || new_db=""
        if json_is_object "$new_db"; then
          if run_with_spinner "正在保存流量修正..." _user_commit_quiet "$db_json" "$new_db" add "$username"; then
            _LAST_USAGE_SYNC_TS="$(date +%s)"
            ui_flash_ok "流量修正已保存。"
          else
            pause
          fi
        fi
        ;;
      6)
        mode=edit
        if user_expire_is_past "$(user_today_date)" "$(printf '%s\n' "$db_json" | jq -r --arg u "$username" '.users[$u].expire_at // "0"')"; then mode=reset; fi
        new_db="$(user_renew_menu "$db_json" "$username")" || new_db=""
        if json_is_object "$new_db"; then
          if run_with_spinner "正在应用续期..." _user_commit_quiet "$db_json" "$new_db" "$mode" "$username"; then
            _LAST_USAGE_SYNC_TS="$(date +%s)"
            [ -n "${_UI_FLASH_MSG:-}" ] || ui_flash_ok "续期已完成。"
          else
            pause
          fi
        fi
        ;;
      7)
        export_configs "$username" || true
        ;;
      8)
        ask_confirm_yn "  重置后旧订阅链接立即失效，确认重置 ${username} 的订阅？[y/N]: " || continue
        if run_with_spinner "正在重置订阅链接..." sub_reset_token "$username"; then
          ui_flash_ok "订阅链接已重置，旧链接已失效，新链接可在「导出配置」中查看。"
        else
          pause
        fi
        ;;
      0|q|Q|"") return 0 ;;
      *) warn "无效输入：$act"; sleep 1 ;;
    esac
  done
}

user_select_and_manage_menu() {
  local db_json usernames=() ans idx username
  db_json="$(user_db_load)"
  clear
  print_rect_title "管理用户" 56
  show_user_status_table "$db_json"
  mapfile -t usernames < <(user_db_all_users "$db_json")
  local i=1
  for username in "${usernames[@]}"; do
    echo -e "  ${C}${i}.${NC} ${UI_TXT}${username}${NC}"
    i=$((i+1))
  done
  echo ""
  read -r -p "  请选择用户（回车返回）: " ans
  [ -z "${ans:-}" ] && return 0
  if ! [[ "$ans" =~ ^[0-9]+$ ]] || [ "$ans" -lt 1 ] || [ "$ans" -gt "${#usernames[@]}" ]; then
    warn "无效输入：$ans"
    pause
    return 1
  fi
  idx=$((ans-1))
  user_manage_single "${usernames[$idx]}"
}

user_delete_menu() {
  local db_json usernames=() ans new_db picks=() part idx username
  db_json="$(user_db_load)"
  clear
  print_rect_title "删除用户" 56
  show_user_status_table "$db_json"
  mapfile -t usernames < <(echo "$db_json" | jq -r '.users | keys[] | select(. != "admin")')
  if [ ${#usernames[@]} -eq 0 ]; then
    warn "当前没有可删除的普通用户。"
    pause
    return 0
  fi
  local i=1
  for username in "${usernames[@]}"; do
    echo -e "  ${C}${i}.${NC} ${UI_TXT}${username}${NC}"
    i=$((i+1))
  done
  echo ""
  read -r -p "  请选择要删除的用户（支持 1+2+3，回车返回）: " ans
  [ -z "${ans:-}" ] && return 0
  mapfile -t picks < <(parse_plus_selections "$ans")
  [ ${#picks[@]} -eq 0 ] && { warn "未选择任何用户。"; pause; return 1; }

  local names_to_delete=()
  for part in "${picks[@]}"; do
    if ! [[ "$part" =~ ^[0-9]+$ ]] || [ "$part" -lt 1 ] || [ "$part" -gt "${#usernames[@]}" ]; then
      err "编号超出范围：$part"
      pause
      return 1
    fi
    names_to_delete+=("${usernames[$((part-1))]}")
  done

  echo ""
  echo -e "  ${Y}即将删除以下用户：${NC}"
  for username in "${names_to_delete[@]}"; do
    echo -e "    - ${W}${username}${NC}"
  done
  echo ""
  ask_confirm_yes "输入 yes 确认彻底删除（回车取消）: " || return 0

  new_db="$db_json"
  for username in "${names_to_delete[@]}"; do
    new_db="$(echo "$new_db" | jq --arg u "$username" 'del(.users[$u])')" || return 1
  done
  if run_with_spinner "正在删除用户并应用配置..." _user_commit_quiet "$db_json" "$new_db"; then
    _LAST_USAGE_SYNC_TS="$(date +%s)"
    ui_flash_ok "已删除用户：${names_to_delete[*]}"
  else
    pause
  fi
}

user_manager_menu() {
  if ! user_db_exists; then
    init_manager_env || { pause; return 0; }
    ensure_user_manager_ready || {
      pause
      return 0
    }
  fi
  local page=1 page_size=20 total_users=0 total_pages=1
  while true; do
    sync_user_usage_counters_cached 10 >/dev/null 2>&1 || true
    local db_json
    db_json="$(user_db_load)"
    total_users="$(printf '%s\n' "$db_json" | jq -r '.users | length' 2>/dev/null || echo 0)"
    total_pages=$(( (total_users + page_size - 1) / page_size ))
    [ "$total_pages" -lt 1 ] && total_pages=1
    [ "$page" -gt "$total_pages" ] && page="$total_pages"
    [ "$page" -lt 1 ] && page=1
    clear
    print_rect_title "用户管理" 56
    show_user_status_table "$db_json" "$page" "$page_size"
    echo -e "  ${C}1.${NC} ${UI_TXT}新增用户${NC}"
    echo -e "  ${C}2.${NC} ${UI_TXT}管理用户${NC}"
    echo -e "  ${R}3.${NC} ${UI_TXT}删除用户${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    read -r -p "  请选择操作（回车返回）: " act
    case "${act:-}" in
      1) user_add_menu || true ;;
      2) user_select_and_manage_menu || true ;;
      3) user_delete_menu || true ;;
      n|N)
        if [ "$total_pages" -gt 1 ] && [ "$page" -lt "$total_pages" ]; then
          page=$((page + 1))
        fi
        ;;
      p|P)
        if [ "$total_pages" -gt 1 ] && [ "$page" -gt 1 ]; then
          page=$((page - 1))
        fi
        ;;
      0|q|Q|"") return 0 ;;
      *) warn "无效输入：$act"; sleep 1 ;;
    esac
  done
}
