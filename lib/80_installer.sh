#!/usr/bin/env bash
# ============================================================
# 模块: 80_installer.sh
# 职责: sing-box 安装/更新/卸载、systemd 服务、cron、系统工具
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh, 50_v2ray_api.sh
# ============================================================

# ---------- 依赖安装 ----------

_install_core_deps_quiet() {
  local _PKG_INSTALL_QUIET=1
  local -a pkgs=(curl jq openssl tar) missing=()
  case "$PKG_MANAGER" in
    apt) pkgs+=(ca-certificates gnupg gzip util-linux) ;;
    apk) pkgs+=(ca-certificates gcompat flock) ;;
  esac
  local pkg
  for pkg in "${pkgs[@]}"; do
    pkg_installed "$pkg" || missing+=("$pkg")
  done
  [ ${#missing[@]} -eq 0 ] && return 0

  pkg_update_once
  case "$PKG_MANAGER" in
    apt)
      if apt-get install -y "${missing[@]}" >/dev/null 2>&1; then
        return 0
      fi
      ;;
    apk)
      if apk add -q "${missing[@]}" >/dev/null 2>&1; then
        return 0
      fi
      ;;
  esac
  # 批量安装失败时回退逐个安装，精准定位缺失包
  for pkg in "${missing[@]}"; do
    if ! install_pkg "$pkg"; then
      err "必备依赖安装失败：${pkg}（请检查网络或软件源后重试）"
      return 1
    fi
  done
  return 0
}

ensure_deps_for_installer() {
  require_root
  [ "$PKG_MANAGER" = "unknown" ] && { err "不支持的系统（仅支持 Debian/Ubuntu 和 Alpine）。"; exit 1; }
  run_with_spinner "正在检查并安装系统依赖..." _install_core_deps_quiet
}

version_ge() {
  # version_ge A B → true if A >= B
  local a="${1#v}" b="${2#v}"
  if sort -V </dev/null >/dev/null 2>&1; then
    [ "$(printf '%s\n%s\n' "$a" "$b" | sort -V | head -n1)" = "$b" ]
    return $?
  fi
  awk -v a="$a" -v b="$b" '
    function clean(v) { sub(/[-+].*/, "", v); return v }
    BEGIN {
      split(clean(a), av, ".")
      split(clean(b), bv, ".")
      for (i = 1; i <= 4; i++) {
        ai = av[i] + 0
        bi = bv[i] + 0
        if (ai > bi) exit 0
        if (ai < bi) exit 1
      }
      exit 0
    }
  '
}

# ---------- 版本管理 ----------

get_release_latest_tag() {
  local repo="${SINGBOX_RELEASE_REPO:-Tangfffyx/sing-box}"
  curl -fsSL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/${repo}/releases/latest" 2>/dev/null | jq -r '.tag_name // empty'
}

normalize_release_tag() {
  local v="${1:-}"
  v="${v#v}"
  echo "$v"
}

# 远端版本缓存：菜单摘要只读这个文件，永不发起网络请求，避免阻塞交互。
# 写入由后台 cron 和安装/更新流程负责。
refresh_upstream_tag_cache() {
  local tag="${1:-}"
  if [ -z "$tag" ]; then
    tag="$(get_release_latest_tag)"
  fi
  [ -n "$tag" ] || return 1
  mkdir -p "$(dirname "$UPSTREAM_TAG_CACHE_FILE")" >/dev/null 2>&1 || true
  local now tmp
  now="$(date +%s)"
  tmp="${UPSTREAM_TAG_CACHE_FILE}.tmp.$$"
  if jq -nc --arg tag "$tag" --argjson now "$now" '{tag:$tag, fetched_at:$now}' > "$tmp" 2>/dev/null; then
    mv -f "$tmp" "$UPSTREAM_TAG_CACHE_FILE" || { rm -f "$tmp"; return 1; }
    return 0
  fi
  rm -f "$tmp" >/dev/null 2>&1 || true
  return 1
}

# 距上次检查不足 24 小时直接跳过，避免高频请求触发 GitHub 限流
refresh_upstream_tag_cache_if_stale() {
  if [ -s "$UPSTREAM_TAG_CACHE_FILE" ] && has_cmd jq; then
    local now fetched age interval
    now="$(date +%s)"
    fetched="$(jq -r '.fetched_at // 0' "$UPSTREAM_TAG_CACHE_FILE" 2>/dev/null || echo 0)"
    [[ "$fetched" =~ ^[0-9]+$ ]] || fetched=0
    age=$((now - fetched))
    interval="${UPSTREAM_TAG_REFRESH_INTERVAL_SECS:-86400}"
    if [ "$fetched" -gt 0 ] && [ "$age" -ge 0 ] && [ "$age" -lt "$interval" ]; then
      return 0
    fi
  fi
  refresh_upstream_tag_cache
}

# 读缓存中的 upstream 版本号（已 strip "v" 前缀）。
# 缓存不存在或过期返回空字符串，调用方据此显示"未知"。
get_cached_upstream_version() {
  [ -s "$UPSTREAM_TAG_CACHE_FILE" ] || return 0
  local now fetched age tag
  now="$(date +%s)"
  fetched="$(jq -r '.fetched_at // 0' "$UPSTREAM_TAG_CACHE_FILE" 2>/dev/null || echo 0)"
  [[ "$fetched" =~ ^[0-9]+$ ]] || fetched=0
  age=$((now - fetched))
  [ "$age" -le "$UPSTREAM_TAG_CACHE_MAX_AGE_SECS" ] || return 0
  tag="$(jq -r '.tag // ""' "$UPSTREAM_TAG_CACHE_FILE" 2>/dev/null || true)"
  [ -n "$tag" ] || return 0
  normalize_release_tag "$tag"
}

get_candidate_version() {
  normalize_release_tag "$(get_release_latest_tag)"
}

get_installed_version() {
  local stamp ver
  if [ -s "$SINGBOX_VERSION_STAMP" ]; then
    stamp="$(cat "$SINGBOX_VERSION_STAMP" 2>/dev/null || true)"
    stamp="${stamp#v}"
    [ -n "$stamp" ] && { echo "$stamp"; return 0; }
  fi
  if [ -x "$SINGBOX_BIN" ]; then
    ver="$("$SINGBOX_BIN" version 2>/dev/null | awk '/^sing-box version / {print $3; exit}')"
    ver="${ver#v}"
    [ "$ver" != "unknown" ] && [ -n "$ver" ] && { echo "$ver"; return 0; }
  fi
  echo ""
}

show_versions() {
  local inst cand
  inst="$(get_installed_version)"
  cand="$(get_candidate_version)"
  echo -e "${W}-------- 版本信息 --------${NC}"
  echo -e " 当前版本 : ${inst:-未安装}"
  echo -e " 最新版本 : ${cand:-无}"
  echo -e "${W}--------------------------${NC}"
}

# 完整性探针：所有关键组件都就位才算真正装好
# 用于区分"版本号匹配"与"组件齐全"，避免半完成状态被误判为已安装
is_install_complete() {
  [ -x "$SINGBOX_BIN" ] || return 1
  [ -s "$SINGBOX_VERSION_STAMP" ] || return 1
  user_db_exists || return 1
  _cron_job_installed "$PERIODIC_SYNC_CRON_MARK" || return 1
  # 旧版拆分 cron 残留也算"组件不一致"，引导自动合并清理。
  ! _cron_job_installed "$DAILY_MAINTENANCE_CRON_MARK" || return 1
  ! _cron_job_installed "$USER_WATCH_CRON_MARK" || return 1
  ! _cron_job_installed "$LOG_MAINTAIN_CRON_MARK" || return 1
  ! _cron_job_installed "$TG_AGENT_CRON_MARK" || return 1
  ! _cron_job_installed "$UPSTREAM_REFRESH_CRON_MARK" || return 1
  singbox_service_active || return 1
  return 0
}

