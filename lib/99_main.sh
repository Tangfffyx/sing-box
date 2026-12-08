#!/usr/bin/env bash
# ============================================================
# 模块: 99_main.sh
# 职责: 主菜单 + CLI 入口路由
# 依赖: 所有其它模块
# ============================================================

main_menu() {
  ensure_local_script_entrypoint_once

  # 首次运行冷启动引导：仅在未安装 sing-box 且本地无保留配置/用户数据时弹出，避免“仅卸载程序保留数据”后误导新装
  if [ -t 0 ] && [ -t 1 ] && { ! singbox_command_exists || ! is_script_managed_environment; } \
     && [ ! -s "$CONFIG_FILE" ] && [ ! -s "$USER_DB_FILE" ]; then
    while true; do
      clear
      print_rect_title "SING-BOX 管理脚本 v${SCRIPT_VERSION}" 56
      echo -e "  ${Y}检测到本机尚未安装 sing-box${NC}"
      echo ""
      local choice
      read -r -p "  直接按回车立即安装（输入 m 进入完整菜单，q 退出）: " choice || exit 0
      choice="$(trim_ws "${choice:-}")"
      case "$choice" in
        q|Q) exit 0 ;;
        m|M) break ;;
        "")
          install_or_update_singbox || true
          break
          ;;
        *)
          warn "输入无效：${choice}。请直接按回车安装，或输入 m 进入菜单 / q 退出。"
          sleep 1
          ;;
      esac
    done
  fi

  while true; do
    clear
    print_rect_title "SING-BOX 管理脚本 v${SCRIPT_VERSION}" 56
    ui_thin_hr 56
    singbox_dashboard_summary
    ui_thin_hr 56

    # 计算状态角标
    local user_badge="" install_badge=""
    if [ -s "$USER_DB_FILE" ] && has_cmd jq; then
      local disabled_cnt
      disabled_cnt="$(jq -r '[.users // {} | .[] | select(.enabled != true)] | length' "$USER_DB_FILE" 2>/dev/null || echo 0)"
      [ "${disabled_cnt:-0}" -gt 0 ] && user_badge="   ${Y}! ${disabled_cnt}停用${NC}"
    fi
    if [ -s "$UPSTREAM_TAG_CACHE_FILE" ] && has_cmd jq; then
      local cached_ver installed_ver
      cached_ver="$(get_cached_upstream_version 2>/dev/null || true)"
      installed_ver="$(get_installed_version 2>/dev/null || true)"
      if [ -n "$cached_ver" ] && [ -n "$installed_ver" ] && version_ge "$cached_ver" "$installed_ver" && [ "$cached_ver" != "$installed_ver" ]; then
        install_badge="   ${Y}↑ v${cached_ver}${NC}"
      fi
    fi

    local install_label="安装与卸载"
    if singbox_command_exists; then
      install_label="更新与卸载"
    fi

    echo ""
    echo -e "  ${C}1.${NC} ${UI_TXT}${install_label}${NC}${install_badge}"
    echo -e "  ${C}2.${NC} ${UI_TXT}节点管理${NC}"
    echo -e "  ${C}3.${NC} ${UI_TXT}中转管理${NC}"
    echo -e "  ${C}4.${NC} ${UI_TXT}导出配置${NC}"
    echo -e "  ${C}5.${NC} ${UI_TXT}用户管理${NC}${user_badge}"
    echo -e "  ${C}6.${NC} ${UI_TXT}WARP 分流${NC}"
    echo -e "  ${C}7.${NC} ${UI_TXT}Telegram Bot${NC}"
    echo -e "  ${C}8.${NC} ${UI_TXT}系统工具${NC}"
    echo ""
    echo -e "  ${D}0. 退出${NC}"
    echo ""
    read -r -p "  请选择操作: " opt
    case "${opt:-}" in
      1) install_and_uninstall_menu || true ;;
      2) protocol_manager || true ;;
      3) manage_relay_nodes || true ;;
      4) export_configs || true ;;
      5) user_manager_menu || true ;;
      6) warp_manager_menu || true ;;
      7) telegram_bot_manager_menu || true ;;
      8) system_tools_menu || true ;;
      0|q|Q) exit 0 ;;
      "") continue ;;
      *) warn "无效输入：$opt"; sleep 1 ;;
    esac
  done
}

# ====================================================
# CLI 入口路由
# ====================================================
if [[ "${1:-}" == "--periodic-sync" ]]; then
  periodic_sync_run
  exit 0
fi

if [[ "${1:-}" == "--daily-maintenance" ]]; then
  daily_maintenance_run
  exit 0
fi

# 6.0.8 及以前的 4 个老入口已合并到上面两个 runner。
# 保留为静默墓志铭，避免老 cron 跑过来掉进 main_menu 死循环 / 刷邮箱。
# is_install_complete 探针会在用户进 1.安装/更新 时引导清理这些老 cron。
if [[ "${1:-}" == "--user-watch" ]] || [[ "${1:-}" == "--maintain-logs" ]] || \
   [[ "${1:-}" == "--tg-agent-sync" ]] || [[ "${1:-}" == "--refresh-upstream" ]]; then
  exit 0
fi

# 开机恢复 Hysteria2 端口跳跃规则（systemd 服务 / @reboot cron 调用，无交互）。
if [[ "${1:-}" == "--restore-hy2-hops" ]]; then
  hy2_hop_restore_all
  exit $?
fi

# 更新脚本后同步刷新主控机内嵌 Python 机器人（仅主控机运行中时生效，无交互）。
if [[ "${1:-}" == "--refresh-tg-center" ]]; then
  if [ -s "$TG_CONFIG_FILE" ] && has_cmd jq \
     && jq -e '.enabled == true and .role == "center"' "$TG_CONFIG_FILE" >/dev/null 2>&1; then
    tg_install_center_service
    exit $?
  fi
  exit 0
fi

# 更新脚本后同步刷新订阅服务程序（仅已开启时生效，无交互）。
if [[ "${1:-}" == "--refresh-subscription" ]]; then
  if sub_service_installed; then
    sub_install_service
    exit $?
  fi
  exit 0
fi

main_menu
