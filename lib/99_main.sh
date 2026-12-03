#!/usr/bin/env bash
# ============================================================
# 模块: 99_main.sh
# 职责: 主菜单 + CLI 入口路由
# 依赖: 所有其它模块
# ============================================================

main_menu() {
  ensure_local_script_entrypoint_once

  # 首次运行冷启动引导：仅在未安装内核且本地无保留配置/用户数据时弹出，避免“仅卸载程序保留数据”后误导新装
  if [ -t 0 ] && [ -t 1 ] && { ! singbox_command_exists || ! is_script_managed_environment; } \
     && [ ! -s "$CONFIG_FILE" ] && [ ! -s "$USER_DB_FILE" ]; then
    while true; do
      clear
      print_rect_title "欢迎使用 Sing-box 管理面板  v${SCRIPT_VERSION}"
      echo ""
      echo -e "  ${Y}检测到本机尚未安装 sing-box 内核${NC}"
      echo -e "  ${D}安装完成后将自动引导你添加第一个节点${NC}"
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
    print_rect_title "Sing-box 管理面板  v${SCRIPT_VERSION}"
    singbox_dashboard_summary
    ui_hr

    # 计算状态角标
    local user_badge="" install_badge="" service_badge=""
    if [ -s "$USER_DB_FILE" ] && has_cmd jq; then
      local disabled_cnt
      disabled_cnt="$(jq -r '[.users // {} | .[] | select(.enabled != true)] | length' "$USER_DB_FILE" 2>/dev/null || echo 0)"
      [ "${disabled_cnt:-0}" -gt 0 ] && user_badge=" ${Y}(! ${disabled_cnt}人已停用)${NC}"
    fi
    if [ -s "$UPSTREAM_TAG_CACHE_FILE" ] && has_cmd jq; then
      local cached_ver installed_ver
      cached_ver="$(get_cached_upstream_version 2>/dev/null || true)"
      installed_ver="$(get_installed_version 2>/dev/null || true)"
      if [ -n "$cached_ver" ] && [ -n "$installed_ver" ] && version_ge "$cached_ver" "$installed_ver" && [ "$cached_ver" != "$installed_ver" ]; then
        install_badge=" ${Y}(↑ v${cached_ver})${NC}"
      fi
    fi
    if ! singbox_service_active 2>/dev/null; then
      service_badge=" ${Y}(! 服务未运行)${NC}"
    fi

    ui_section "核心功能"
    echo -e "    ${C}1.${NC} 节点管理       ${D}安装 / 查看 / 删除协议节点${NC}"
    echo -e "    ${C}2.${NC} 中转管理       ${D}全流量转发 / 按网站分流中转${NC}"
    echo -e "    ${C}3.${NC} 用户管理       ${D}多用户管理 / 套餐限额 / 流量统计${NC}${user_badge}"
    echo -e "    ${C}4.${NC} 导出配置       ${D}通用链接 / Clash / QX / 二维码${NC}"

    ui_section "系统维护"
    echo -e "    ${C}5.${NC} 安装与卸载     ${D}安装内核 / 检查更新 / 一键卸载${NC}${install_badge}"
    echo -e "    ${C}6.${NC} 系统工具       ${D}重启服务 / 实时日志 / 配置管理${NC}${service_badge}"

    ui_section "扩展功能（可选）"
    echo -e "    ${C}7.${NC} WARP 分流      ${D}内置 Cloudflare WARP 指定网站分流${NC}"
    echo -e "    ${C}8.${NC} Telegram Bot   ${D}查流量 / 到期提醒 / 远程管理${NC}"
    echo ""
    echo -e "    ${D}0. 退出${NC}"
    ui_hr
    read -r -p "请选择操作: " opt
    case "${opt:-}" in
      1) protocol_manager || true ;;
      2) manage_relay_nodes || true ;;
      3) user_manager_menu || true ;;
      4) export_configs || true ;;
      5) install_and_uninstall_menu || true ;;
      6) system_tools_menu || true ;;
      7) warp_manager_menu || true ;;
      8) telegram_bot_manager_menu || true ;;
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

main_menu