# ---------- 脚本自身管理 ----------

resolve_current_script_file() {
  local current="${SCRIPT_SELF:-${BASH_SOURCE[0]:-$0}}"
  local fd_path
  if [[ "$0" == /dev/fd/* ]] || [[ "$0" == /proc/self/fd/* ]] || [[ "$current" == /dev/fd/* ]] || [[ "$current" == /proc/self/fd/* ]]; then
    fd_path="$(readlink -f "$current" 2>/dev/null || true)"
    [ -n "$fd_path" ] && [ -r "$fd_path" ] && { echo "$fd_path"; return 0; }
    return 1
  fi
  current="$(readlink -f "$current" 2>/dev/null || echo "$current")"
  [ -r "$current" ] || return 1
  echo "$current"
}

write_local_script_entrypoint() {
  mkdir -p /usr/local/bin "$(dirname "$SB_TARGET_SCRIPT")"
  local source_file tmp_target
  source_file="$(resolve_current_script_file)" || {
    warn "快捷命令 s 安装失败：无法读取当前脚本。"
    return 1
  }
  if [ "$source_file" != "$SB_TARGET_SCRIPT" ]; then
    if ! bash -n "$source_file" 2>/dev/null; then
      warn "快捷命令 s 更新已中止：当前脚本语法校验未通过。"
      return 1
    fi
    if [ ! -s "$SB_TARGET_SCRIPT" ] || ! cmp -s "$source_file" "$SB_TARGET_SCRIPT"; then
      [ -s "$SB_TARGET_SCRIPT" ] && cp -a "$SB_TARGET_SCRIPT" "${SB_TARGET_SCRIPT}.bak" 2>/dev/null || true
      tmp_target="$(mktemp "${SB_TARGET_SCRIPT}.tmp.XXXXXX")" || {
        warn "快捷命令 s 安装失败：无法创建临时文件。"
        return 1
      }
      if ! cp -f "$source_file" "$tmp_target"; then
        rm -f "$tmp_target" >/dev/null 2>&1 || true
        warn "快捷命令 s 安装失败。"; tech_detail "无法写入 $SB_TARGET_SCRIPT"
        return 1
      fi
      chmod +x "$tmp_target" >/dev/null 2>&1 || true
      if ! mv -f "$tmp_target" "$SB_TARGET_SCRIPT"; then
        rm -f "$tmp_target" >/dev/null 2>&1 || true
        warn "快捷命令 s 安装失败。"; tech_detail "无法替换 $SB_TARGET_SCRIPT"
        return 1
      fi
    fi
  fi
  chmod +x "$SB_TARGET_SCRIPT" >/dev/null 2>&1 || true
  install_sb_shortcut
}

install_sb_shortcut() {
  cat > "$SB_SHORTCUT" <<'EOF2'
#!/bin/sh
exec bash /root/sb.sh "$@"
EOF2
  chmod +x "$SB_SHORTCUT" >/dev/null 2>&1 || true
}

ensure_local_script_entrypoint_once() {
  local source_file=""
  source_file="$(resolve_current_script_file 2>/dev/null || true)"
  if [ -s "$SB_TARGET_SCRIPT" ] && [ -x "$SB_SHORTCUT" ]; then
    if [ -z "$source_file" ] || [ "$source_file" = "$SB_TARGET_SCRIPT" ] || cmp -s "$source_file" "$SB_TARGET_SCRIPT"; then
      return 0
    fi
  fi
  write_local_script_entrypoint >/dev/null 2>&1 || true
  # 通过新脚本文件覆盖升级时，若本机正运行 TG 主控机则顺手同步刷新后台机器人
  if [ -s "$TG_CONFIG_FILE" ] && has_cmd jq \
     && jq -e '.enabled == true and .role == "center"' "$TG_CONFIG_FILE" >/dev/null 2>&1; then
    tg_install_center_service >/dev/null 2>&1 || true
  fi
  # 清理旧版本留下的订阅服务（v8.0.6 起已删除订阅链接）
  sub_legacy_cleanup || true
}

# 独立原子更新管理脚本（临时文件下载 + 语法校验 + 备份旧版 + 原子切换，不影响运行中的 sing-box）
update_management_script() {
  require_root
  clear
  print_rect_title "更新脚本" 46
  param_echo "当前脚本版本" "v${SCRIPT_VERSION}"
  echo ""
  local repo="${SINGBOX_RELEASE_REPO:-Tangfffyx/sing-box}"
  local url="https://raw.githubusercontent.com/${repo}/main/sb.sh"
  local target_dir tmp_file remote_ver
  target_dir="$(dirname "$SB_TARGET_SCRIPT")"
  mkdir -p "$target_dir" || { err "无法创建目录：$target_dir"; pause; return 1; }
  tmp_file="$(mktemp "${SB_TARGET_SCRIPT}.dl.XXXXXX")" || { err "无法创建临时文件。"; pause; return 1; }

  if ! download_file "$url" "$tmp_file" 20 3 "下载最新管理脚本"; then
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    pause
    return 1
  fi
  if ! bash -n "$tmp_file" 2>/dev/null; then
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    err "下载的脚本语法校验失败，已保留原脚本不变。"
    pause
    return 1
  fi
  remote_ver="$(grep -E '^SCRIPT_VERSION=' "$tmp_file" | head -n1 | sed -E 's/^[^"]*"([^"]+)".*/\1/' || true)"
  if [ -z "$remote_ver" ]; then
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    err "下载的文件不是有效的 sing-box 管理脚本，已放弃更新。"
    pause
    return 1
  fi
  if [ -s "$SB_TARGET_SCRIPT" ] && cmp -s "$tmp_file" "$SB_TARGET_SCRIPT"; then
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    ok "当前管理脚本已是最新版本 (v${remote_ver})，无需更新。"
    pause
    return 0
  fi
  [ -s "$SB_TARGET_SCRIPT" ] && cp -a "$SB_TARGET_SCRIPT" "${SB_TARGET_SCRIPT}.bak" 2>/dev/null || true
  chmod +x "$tmp_file" >/dev/null 2>&1 || true
  if ! mv -f "$tmp_file" "$SB_TARGET_SCRIPT"; then
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    err "管理脚本替换失败。"; tech_detail "$SB_TARGET_SCRIPT"
    pause
    return 1
  fi
  install_sb_shortcut
  # 若本机正在运行 TG 主控机，自动调用刚下载的新脚本同步刷新后台机器人（不影响 sing-box 节点）
  if [ -s "$TG_CONFIG_FILE" ] && has_cmd jq \
     && jq -e '.enabled == true and .role == "center"' "$TG_CONFIG_FILE" >/dev/null 2>&1; then
    run_with_spinner "正在同步刷新 TG Bot 主控机..." bash "$SB_TARGET_SCRIPT" --refresh-tg-center \
      || warn "TG Bot 主控机自动刷新失败，可稍后进入「Telegram Bot → 修改主控机设置」手动刷新。"
  fi
  bash "$SB_TARGET_SCRIPT" --refresh-subscription >/dev/null 2>&1 || true
  ok "管理脚本已更新为 v${remote_ver}（旧版备份在 ${SB_TARGET_SCRIPT}.bak）。"
  say "下次输入 s 将使用新版本脚本，运行中的节点不受影响。"
  pause
  return 0
}

ensure_sb_shortcut() {
  write_local_script_entrypoint
}

# ---------- 日志维护 ----------

maintain_script_log_file() {
  local log_file="${1:-$SCRIPT_LOG_FILE}" max_bytes="${2:-$LOG_MAX_BYTES}"
  [ -n "$log_file" ] || return 0
  [ -f "$log_file" ] || return 0
  [ -s "$log_file" ] || return 0

  local size tmp
  size="$(wc -c < "$log_file" 2>/dev/null || echo 0)"
  [[ "$size" =~ ^[0-9]+$ ]] || size=0
  [ "$size" -le "$max_bytes" ] && return 0

  tmp="$(mktemp)"
  tail -c "$max_bytes" "$log_file" > "$tmp" 2>/dev/null || {
    rm -f "$tmp" >/dev/null 2>&1 || true
    return 1
  }
  cat "$tmp" > "$log_file"
  rm -f "$tmp" >/dev/null 2>&1 || true
  return 0
}

maintain_logs() {
  maintain_script_log_file "$SCRIPT_LOG_FILE" "$LOG_MAX_BYTES" || true
  return 0
}

config_force_access_log_settings() {
  [ -s "$CONFIG_FILE" ] || return 0
  mkdir -p /var/log/sing-box >/dev/null 2>&1 || true
  local json updated
  json="$(config_load)" || return 1
  updated="$(echo "$json" | jq '.log = (.log // {}) | .log.level = "info" | .log.output = "/var/log/sing-box/access.log" | .log.timestamp = true')" || return 1
  config_apply "$updated" || return 1
}

# ---------- Cron 管理 ----------

_cron_job_match_pattern() {
  local mark="$1"
  case "$mark" in
    "$USER_WATCH_CRON_MARK") echo "--user-watch" ;;
    "$LOG_MAINTAIN_CRON_MARK") echo "--maintain-logs" ;;
    "$TG_AGENT_CRON_MARK") echo "--tg-agent-sync" ;;
    "$UPSTREAM_REFRESH_CRON_MARK") echo "--refresh-upstream" ;;
    "$PERIODIC_SYNC_CRON_MARK") echo "--periodic-sync" ;;
    "$DAILY_MAINTENANCE_CRON_MARK") echo "--daily-maintenance" ;;
    *) echo "$mark" ;;
  esac
}

_cron_job_installed() {
  local mark="$1" pattern
  has_cmd crontab || return 1
  pattern="$(_cron_job_match_pattern "$mark")"
  crontab -l 2>/dev/null | awk -v p="$pattern" '
    /^[[:space:]]*#/ { next }
    index($0, p) { found=1 }
    END { exit !found }
  '
}

_crond_daemon_active() {
  case "$INIT_SYSTEM" in
    systemd)
      systemctl is-active --quiet crond 2>/dev/null || systemctl is-active --quiet cron 2>/dev/null
      ;;
    openrc)
      rc-service crond status >/dev/null 2>&1 || rc-service cron status >/dev/null 2>&1
      ;;
    *) return 1 ;;
  esac
}

_ensure_crond_running() {
  # 1. 确保 crontab 命令可用，不可用时按包管理器装对应包
  if ! has_cmd crontab; then
    case "$PKG_MANAGER" in
      apt) install_pkg cron 2>/dev/null || install_pkg cronie 2>/dev/null || return 1 ;;
      apk) install_pkg cronie 2>/dev/null || install_pkg dcron 2>/dev/null || return 1 ;;
      *) return 1 ;;
    esac
  fi

  # 2. 已运行直接通过
  _crond_daemon_active && return 0

  # 3. 启动 daemon（systemd / openrc 兼容 crond 和 cron 两种服务名）
  case "$INIT_SYSTEM" in
    systemd)
      systemctl start crond >/dev/null 2>&1 || systemctl start cron >/dev/null 2>&1 || true
      systemctl enable crond >/dev/null 2>&1 || systemctl enable cron >/dev/null 2>&1 || true
      ;;
    openrc)
      rc-service crond start >/dev/null 2>&1 || rc-service cron start >/dev/null 2>&1 || true
      rc-update add crond default >/dev/null 2>&1 || rc-update add cron default >/dev/null 2>&1 || true
      ;;
    *) return 1 ;;
  esac

  # 4. 等待 daemon 稳定后再次验证
  sleep 1
  _crond_daemon_active
}

cron_job_status_line() {
  local label="$1" mark="$2"
  local ok_inst=0 ok_daemon=0 val
  _cron_job_installed "$mark" && ok_inst=1
  _crond_daemon_active && ok_daemon=1
  if [ "$ok_inst" -eq 1 ] && [ "$ok_daemon" -eq 1 ]; then
    val="${G}● 正常${NC}"
  elif [ "$ok_inst" -eq 0 ] && [ "$ok_daemon" -eq 0 ]; then
    val="${R}○ 未安装${NC} ${D}(定时服务未运行)${NC}"
  elif [ "$ok_inst" -eq 0 ]; then
    val="${R}○ 未安装${NC}"
  else
    val="${Y}● 定时服务未运行${NC}"
  fi
  ui_kv_line "$label" "$val"
}

_install_cron_job() {
  local mark="$1" schedule="$2" cmd="$3"
  # 先让 _ensure_crond_running 负责装 cron 包 + 启动 daemon
  _ensure_crond_running || { err "系统定时服务不可用，后台任务未能写入。"; tech_detail "crond 未能安装或启动"; return 1; }
  # 到这里 crontab 命令必然可用（_ensure_crond_running 会主动安装）
  local tmp pattern
  pattern="$(_cron_job_match_pattern "$mark")"
  tmp="$(mktemp)"
  crontab -l 2>/dev/null | awk -v p="$pattern" 'index($0, p) == 0 { print }' > "$tmp" || true
  echo "${schedule} ${cmd} >/dev/null 2>&1" >> "$tmp"
  crontab "$tmp" || { rm -f "$tmp"; err "后台任务写入失败。"; return 1; }
  rm -f "$tmp"
  _cron_job_installed "$mark" || { err "后台任务写入后未能确认生效。"; tech_detail "crontab 中未找到 $mark"; return 1; }
  return 0
}

_remove_cron_job() {
  local mark="$1"
  has_cmd crontab || return 0
  local tmp pattern
  pattern="$(_cron_job_match_pattern "$mark")"
  tmp="$(mktemp)"
  crontab -l 2>/dev/null | awk -v p="$pattern" 'index($0, p) == 0 { print }' > "$tmp" || true
  if [ -s "$tmp" ]; then
    crontab "$tmp"
  else
    crontab -r 2>/dev/null || true
  fi
  rm -f "$tmp"
}

remove_log_maintain_cron()      { _remove_cron_job "$LOG_MAINTAIN_CRON_MARK"; }
remove_user_watch_cron()        { _remove_cron_job "$USER_WATCH_CRON_MARK"; }
remove_upstream_refresh_cron()  { _remove_cron_job "$UPSTREAM_REFRESH_CRON_MARK"; }
install_periodic_sync_cron()    { _install_cron_job "$PERIODIC_SYNC_CRON_MARK" "$PERIODIC_SYNC_CRON_SCHEDULE" "bash ${SB_TARGET_SCRIPT} --periodic-sync"; }
remove_periodic_sync_cron()     { _remove_cron_job "$PERIODIC_SYNC_CRON_MARK"; }
install_daily_maintenance_cron(){ _install_cron_job "$DAILY_MAINTENANCE_CRON_MARK" "$DAILY_MAINTENANCE_CRON_SCHEDULE" "bash ${SB_TARGET_SCRIPT} --daily-maintenance"; }
remove_daily_maintenance_cron() { _remove_cron_job "$DAILY_MAINTENANCE_CRON_MARK"; }

# 6.0.9 起合并定时任务的执行入口。
# periodic-sync：每 3 分钟，跑 user_watch + tg_agent_sync（TG 内部自检 enabled）。
# daily-maintenance：本地凌晨一次，跑 log 截尾 + 上游版本号刷新缓存。
# 统一后台守护任务（每 3 分钟一次）：先执行所有瞬时任务（结算/日志/24h版本检测），最后进入 TG 长轮询待命
periodic_sync_run() {
  user_watch_run || true
  sub_legacy_cleanup || true
  maintain_logs || true
  refresh_upstream_tag_cache_if_stale >/dev/null 2>&1 || true
  tg_agent_sync || true
}

daily_maintenance_run() {
  maintain_logs || true
  refresh_upstream_tag_cache >/dev/null 2>&1 || true
}

# ---------- 服务管理（systemd / OpenRC） ----------

remove_all_singbox_service_units() {
  case "$INIT_SYSTEM" in
    systemd)
      systemctl stop sing-box >/dev/null 2>&1 || true
      systemctl disable sing-box >/dev/null 2>&1 || true
      rm -f /etc/systemd/system/sing-box.service \
            /usr/lib/systemd/system/sing-box.service \
            /lib/systemd/system/sing-box.service >/dev/null 2>&1 || true
      systemctl daemon-reload >/dev/null 2>&1 || true
      ;;
    openrc)
      if openrc_service_exists sing-box; then
        openrc_stop_service sing-box >/dev/null 2>&1 || true
      fi
      openrc_disable_service sing-box default >/dev/null 2>&1 || true
      find /etc/runlevels -type l -name sing-box -exec rm -f {} + 2>/dev/null || true
      rm -f /etc/init.d/sing-box >/dev/null 2>&1 || true
      ;;
  esac
}

write_managed_singbox_service() {
  mkdir -p /var/lib/sing-box /etc/sing-box
  case "$INIT_SYSTEM" in
    systemd)
      mkdir -p /etc/systemd/system
      cat > /etc/systemd/system/sing-box.service <<EOF
[Unit]
Description=sing-box service
Documentation=https://sing-box.sagernet.org
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${SINGBOX_BIN} -D /var/lib/sing-box -c ${CONFIG_FILE} run
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=3
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
EOF
      ;;
    openrc)
      cat > /etc/init.d/sing-box <<EOF
#!/sbin/openrc-run
description="sing-box service"
command="${SINGBOX_BIN}"
command_args="-D /var/lib/sing-box -c ${CONFIG_FILE} run"
command_background=true
pidfile="/run/sing-box.pid"
depend() {
  need net
  after firewall
}
EOF
      chmod +x /etc/init.d/sing-box
      ;;
  esac
}

ensure_command_compat_links() {
  mkdir -p /usr/bin
  ln -sf "${SINGBOX_BIN}" /usr/bin/sing-box
}

migrate_legacy_script_name() {
  if [ -f /root/sing-box.sh ]; then
    rm -f /root/sing-box.sh
  fi
  if has_cmd crontab; then
    local tmp
    tmp="$(mktemp)"
    crontab -l 2>/dev/null | grep -v 'sing-box\.sh --user-watch\|sing-box\.sh --maintain-logs' > "$tmp" || true
    if [ -s "$tmp" ]; then
      crontab "$tmp"
    fi
    rm -f "$tmp"
  fi
}

is_script_managed_environment() {
  case "$INIT_SYSTEM" in
    systemd)
      [ -f /etc/systemd/system/sing-box.service ] || return 1
      grep -Fq "ExecStart=${SINGBOX_BIN} -D /var/lib/sing-box -c /etc/sing-box/config.json run" /etc/systemd/system/sing-box.service 2>/dev/null || return 1
      ;;
    openrc)
      [ -f /etc/init.d/sing-box ] || return 1
      grep -Fq "${SINGBOX_BIN}" /etc/init.d/sing-box 2>/dev/null || return 1
      ;;
    *) return 1 ;;
  esac
  [ -f /usr/local/bin/s ] && grep -Fq 'exec bash /root/sb.sh "$@"' /usr/local/bin/s 2>/dev/null || return 1
  return 0
}

refresh_command_cache() {
  hash -r 2>/dev/null || true
}

singbox_command_exists() {
  refresh_command_cache
  command -v sing-box >/dev/null 2>&1
}

prepare_script_runtime() {
  migrate_legacy_script_name || return 1
  write_managed_singbox_service || return 1
  ensure_command_compat_links || return 1
  mkdir -p /var/log/sing-box || return 1
  if [ "$INIT_SYSTEM" = "systemd" ]; then systemctl daemon-reload || return 1; fi
  return 0
}

# ---------- 安装/更新 sing-box ----------

install_or_update_singbox() {
  clear
  if singbox_command_exists; then
    print_rect_title "更新 sing-box" 46
  else
    print_rect_title "安装 sing-box" 46
  fi

  ui_step 1 5 "准备环境与检查版本"
  ensure_deps_for_installer || { pause; return 1; }

  local arch file tag latest_ver inst tmp_dir base_url download_url sha_url managed_env
  arch="$(uname -m)"
  case "$arch" in
    x86_64) file="sing-box-linux-amd64.tar.gz" ;;
    aarch64|arm64) file="sing-box-linux-arm64.tar.gz" ;;
    *)
      err "不支持的 CPU 架构：$arch（仅支持 amd64 / arm64）"
      pause
      return 1
      ;;
  esac

  local tag_tmp
  tag_tmp="$(mktemp /tmp/sb-tag.XXXXXX)" || { err "创建临时文件失败。"; pause; return 1; }
  if ! run_with_spinner "正在查询最新可用版本..." bash -c '
    curl -fsSL --connect-timeout 10 --max-time 20 "https://api.github.com/repos/'"${SINGBOX_RELEASE_REPO:-Tangfffyx/sing-box}"'/releases/latest" 2>/dev/null | jq -r ".tag_name // empty" > "'"$tag_tmp"'"
  '; then
    rm -f "$tag_tmp"
    err "获取最新版本失败，请检查服务器网络后再试。"
    pause
    return 1
  fi
  tag="$(cat "$tag_tmp" 2>/dev/null || true)"
  rm -f "$tag_tmp"
  latest_ver="$(normalize_release_tag "$tag")"

  refresh_command_cache
  managed_env="0"
  inst=""
  if is_script_managed_environment; then
    managed_env="1"
    inst="$(get_installed_version)"
  fi

  if [ -z "${latest_ver:-}" ]; then
    err "未能获取到最新版本号，请稍后重试。"
    pause
    return 1
  fi

  if [ "${managed_env}" != "1" ] && singbox_command_exists; then
    warn "检测到已有其他方式安装的 sing-box，请先卸载后再使用本脚本安装。"
    pause >&2
    return 0
  fi

  echo ""
  if [ "${managed_env}" = "1" ]; then
    param_echo "当前版本" "${inst:-未知}"
    param_echo "最新版本" "${latest_ver}"
    echo ""
    if [ -n "${inst:-}" ] && version_ge "$inst" "$latest_ver"; then
      if is_install_complete; then
        config_apply "$(config_load)" || { pause; return 1; }
        ok "当前已是最新版本，无需更新。"
        pause
        return 0
      fi
      warn "版本已是最新，但检测到部分运行组件缺失。"
      ask_confirm_default_yes "是否立即修复补齐？[Y/n]: " || return 0
    elif [ -n "${inst:-}" ]; then
      ask_confirm_default_yes "发现新版本 ${latest_ver}，是否现在升级？[Y/n]: " || return 0
    fi
  else
    param_echo "准备安装" "sing-box ${latest_ver}（内置流量统计支持）"
    echo ""
  fi

  if [ "${managed_env}" = "1" ] && [ -x "$SINGBOX_BIN" ]; then
    sync_user_usage_counters || { pause; return 1; }
  fi

  # 若上次升级在替换瞬间断电导致正式路径缺失，先从回滚文件恢复唯一旧程序，绝不误删
  if [ ! -x "$SINGBOX_BIN" ]; then
    local _rb_bin
    _rb_bin="$(ls -1t "${SINGBOX_BIN}.rollback."* 2>/dev/null | head -n1 || true)"
    if [ -n "$_rb_bin" ] && [ -x "$_rb_bin" ]; then
      mv -f "$_rb_bin" "$SINGBOX_BIN" 2>/dev/null || true
    fi
  fi

  # 清理上次意外中断可能残留的临时安装包、回滚文件与旧备份，释放小硬盘空间
  rm -rf /var/tmp/sb-install.* /tmp/sb-install.* "${SINGBOX_BIN}.new."* "${SINGBOX_BIN}.rollback."* "${SINGBOX_BIN}.bak" >/dev/null 2>&1 || true

  # 预检磁盘剩余空间（解压与替换至少需约 200 MB）
  local _avail_mb="" _check_path="/var/tmp"
  [ -d "$_check_path" ] || _check_path="/tmp"
  if has_cmd df; then
    _avail_mb="$(df -Pm "$_check_path" 2>/dev/null | awk 'NR==2 {print $4}')"
    if [[ "$_avail_mb" =~ ^[0-9]+$ ]] && [ "$_avail_mb" -lt 200 ]; then
      err "磁盘剩余空间不足（当前仅剩 ${_avail_mb} MB，安装/更新 sing-box 至少需要约 200 MB）。"
      warn "建议：清理系统日志或无用文件（如 journalctl --vacuum-size=50M）后再试。"
      pause
      return 1
    fi
  fi

  tmp_dir="$(make_disk_tmp_dir sb-install)" || {
    err "创建临时目录失败。"
    pause
    return 1
  }
  base_url="https://github.com/${SINGBOX_RELEASE_REPO:-Tangfffyx/sing-box}/releases/download/${tag}"
  download_url="${base_url}/${file}"
  sha_url="${base_url}/sha256sum.txt"

  ui_step 2 5 "下载 sing-box"
  if ! download_file "$download_url" "$tmp_dir/$file" 20 3 "下载 sing-box"; then
    rm -rf "$tmp_dir"
    err "sing-box 下载失败，请检查网络连接后重试。"
    pause
    return 1
  fi

  ui_step 3 5 "校验与解压安装包"
  if curl -fsSL --connect-timeout 20 --retry 3 "$sha_url" -o "$tmp_dir/sha256sum.txt" >/dev/null 2>&1; then
    local expected_sha actual_sha
    expected_sha="$(awk -v f="$file" '{n=$2; sub(/^.*\//,"",n); if (n==f) {print $1; exit}}' "$tmp_dir/sha256sum.txt")"
    actual_sha="$(sha256sum "$tmp_dir/$file" | awk '{print $1}')"
    if [ -z "$expected_sha" ] || [ "$expected_sha" != "$actual_sha" ]; then
      rm -rf "$tmp_dir"
      err "安装包校验不通过，文件可能损坏，已取消安装。"
      pause
      return 1
    fi
    ok "安装包校验通过"
  else
    warn "未获取到校验文件。"
    if ! ask_confirm_yn "是否跳过校验继续安装？[y/N]: "; then
      rm -rf "$tmp_dir"
      return 0
    fi
  fi

  tar -xzf "$tmp_dir/$file" -C "$tmp_dir" || {
    rm -rf "$tmp_dir"
    err "安装包解压失败（可能是磁盘剩余空间不足）。"
    pause
    return 1
  }
  # 解压完成立刻删掉压缩包，省出约 50MB 空间
  rm -f "$tmp_dir/$file" "$tmp_dir/sha256sum.txt" >/dev/null 2>&1 || true

  [ -f "$tmp_dir/sing-box" ] || {
    rm -rf "$tmp_dir"
    err "安装包中未找到 sing-box 主程序。"
    pause
    return 1
  }

  chmod +x "$tmp_dir/sing-box" 2>/dev/null || true
  if ! "$tmp_dir/sing-box" version 2>/dev/null | grep -q 'with_v2ray_api'; then
    rm -rf "$tmp_dir"
    err "下载的 sing-box 不支持流量统计，已取消替换。"
    if [ "$PKG_MANAGER" = "apk" ]; then
      warn "Alpine 系统如果提示无法运行，请先执行：apk add gcompat"
    fi
    pause
    return 1
  fi

  ui_step 4 5 "准备流量统计组件"
  if ! ensure_grpcurl_logged || ! ensure_v2ray_api_proto_files; then
    rm -rf "$tmp_dir"
    err "流量统计组件准备失败，已取消安装。"
    pause
    return 1
  fi

  ui_step 5 5 "写入 sing-box 并启动服务"
  if ! run_with_spinner "正在部署 sing-box 并验证服务运行..." with_manager_lock install_candidate_singbox "$tmp_dir/sing-box" "$tag"; then
    rm -rf "$tmp_dir"
    pause
    return 1
  fi
  rm -rf "$tmp_dir"

  ensure_sb_shortcut || true
  ensure_user_manager_ready || warn "用户数据初始化未完成，进入用户管理时会自动重试。"
  install_periodic_sync_cron || warn "后台定时任务未能自动写入，稍后可在「更新与卸载」中修复。"
  remove_daily_maintenance_cron || true
  remove_user_watch_cron || true
  remove_log_maintain_cron || true
  remove_tg_agent_cron || true
  remove_upstream_refresh_cron || true
  refresh_upstream_tag_cache "$tag" >/dev/null 2>&1 || true
  user_manager_background_sync >/dev/null 2>&1 || true
  tg_refresh_after_singbox_install || true

  echo ""
  ok "sing-box ${latest_ver} 安装完成，输入 s 可随时打开面板。"
  local inbound_cnt
  inbound_cnt="$(config_load 2>/dev/null | jq '.inbounds | length' 2>/dev/null || echo 0)"
  if [ "${inbound_cnt:-0}" -eq 0 ]; then
    echo ""
    if ask_confirm_default_yes "当前还没有任何节点，是否现在添加第一个节点？[Y/n]: "; then
      protocol_install_menu "$(config_load)" || true
      return 0
    fi
  else
    pause
  fi
}

# 调用方持管理锁。候选文件在正式路径之外完成校验；保留最近一次成功版本。
install_candidate_singbox() {
  local candidate="$1" tag="$2" next_config old_config next_bin old_bin stamp_tmp had_config=0 had_bin=0
  mkdir -p "$SINGBOX_INSTALL_DIR" "$(dirname "$CONFIG_FILE")" || return 1
  if [ -e "$CONFIG_FILE" ]; then
    jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null || { err "现有配置无效，已取消升级。"; return 1; }
    had_config=1
  fi
  next_config="$(mktemp "${CONFIG_FILE}.upgrade.XXXXXX")" || return 1
  if [ "$had_config" = 1 ]; then
    config_normalize "$(cat "$CONFIG_FILE")" > "$next_config" || { rm -f "$next_config"; return 1; }
  else
    config_normalize "$(config_min_template)" > "$next_config" || { rm -f "$next_config"; return 1; }
  fi
  if ! "$candidate" check -c "$next_config"; then
    rm -f "$next_config"
    err "新版 sing-box 不接受当前配置，正式文件未替换。"
    return 1
  fi
  sync_user_usage_counters || { rm -f "$next_config"; return 1; }
  old_config="$(mktemp "${CONFIG_FILE}.rollback.XXXXXX")" || { rm -f "$next_config"; return 1; }
  if [ "$had_config" = 1 ]; then
    cp -p "$CONFIG_FILE" "$old_config" || { rm -f "$old_config" "$next_config"; return 1; }
  fi
  old_bin="${SINGBOX_BIN}.rollback.$$"
  rm -f "$old_bin" "${SINGBOX_BIN}.bak" >/dev/null 2>&1 || true
  stamp_tmp="$(mktemp "${SINGBOX_VERSION_STAMP}.tmp.XXXXXX")" || {
    rm -f "$old_config" "$next_config"; return 1;
  }
  if ! printf '%s\n' "$tag" > "$stamp_tmp"; then
    rm -f "$stamp_tmp" "$old_config" "$next_config"; return 1
  fi

  # 零拷贝替换：同分区直接 mv 旧版到回滚位、mv 新版到正式位（不额外复制 100MB+ 占用小硬盘）
  if [ -x "$SINGBOX_BIN" ]; then
    had_bin=1
    if ! mv -f "$SINGBOX_BIN" "$old_bin"; then
      rm -f "$stamp_tmp" "$old_config" "$next_config"
      return 1
    fi
  fi

  chmod 755 "$candidate" 2>/dev/null || true
  local _place_ok=0
  case "$candidate" in
    */sb-install.*/*)
      { mv -f "$candidate" "$SINGBOX_BIN" 2>/dev/null || install -m 755 "$candidate" "$SINGBOX_BIN"; } && _place_ok=1
      ;;
    *)
      install -m 755 "$candidate" "$SINGBOX_BIN" && _place_ok=1
      ;;
  esac
  if [ "$_place_ok" -eq 1 ] &&
      mv -f "$next_config" "$CONFIG_FILE" &&
      prepare_script_runtime && _CONFIG_FORCE_RESTART=1 _RESTART_SINGBOX_QUIET_OK=1 reload_or_restart_singbox_safe &&
      mv -f "$stamp_tmp" "$SINGBOX_VERSION_STAMP"; then
    # 验证成功即释放旧版程序，不在磁盘常驻百兆 .bak
    rm -f "$old_bin" "${SINGBOX_BIN}.bak" >/dev/null 2>&1 || true
    if [ "$had_config" = 1 ]; then
      mv -f "$old_config" "${CONFIG_FILE}.bak.upgrade" || warn "旧配置保留于 $old_config"
    else
      rm -f "$old_config"
    fi
    case "$INIT_SYSTEM" in
      systemd) systemctl enable sing-box >/dev/null 2>&1 || warn "设置自启失败。" ;;
      openrc) openrc_enable_service sing-box default >/dev/null 2>&1 || warn "设置自启失败。" ;;
    esac
    return 0
  fi
  err "升级未通过运行检查，正在恢复旧版 sing-box 及配置。"
  rm -f "$next_config" "$stamp_tmp"
  if [ "$had_config" = 1 ]; then
    mv -f "$old_config" "$CONFIG_FILE" || { err "原配置恢复失败。"; tech_detail "备份：$old_config"; return 1; }
  else
    rm -f "$CONFIG_FILE" "$old_config"
  fi
  if [ "$had_bin" = 1 ]; then
    mv -f "$old_bin" "$SINGBOX_BIN" || { err "旧版 sing-box 恢复失败。"; tech_detail "备份：$old_bin"; return 1; }
    _CONFIG_FORCE_RESTART=1 _RESTART_SINGBOX_QUIET_OK=1 reload_or_restart_singbox_safe || err "旧版 sing-box 恢复后启动失败，请检查服务日志。"
  else
    case "$INIT_SYSTEM" in
      systemd) systemctl stop sing-box >/dev/null 2>&1 || true ;;
      openrc) rc-service sing-box stop >/dev/null 2>&1 || true ;;
    esac
    rm -f "$SINGBOX_BIN" "$old_bin"
  fi
  return 1
}

# ---------- 轻量自动校时（仅在安装 SS2022/mieru/VMess 时调用） ----------

# 将 RFC 2822 HTTP Date（如 "Mon, 30 Nov 2026 09:10:11 GMT"）转成 "YYYY-MM-DD HH:MM:SS" 和 UTC epoch
# 兼容 GNU coreutils、Alpine BusyBox 和 macOS，不依赖 GNU date -d 解析英文月份
_http_date_to_ymd_and_epoch() {
  local raw="$1"
  awk -v d="$raw" '
    function leap(y) { return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) }
    BEGIN {
      split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", mn, " ")
      for (i = 1; i <= 12; i++) mon[mn[i]] = i
      # 去掉星期前缀 "Mon, "
      sub(/^[A-Za-z]+,[[:space:]]*/, "", d)
      n = split(d, p, /[[:space:]]+/)
      if (n < 4) exit 1
      day = p[1] + 0
      m = mon[p[2]]
      y = p[3] + 0
      split(p[4], t, ":")
      hh = t[1] + 0; mm = t[2] + 0; ss = t[3] + 0
      if (!m || y < 1970 || day < 1 || day > 31) exit 1
      # 计算自 1970-01-01 00:00:00 UTC 起的秒数
      days = 0
      for (yy = 1970; yy < y; yy++) days += leap(yy) ? 366 : 365
      split("31 28 31 30 31 30 31 31 30 31 30 31", dm, " ")
      if (leap(y)) dm[2] = 29
      for (mi = 1; mi < m; mi++) days += dm[mi]
      days += (day - 1)
      epoch = days * 86400 + hh * 3600 + mm * 60 + ss
      printf "%04d-%02d-%02d %02d:%02d:%02d\t%d\n", y, m, day, hh, mm, ss, epoch
    }
  '
}

_fetch_network_http_date() {
  local out="$1" d
  d="$(curl -sI --max-time 3 --connect-timeout 2 https://www.cloudflare.com 2>/dev/null \
    | awk -F': ' 'tolower($1) == "date" {print $2; exit}' | tr -d '\r')"
  if [ -z "$d" ]; then
    d="$(curl -sI --max-time 3 --connect-timeout 2 https://www.google.com 2>/dev/null \
      | awk -F': ' 'tolower($1) == "date" {print $2; exit}' | tr -d '\r')"
  fi
  [ -n "$d" ] || return 1
  printf '%s' "$d" > "$out"
}

ensure_system_time_accurate_lightweight() {
  local proto_name="${1:-}"
  local http_date parsed ymd_utc http_epoch sys_epoch drift

  # 联网取标准时间：网络不通时最多停约 6 秒，转圈提示避免误以为卡死
  local _date_tmp
  _date_tmp="$(mktemp /tmp/sb-date.XXXXXX 2>/dev/null)" || _date_tmp=""
  if [ -n "$_date_tmp" ]; then
    run_with_spinner "正在校对系统时间..." _fetch_network_http_date "$_date_tmp" || true
    http_date="$(cat "$_date_tmp" 2>/dev/null || true)"
    rm -f "$_date_tmp" >/dev/null 2>&1 || true
  else
    http_date="$(_fetch_network_http_date /dev/stdout 2>/dev/null || true)"
  fi

  if [ -z "$http_date" ]; then
    warn "无法获取网络时间，已跳过校对，${proto_name} 对时间敏感，请确保系统时间准确。"
    return 0
  fi

  parsed="$(_http_date_to_ymd_and_epoch "$http_date" 2>/dev/null || true)"
  if [ -z "$parsed" ]; then
    return 0
  fi
  ymd_utc="${parsed%%$'\t'*}"
  http_epoch="${parsed#*$'\t'}"
  sys_epoch="$(date +%s 2>/dev/null || echo 0)"
  if ! [[ "$http_epoch" =~ ^[0-9]+$ ]] || ! [[ "$sys_epoch" =~ ^[0-9]+$ ]] || [ "$http_epoch" -eq 0 ] || [ "$sys_epoch" -eq 0 ]; then
    return 0
  fi

  drift=$((sys_epoch - http_epoch))
  [ "$drift" -lt 0 ] && drift=$((-drift))

  # 误差 < 15 秒，静默通过
  if [ "$drift" -lt 15 ]; then
    return 0
  fi

  say "检测到系统时间偏差 ${drift} 秒，正在为 ${proto_name} 自动校准..."
  local adjusted=0

  # 1. chronyc（如果已安装）
  if has_cmd chronyc && chronyc tracking >/dev/null 2>&1; then
    if run_with_timeout 5 chronyc -a makestep >/dev/null 2>&1; then
      adjusted=1
      ok "系统时间已通过 chrony 校准。"
    fi
  fi

  # 2. systemd timedatectl
  if [ "$adjusted" -eq 0 ] && has_cmd timedatectl; then
    if timedatectl set-ntp true >/dev/null 2>&1; then
      sleep 2
      sys_epoch="$(date +%s 2>/dev/null || echo 0)"
      local new_drift=$((sys_epoch - http_epoch))
      [ "$new_drift" -lt 0 ] && new_drift=$((-new_drift))
      if [ "$new_drift" -lt 15 ]; then
        adjusted=1
        ok "系统时间已通过 NTP 校准。"
      fi
    fi
  fi

  # 3. busybox ntpd（Alpine 原生支持）
  if [ "$adjusted" -eq 0 ] && has_cmd ntpd; then
    if run_with_timeout 8 ntpd -n -q -p pool.ntp.org >/dev/null 2>&1; then
      adjusted=1
      ok "系统时间已通过 ntpd 校准。"
    fi
  fi

  # 4. 终极兜底：使用通用 YYYY-MM-DD HH:MM:SS UTC 格式直接设置（GNU date 与 BusyBox date 均支持）
  if [ "$adjusted" -eq 0 ]; then
    if date -u -s "$ymd_utc" >/dev/null 2>&1; then
      adjusted=1
      ok "系统时间已校准为标准 UTC 时间（${ymd_utc}）。"
    else
      warn "当前环境无权修改系统时间（偏差 ${drift} 秒）。"
      warn "若为 LXC/OpenVZ 容器请在宿主机校准时间，否则 ${proto_name} 可能无法连接。"
    fi
  fi

  return 0
}

# ---------- 时间同步（已弃用，保留空函数以兼容旧调用） ----------

chrony_service_name() {
  case "$INIT_SYSTEM" in
    systemd)
      if systemctl cat chrony >/dev/null 2>&1; then
        echo "chrony"
      elif systemctl cat chronyd >/dev/null 2>&1; then
        echo "chronyd"
      else
        echo "chrony"
      fi
      ;;
    openrc)
      if openrc_service_exists chronyd; then
        echo "chronyd"
      elif openrc_service_exists chrony; then
        echo "chrony"
      fi
      ;;
  esac
}

chrony_service_running() {
  local service="$1"
  case "$INIT_SYSTEM" in
    systemd) systemctl is-active --quiet "$service" 2>/dev/null ;;
    openrc)  openrc_service_running "$service" ;;
    *)       return 1 ;;
  esac
}

chrony_service_start() {
  local service="$1"
  case "$INIT_SYSTEM" in
    systemd)
      systemctl reset-failed "$service" >/dev/null 2>&1 || true
      systemctl start "$service"
      ;;
    openrc)
      openrc_start_service "$service"
      ;;
    *) return 1 ;;
  esac
}

chrony_service_enable() {
  local service="$1"
  case "$INIT_SYSTEM" in
    systemd) systemctl enable "$service" >/dev/null 2>&1 || true ;;
    openrc)  openrc_enable_service "$service" default >/dev/null 2>&1 || true ;;
  esac
}

chrony_timeout() {
  run_with_timeout "$@"
}

chronyc_tracking_ready() {
  chrony_timeout 3 chronyc tracking >/dev/null 2>&1
}

chrony_service_status() {
  local service="$1"
  if chrony_service_running "$service"; then
    ok "chrony: 运行中"
  else
    warn "chrony: 未运行"
  fi
}

chrony_prepare_for_service_control() {
  local service="$1"
  if [ "$INIT_SYSTEM" = "systemd" ]; then
    systemctl stop systemd-timesyncd >/dev/null 2>&1 || true
    systemctl disable systemd-timesyncd >/dev/null 2>&1 || true
    systemctl reset-failed "$service" >/dev/null 2>&1 || true
  fi
}

chrony_repair_service() {
  local service="$1"
  chrony_prepare_for_service_control "$service"
  if chrony_service_start "$service" >/dev/null 2>&1; then
    sleep 1
    chrony_service_running "$service"
    return
  fi

  case "$INIT_SYSTEM" in
    systemd) systemctl stop "$service" >/dev/null 2>&1 || true ;;
    openrc)  openrc_stop_service "$service" >/dev/null 2>&1 || true ;;
  esac
  pkill -9 chronyd >/dev/null 2>&1 || true
  rm -f /run/chrony/chronyd.pid >/dev/null 2>&1 || true
  chrony_service_start "$service" >/dev/null 2>&1 || return 1
  sleep 1
  chrony_service_running "$service"
}

sync_system_time_chrony() {
  require_root
  clear
  print_rect_title "同步系统时间" 46
  if ! has_cmd chronyc; then
    warn "未检测到 chrony，开始安装..."
    install_pkg chrony || { err "chrony 安装失败。"; pause; return 1; }
    local installed_service
    installed_service="$(chrony_service_name)"
    [ -n "$installed_service" ] && chrony_service_enable "$installed_service"
  fi
  has_cmd chronyc || { err "chrony 安装后仍未找到 chronyc，无法继续校时。"; pause; return 1; }

  local chrony_service
  chrony_service="$(chrony_service_name)"
  if [ -z "$chrony_service" ]; then
    err "chrony 已安装，但未找到可用服务（OpenRC 通常应为 chronyd）。"
    warn "当前可能是 Alpine/LXC 精简环境，缺少 chrony 的 OpenRC 服务脚本。"
    warn "如果这是 LXC 容器，请在宿主机校准时间，容器会跟随宿主机时间。"
    pause
    return 1
  fi

  if ! chrony_service_running "$chrony_service" || ! chronyc_tracking_ready; then
    warn "开始修复 chrony 服务状态..."
    if ! chrony_repair_service "$chrony_service"; then
      err "chrony 服务未能启动：${chrony_service}"
      warn "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
      chrony_service_status "$chrony_service"
      pause
      return 1
    fi
    chrony_service_enable "$chrony_service"
  fi

  if ! chronyc_tracking_ready; then
    err "chrony 服务已启动，但无法读取同步状态。"
    warn "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
    chrony_service_status "$chrony_service"
    pause
    return 1
  fi

  local step_out
  if step_out="$(chrony_timeout 5 chronyc -a makestep 2>&1)"; then
    ok "时间同步完成。"
  else
    warn "当前环境可能不允许容器主动校时，请在宿主机校准时间。"
    [ -n "$step_out" ] && ui_echo "$step_out"
  fi
  chrony_service_status "$chrony_service"
  pause
}

# ---------- 卸载 ----------

wireproxy_warp_environment_present() {
  [ -s /etc/wireguard/proxy.conf ] && return 0
  local_warp_socks_proxy_url >/dev/null 2>&1 && return 0
  if has_cmd pgrep && pgrep -x wireproxy >/dev/null 2>&1; then
    return 0
  fi
  return 1
}

print_wireproxy_cleanup_hint_if_present() {
  wireproxy_warp_environment_present || return 0
  echo ""
  warn "检测到外部安装的 WARP（WireProxy）仍在运行，如需一并卸载可执行："
  echo "  wget -N https://gitlab.com/fscarmen/warp/-/raw/main/menu.sh && bash menu.sh u"
}

_uninstall_core_runtime() {
  local keep_data="${1:-1}"
  if [ "$keep_data" = "1" ]; then
    sync_user_usage_counters || true
  fi
  remove_periodic_sync_cron || true
  remove_daily_maintenance_cron || true
  remove_user_watch_cron || true
  remove_log_maintain_cron || true
  remove_tg_agent_cron || true
  remove_upstream_refresh_cron || true
  rm -f "$UPSTREAM_TAG_CACHE_FILE" >/dev/null 2>&1 || true
  tg_stop_center_service || true
  sub_legacy_cleanup || true
  if [ "$keep_data" = "1" ]; then
    tg_mark_disabled_keep_config || true
  fi
  remove_all_singbox_service_units
  # 清理 Hysteria2 端口跳跃防火墙规则与开机自恢复服务
  if [ "$keep_data" != "1" ]; then
    hy2_hop_remove_all_from_meta 2>/dev/null || true
  fi
  # 清理官方包可能创建的系统用户/组
  if has_cmd deluser; then
    deluser --system sing-box >/dev/null 2>&1 || true
  else
    userdel sing-box >/dev/null 2>&1 || true
  fi
  if has_cmd delgroup; then
    delgroup --system sing-box >/dev/null 2>&1 || true
  else
    groupdel sing-box >/dev/null 2>&1 || true
  fi
  rm -f "$SINGBOX_BIN" "${SINGBOX_BIN}.bak" /usr/bin/sing-box "$SINGBOX_VERSION_STAMP" "$GRPCURL_BIN" >/dev/null 2>&1 || true
  rm -rf /var/tmp/sb-install.* /tmp/.sb_pkg_updated >/dev/null 2>&1 || true
  refresh_command_cache
  if pkg_installed sing-box || pkg_installed sing-box-beta; then
    case "$PKG_MANAGER" in
      apt)
        pkg_installed sing-box && apt-get purge -y sing-box >/dev/null 2>&1 || true
        pkg_installed sing-box-beta && apt-get purge -y sing-box-beta >/dev/null 2>&1 || true
        ;;
      apk)
        pkg_installed sing-box && apk del sing-box >/dev/null 2>&1 || true
        pkg_installed sing-box-beta && apk del sing-box-beta >/dev/null 2>&1 || true
        ;;
    esac
  fi
  refresh_command_cache
}

uninstall_singbox_keep_config() {
  require_root
  clear
  print_rect_title "卸载 sing-box" 46
  echo -e "  ${C}1.${NC} ${UI_TXT}仅卸载程序（保留配置与用户数据）${NC}"
  echo -e "  ${R}2.${NC} ${UI_TXT}彻底卸载并清空全部数据${NC}"
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  local mode
  read -r -p "  请选择卸载方式（回车返回）: " mode
  case "${mode:-}" in
    1)
      echo ""
      ask_confirm_yn "确认仅卸载 sing-box 程序并保留配置数据？[y/N]: " || return 0
      run_with_spinner "正在停止服务并卸载程序..." _uninstall_core_runtime 1
      ok "卸载完成，节点配置与用户数据已保留。"
      print_wireproxy_cleanup_hint_if_present
      pause
      ;;
    2)
      echo ""
      warn "彻底卸载将永久删除所有节点配置、用户与流量记录、TG 配置、日志、端口跳跃规则及本脚本。"
      ask_confirm_yes "输入 yes 确认彻底卸载（回车取消）: " || return 0
      run_with_spinner "正在清理服务、端口跳跃规则与全部数据..." _uninstall_core_runtime 0
      rm -rf /etc/sing-box /etc/sing-box-manager /var/lib/sing-box /var/log/sing-box \
             /var/lock/singbox-manager.lock /var/lock/singbox-tg-agent.lock /var/lock/singbox-tg-agent.lock.d \
             "$SB_SHORTCUT" "$SB_TARGET_SCRIPT" /root/sing-box.sh >/dev/null 2>&1 || true
      echo ""
      ok "已彻底卸载并清空所有文件，无需手动清理。"
      print_wireproxy_cleanup_hint_if_present
      exit 0
      ;;
    ""|0|q|Q) return 0 ;;
    *) warn "无效选择。"; sleep 1 ;;
  esac
}

install_and_uninstall_menu() {
  while true; do
    clear
    local page_title="安装与卸载" core_action_label="安装 sing-box"
    if singbox_command_exists; then
      page_title="更新与卸载"
      core_action_label="更新 sing-box"
    fi
    print_rect_title "$page_title" 46
    ui_thin_hr 46
    ui_kv_line "脚本版本" "${C}v${SCRIPT_VERSION}${NC}"
    singbox_status_summary
    ui_thin_hr 46
    echo ""
    echo -e "  ${C}1.${NC} ${UI_TXT}${core_action_label}${NC}"
    echo -e "  ${C}2.${NC} ${UI_TXT}更新脚本${NC}"
    echo -e "  ${R}3.${NC} ${UI_TXT}卸载 sing-box${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    local opt
    read -r -p "  请选择操作（回车返回）: " opt
    case "${opt:-}" in
      1) install_or_update_singbox || true ;;
      2) update_management_script || true ;;
      3) uninstall_singbox_keep_config || true ;;
      ""|0|q|Q) return 0 ;;
      *) warn "无效输入：$opt"; sleep 1 ;;
    esac
  done
}

# 清理旧版本留下的订阅服务与数据（订阅链接已于 v8.0.6 删除）；没有残留时什么也不做
sub_legacy_cleanup() {
  case "$INIT_SYSTEM" in
    systemd)
      if [ -f "/etc/systemd/system/${SUB_SERVICE}.service" ]; then
        systemctl stop "$SUB_SERVICE" >/dev/null 2>&1 || true
        systemctl disable "$SUB_SERVICE" >/dev/null 2>&1 || true
        rm -f "/etc/systemd/system/${SUB_SERVICE}.service" >/dev/null 2>&1 || true
        systemctl daemon-reload >/dev/null 2>&1 || true
      fi
      ;;
    openrc)
      if [ -f "/etc/init.d/${SUB_SERVICE}" ]; then
        openrc_stop_service "$SUB_SERVICE" >/dev/null 2>&1 || true
        openrc_disable_service "$SUB_SERVICE" default >/dev/null 2>&1 || true
        rm -f "/etc/init.d/${SUB_SERVICE}" >/dev/null 2>&1 || true
      fi
      ;;
  esac
  rm -f "$SUB_APP" >/dev/null 2>&1 || true
  rm -rf "$SUB_DIR" >/dev/null 2>&1 || true
  return 0
}
