#!/usr/bin/env bash

# ============================================================
# Sing-box Management System
# 由 build.sh 自动合并生成，请勿直接编辑此文件
# 源码位于 lib/ 与 py/ 目录
# ============================================================


# >>>>>>>>> BEGIN MODULE: 00_base.sh <<<<<<<<<<<
# ============================================================
# 模块: 00_base.sh
# 职责: 全局常量、颜色码、UI 基础函数、协议注册表、共享 jq 模板
# ============================================================

set -Eeuo pipefail

# -------------------- 版本 --------------------
SCRIPT_VERSION="8.0.5"

# -------------------- 路径常量 --------------------
CONFIG_FILE="/etc/sing-box/config.json"
SCRIPT_SELF="$(readlink -f "${BASH_SOURCE[0]:-$0}" 2>/dev/null || echo "${BASH_SOURCE[0]:-$0}")"
SB_TARGET_SCRIPT="/root/sb.sh"
SB_SHORTCUT="/usr/local/bin/s"
SINGBOX_RELEASE_REPO="Tangfffyx/sing-box"
SINGBOX_INSTALL_DIR="/usr/local/bin"
SINGBOX_BIN="${SINGBOX_INSTALL_DIR}/sing-box"
SINGBOX_VERSION_STAMP="/etc/sing-box/.installed_release"
GRPCURL_BIN="/usr/local/bin/grpcurl"
GRPCURL_PINNED_VERSION="1.9.3"
V2RAY_API_LISTEN="127.0.0.1:18080"
V2RAY_PROTO_V2RAY="/etc/sing-box/v2rayapi-v2ray.proto"
USER_WATCH_CRON_MARK="sb.sh --user-watch"
USER_WATCH_CRON_SCHEDULE="*/5 * * * *"
LOG_MAINTAIN_CRON_MARK="sb.sh --maintain-logs"
LOG_MAINTAIN_CRON_SCHEDULE="0 4 * * *"
TG_AGENT_CRON_MARK="sb.sh --tg-agent-sync"
TG_AGENT_CRON_SCHEDULE="* * * * *"
UPSTREAM_REFRESH_CRON_MARK="sb.sh --refresh-upstream"
UPSTREAM_REFRESH_CRON_SCHEDULE="47 3 * * *"
PERIODIC_SYNC_CRON_MARK="sb.sh --periodic-sync"
PERIODIC_SYNC_CRON_SCHEDULE="*/3 * * * *"
DAILY_MAINTENANCE_CRON_MARK="sb.sh --daily-maintenance"
DAILY_MAINTENANCE_CRON_SCHEDULE="47 4 * * *"
UPSTREAM_TAG_CACHE_FILE="/etc/sing-box-manager/.upstream-tag-cache"
UPSTREAM_TAG_CACHE_MAX_AGE_SECS=172800
UPSTREAM_TAG_REFRESH_INTERVAL_SECS=86400
SCRIPT_LOG_FILE="/var/log/sing-box/access.log"
LOG_MAX_BYTES=$((10 * 1024 * 1024))
USER_DB_FILE="/etc/sing-box-manager/user-manager.json"
META_FILE="/etc/sing-box-manager/meta.json"
TG_CONFIG_FILE="/etc/sing-box-manager/telegram.json"
TG_TASK_RECEIPTS_FILE="/etc/sing-box-manager/tg-task-receipts.json"
TG_CENTER_APP="/etc/sing-box-manager/tg-center-bot.py"
TG_CENTER_SERVICE="sb-tg-bot"
SUB_DIR="/etc/sing-box-manager/subscription"
SUB_TOKENS_FILE="${SUB_DIR}/tokens.json"
SUB_INDEX_FILE="${SUB_DIR}/index.json"
SUB_SERVER_FILE="${SUB_DIR}/server.json"
SUB_APP="/etc/sing-box-manager/sub-server.py"
SUB_SERVICE="sb-sub"
SUB_DEFAULT_PORT=25889
SB_LOCK_FILE="/var/lock/singbox-manager.lock"
TG_AGENT_LOCK_FILE="/var/lock/singbox-tg-agent.lock"

# 业务时区：使用 POSIX 固定东八区 CST-8（等价 Asia/Shanghai 且不依赖 tzdata 包），
# 确保无 tzdata 的精简 Alpine 与 Debian/Ubuntu 和 TG Python 端日期完全一致。
BUSINESS_TZ="CST-8"

# -------------------- 颜色（256色克制高级调色板） --------------------
B='\033[1;38;5;111m'         # 柔和蓝紫（分组标题）
G='\033[1;38;5;78m'          # 翠绿（运行中 / 已安装 / WARP）
R='\033[1;38;5;203m'         # 珊瑚红（危险操作 / 已停止）
Y='\033[1;38;5;214m'         # 琥珀黄（提醒 / 更新 / 告警）
C='\033[1;38;5;81m'          # 冰青高亮（编号 / 端口）
W='\033[1;97m'               # 纯白粗体
D='\033[38;5;244m'           # 高级冷灰（辅助文字 / 返回 / 未安装）
UI_TXT='\033[38;5;252m'      # 柔和亮白正文
UI_BAR='\033[48;5;24m\033[1;97m' # 深海靛蓝实底 + 纯白粗字（通栏顶栏）
NC='\033[0m'

# -------------------- 日志/UI 函数 --------------------
say()  { echo -e "  ${C}•${NC} $*"; }
ok()   { echo -e "  ${G}✓${NC} $*"; }
warn() { echo -e "  ${Y}!${NC} $*" >&2; }
err()  { echo -e "  ${R}✗${NC} $*" >&2; }
# 报错下方的灰色技术信息（供用户截图反馈排查，主句保持大白话）
tech_detail() { echo -e "    ${D}技术详情：$*${NC}" >&2; }
ui_error_friendly() {
  local summary="$1" advice="${2:-}" detail="${3:-}"
  err "$summary"
  [ -n "$advice" ] && echo -e "  ${Y}建议：${NC}${advice}" >&2
  if [ -n "$detail" ]; then
    tech_detail "$detail"
  fi
}
pause(){ read -r -n 1 -p "  按任意键继续..." || true; echo ""; }
# 返回码 2 表示用户主动回车/0 返回：直接返回，不提示也不暂停；其他失败照常暂停看报错
pause_unless_cancelled(){ [ "${1:-1}" -eq 2 ] || pause; }
ui_echo(){ printf '%b\n' "$*" >&2; }

ui_hr() {
  # 终端宽度自适应
  local term_cols width
  if [ -t 1 ] && [ -t 2 ] && command -v tput >/dev/null 2>&1; then
    term_cols="$(tput cols 2>/dev/null || echo 54)"
    width=$(( term_cols > 58 ? 58 : term_cols ))
    [ "$width" -lt 40 ] && width=40
  else
    width=54
  fi
  local line=""
  local i
  for ((i=0; i<width; i++)); do line+="─"; done
  printf '%b%s%b\n' "$D" "$line" "$NC"
}

# 摘要区统一细横线：2 格缩进 + 冷灰等宽细线（用于摘要带上下边界，宽度与内容/顶栏对齐）
ui_thin_hr() {
  local width="${1:-50}" line="" i
  for ((i=0; i<width; i++)); do line+="─"; done
  printf '  %b%s%b\n' "$D" "$line" "$NC"
}

ui_section() {
  printf '\n  %b%s%b\n' "$B" "$1" "$NC"
}

# 生成轻量可视化进度条（默认 10 格，如 ████░░░░░░）
ui_mini_bar() {
  local percent="${1:-0}" width="${2:-10}" filled empty
  [[ "$percent" =~ ^[0-9]+$ ]] || percent=0
  (( percent < 0 )) && percent=0
  (( percent > 100 )) && percent=100
  filled=$(( (percent * width + 50) / 100 ))
  (( filled > width )) && filled=$width
  empty=$(( width - filled ))
  local bar_f="" bar_e="" i
  for ((i=0; i<filled; i++)); do bar_f+="█"; done
  for ((i=0; i<empty; i++)); do bar_e+="░"; done
  printf '%s%s' "$bar_f" "$bar_e"
}

ui_step() {
  local cur="$1" total="$2" msg="$3"
  printf '  %b[%s/%s]%b %s\n' "$C" "$cur" "$total" "$NC" "$msg"
}

# 为耗时命令提供旋转进度提示 + 已用秒数，避免假死感。
# 非交互终端（如 cron/管道/测试）自动降级为直接执行，不输出控制字符。
run_with_spinner() {
  local label="$1"
  shift
  if [ ! -t 1 ] || [ ! -t 2 ]; then
    "$@"
    return $?
  fi

  local tmp_out pid rc start_ts now_ts elapsed tick=0
  local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  tmp_out="$(mktemp /tmp/sb-spin.XXXXXX)" || { "$@"; return $?; }
  start_ts="$(date +%s)"

  "$@" >"$tmp_out" 2>&1 &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    now_ts="$(date +%s)"
    elapsed=$((now_ts - start_ts))
    if [ "$elapsed" -gt 0 ]; then
      printf '\r  %b%s%b %s %b(%ds)%b\033[K' "$C" "${frames[$((tick % 10))]}" "$NC" "$label" "$D" "$elapsed" "$NC" >&2
    else
      printf '\r  %b%s%b %s\033[K' "$C" "${frames[$((tick % 10))]}" "$NC" "$label" >&2
    fi
    tick=$((tick + 1))
    sleep 0.12 2>/dev/null || sleep 1
  done

  if wait "$pid"; then
    rc=0
  else
    rc=$?
  fi
  now_ts="$(date +%s)"
  elapsed=$((now_ts - start_ts))
  printf '\r\033[K' >&2

  if [ "$rc" -eq 0 ]; then
    if [ "$elapsed" -ge 1 ]; then
      printf '  %b✓%b %s %b(%ds)%b\n' "$G" "$NC" "$label" "$D" "$elapsed" "$NC" >&2
    else
      printf '  %b✓%b %s\n' "$G" "$NC" "$label" >&2
    fi
  else
    printf '  %b✗%b %s\n' "$R" "$NC" "$label" >&2
    if [ -s "$tmp_out" ]; then
      tail -n 20 "$tmp_out" | sed 's/^/  /' >&2
    fi
  fi
  rm -f "$tmp_out" >/dev/null 2>&1 || true
  return "$rc"
}

param_echo() {
  local label="$1" value="$2"
  local k_pad
  k_pad="$(pad_display_text "${D}${label}${NC}" 12)"
  printf '  %b%b%s%b\n' "$k_pad" "$C" "$value" "$NC" >&2
}

# 统一信息卡片键值对行：2 格缩进 + 冷灰等宽标签 + 值（默认标签占 10 格，刚好容纳 4 个汉字 + 2 格间距）
ui_kv_line() {
  local label="$1" value="$2" width="${3:-10}"
  local k_pad
  k_pad="$(pad_display_text "${D}${label}${NC}" "$width")"
  printf '  %b%b\n' "$k_pad" "$value"
}

text_display_width() {
  local s="${1:-}"
  # 纯 awk 一次计算显示宽度（零子进程）：先剥离 ANSI 颜色码，再按 UTF-8 首字节区分 ASCII/多字节宽字符
  # 注：常见窄符号（─█░▸•✓✗—）与中文区分处理，确保表格和进度条严格对齐
  printf '%s' "$s" | LC_ALL=C awk '
    BEGIN { w = 0 }
    {
      gsub(/\033\[[0-9;]*[A-Za-z]/, "")
      gsub(/\\033\[[0-9;]*[A-Za-z]/, "")
      n = length($0)
      i = 1
      while (i <= n) {
        c = substr($0, i, 1)
        if (c >= " " && c <= "~") {
          w += 1
          i += 1
        } else {
          # UTF-8 多字节字符：判断首字节字节数
          b2 = substr($0, i, 2)
          b3 = substr($0, i, 3)
          if (b3 == "─" || b3 == "█" || b3 == "░" || b3 == "▸" || b3 == "•" || b3 == "✓" || b3 == "✗" || b3 == "—" || b3 == "│" || b3 == "╭" || b3 == "╮" || b3 == "╰" || b3 == "╯" || b3 == "▎" || b3 == "›" || b3 == "●" || b3 == "○" || b3 == "·" || b3 == "↑") {
            w += 1
            i += 3
          } else if (c >= "\360") {
            w += 2
            i += 4
          } else if (c >= "\340") {
            w += 2
            i += 3
          } else if (c >= "\300") {
            w += 1
            i += 2
          } else {
            i += 1
          }
        }
      }
    }
    END { print w }
  '
}

ui_flash_ok()   { _UI_FLASH_MSG="${G}✓${NC} $*"; }
ui_flash_warn() { _UI_FLASH_MSG="${Y}!${NC} $*"; }
ui_flash_info() { _UI_FLASH_MSG="${C}•${NC} $*"; }

pad_display_text() {
  local text="${1:-}"
  local target_width="${2:-0}"
  local current_width pad
  current_width="$(text_display_width "$text")"
  if [ "$current_width" -ge "$target_width" ]; then
    printf "%s" "$text"
    return 0
  fi
  pad=$((target_width - current_width))
  printf "%s%*s" "$text" "$pad" ""
}

print_rect_title() {
  local title="$1"
  local width="${2:-50}"
  local title_width pad left right blank
  title_width="$(text_display_width "$title")"
  if [ $((title_width + 8)) -gt "$width" ]; then
    width=$((title_width + 8))
  fi
  pad=$((width - title_width))
  left=$((pad / 2))
  right=$((pad - left))
  blank="$(printf '%*s' "$width" "")"

  printf '\n'
  printf '  %b%s%b\n' "$UI_BAR" "$blank" "$NC"
  printf '  %b%*s%s%*s%b\n' "$UI_BAR" "$left" "" "$title" "$right" "" "$NC"
  printf '  %b%s%b\n\n' "$UI_BAR" "$blank" "$NC"

  # 显示顶部状态条（如果有，展示一次后自动清空）
  if [ -n "${_UI_FLASH_MSG:-}" ]; then
    printf '  %b\n\n' "$_UI_FLASH_MSG"
    _UI_FLASH_MSG=""
  fi
}

table_compute_widths() {
  local sep="$1"
  shift
  local -a rows=("$@")
  local -a widths=()
  local row i w
  local -a cols=()
  for row in "${rows[@]}"; do
    IFS="$sep" read -r -a cols <<< "$row"
    for i in "${!cols[@]}"; do
      w="$(text_display_width "${cols[$i]}")"
      if [ -z "${widths[$i]:-}" ] || [ "$w" -gt "${widths[$i]}" ]; then
        widths[$i]="$w"
      fi
    done
  done
  local -a out=()
  for i in "${!widths[@]}"; do
    out+=("$((widths[$i] + 2))")
  done
  printf '%s\n' "${out[*]}"
}

table_print_row() {
  local widths_line="$1"
  shift
  local -a widths=()
  local -a cells=("$@")
  local i out=""
  read -r -a widths <<< "$widths_line"
  for i in "${!cells[@]}"; do
    out+="$(pad_display_text "${cells[$i]}" "${widths[$i]}")"
  done
  printf '%b\n' "$out"
}

# ====================================================
# 协议注册表 — 所有协议定义的唯一权威来源
# 新增协议：只需在此注册 + 写 builder + 写 exporter
# ====================================================
SUPPORTED_PROTOCOLS=(anytls hysteria2 vless-reality mieru shadowsocks tuic trojan socks vmess-ws vless-ws)
# 安装菜单对外展示的可安装协议（vmess-ws / vless-ws 暂缓，保留在 SUPPORTED_PROTOCOLS 中以兼容已有老节点）
INSTALLABLE_PROTOCOLS=(anytls hysteria2 vless-reality mieru shadowsocks tuic trojan socks)

declare -A PROTO_PREFIX=(
  [vless-reality]=reality
  [anytls]=anytls
  [hysteria2]=hy2
  [shadowsocks]=ss
  [trojan]=trojan
  [vmess-ws]=vmess-ws
  [vless-ws]=vless-ws
  [tuic]=tuic
  [mieru]=mieru
  [socks]=socks
)

declare -A PROTO_DESC=(
  [anytls]="推荐，轻量抗特征"
  [hysteria2]="推荐，UDP 加速 / 抗丢包"
  [vless-reality]="免域名 TCP"
  [shadowsocks]="SS2022，简单高速"
  [tuic]="QUIC 低延迟 UDP"
  [trojan]="经典 TLS，兼容性好"
  [mieru]="免证书，抗主动探测"
  [socks]="仅推荐落地机安装，供中转对接"
  [vmess-ws]="配合 CDN 使用"
  [vless-ws]="配合 CDN 使用"
)

declare -A PREFIX_TO_PROTO=()
for proto in "${SUPPORTED_PROTOCOLS[@]}"; do
  PREFIX_TO_PROTO["${PROTO_PREFIX[$proto]}"]="$proto"
done
unset proto

declare -A PROTO_TRANSPORT=(
  [vless-reality]=tcp
  [anytls]=tcp
  [hysteria2]=udp
  [shadowsocks]="tcp udp"
  [trojan]=tcp
  [vmess-ws]=tcp
  [vless-ws]=tcp
  [tuic]=udp
  [mieru]=tcp
  [socks]=tcp
)

# ====================================================
# 共享 jq 模板 — 消除跨模块重复定义
# 使用方式：echo "$json" | jq "${JQ_DETECT_PROTOCOL} ..."
# ====================================================
#
# 【项目标准】jq 多字段输出与 bash read 配合规范
# ----------------------------------------------------
# 当需要从 jq 输出中用 read 拆分多个字段，且任一字段可能为空时，
# 必须使用 \x01 (SOH) 作为分隔符，而不是 \t (@tsv)：
#
#   ✔ 正确：
#     jq -r '[...] | join("\u0001")' | {
#       IFS=$'\x01' read -r a b c d
#     }
#
#   ✘ 错误（已知 bug 源，v5.3.5 修复过）：
#     jq -r '[...] | @tsv' | {
#       IFS=$'\t' read -r a b c d   # 连续 tab 被折叠，空字段导致字段左移
#     }
#
# 原因：bash 默认 IFS 包含 tab，遇到连续 tab 会折叠为单个分隔符。
#       \x01 不在默认 IFS 中，连续 \x01 会严格保留空字段位置。
# ====================================================

# 协议检测：将 inbound 对象映射为协议标签（唯一定义）
JQ_DETECT_PROTOCOL='
def detect_protocol:
  if .type == "vless" and (.tls.reality.enabled // false) then "vless-reality"
  elif .type == "anytls" then "anytls"
  elif .type == "hysteria2" then "hysteria2"
  elif .type == "shadowsocks" then "shadowsocks"
  elif .type == "trojan" then "trojan"
  elif .type == "vmess" and ((.transport.type // "") == "ws") then "vmess-ws"
  elif .type == "vless" and ((.transport.type // "") == "ws") then "vless-ws"
  elif .type == "tuic" then "tuic"
  elif .type == "mieru" then "mieru"
  elif .type == "socks" then "socks"
  else ""
  end;
'

# auth_user 统一数组化（唯一定义，取代 8 处内联）
JQ_AUTH_USERS='
def auth_users_array:
  if (.auth_user? == null) then []
  elif ((.auth_user | type) == "array") then .auth_user
  else [ .auth_user ]
  end;
'

# node_part 提取（唯一定义）
JQ_NODE_PART='
def node_part($s):
  if ($s | contains("@")) then ($s | split("@")[0]) else $s end;
'

# 协议排序索引：将 tag/node_key 映射为排序序号（唯一定义）
# 静态回退版本（供 Bash 3 / tests/reliability.sh 使用）
JQ_PROTOCOL_SORT='
def protocol_sort_index($tag):
  if ($tag | startswith("anytls-")) then 0
  elif ($tag | startswith("hy2-")) then 1
  elif ($tag | startswith("reality-")) then 2
  elif ($tag | startswith("mieru-")) then 3
  elif ($tag | startswith("ss-")) then 4
  elif ($tag | startswith("tuic-")) then 5
  elif ($tag | startswith("trojan-")) then 6
  elif ($tag | startswith("socks-")) then 7
  elif ($tag | startswith("vmess-ws-")) then 8
  elif ($tag | startswith("vless-ws-")) then 9
  else 99
  end;
'

# 组合：常用 jq 前缀（包含所有共享定义）
JQ_SHARED="${JQ_DETECT_PROTOCOL}${JQ_AUTH_USERS}${JQ_NODE_PART}${JQ_PROTOCOL_SORT}"

# 由注册表派生排序定义，覆盖上面作为 bash 3 回退保留的静态版本；
# 新增协议只需改 SUPPORTED_PROTOCOLS/PROTO_PREFIX，排序自动跟随。
# 注意：这段必须在 JQ_SHARED= 之后，tests/reliability.sh 在 bash 3 下只截取
# JQ_DETECT_PROTOCOL 到 JQ_SHARED 之间的静态定义，不会执行到这里。
{
  _jq_sort_lines=('def protocol_sort_index($tag):')
  _jq_sort_i=0
  for _jq_sort_proto in "${SUPPORTED_PROTOCOLS[@]}"; do
    _jq_sort_prefix="${PROTO_PREFIX[$_jq_sort_proto]}"
    if [ "$_jq_sort_i" -eq 0 ]; then _jq_sort_kw='if'; else _jq_sort_kw='elif'; fi
    _jq_sort_lines+=("  ${_jq_sort_kw} (\$tag | startswith(\"${_jq_sort_prefix}-\")) then ${_jq_sort_i}")
    _jq_sort_i=$((_jq_sort_i + 1))
  done
  _jq_sort_lines+=('  else 99' '  end;')
  JQ_PROTOCOL_SORT="$(printf '%s\n' "${_jq_sort_lines[@]}")"
  JQ_SHARED="${JQ_DETECT_PROTOCOL}${JQ_AUTH_USERS}${JQ_NODE_PART}${JQ_PROTOCOL_SORT}"
  unset _jq_sort_lines _jq_sort_i _jq_sort_proto _jq_sort_prefix _jq_sort_kw
}

# ====================================================
# 节点排序基础设施 — bash 层面的协议排序
# 所有需要按协议排序的地方统一调用这些函数
# ====================================================

# 返回 node key 的排序序号（00-06，未知为 99）
node_protocol_sort_key() {
  local key="$1"
  local i=0 prefix
  for proto in "${SUPPORTED_PROTOCOLS[@]}"; do
    prefix="${PROTO_PREFIX[$proto]}"
    if [[ "$key" == "${prefix}-"* ]]; then
      printf '%02d' "$i"
      return 0
    fi
    i=$((i+1))
  done
  printf '99'
}

# 从 stdin 读取 node key，按协议顺序排序后输出
sort_node_keys_by_protocol() {
  while IFS= read -r key; do
    [ -z "$key" ] && continue
    printf '%s\t%s\n' "$(node_protocol_sort_key "$key")" "$key"
  done | sort -t$'\t' -k1,1 -k2,2 | cut -f2
}

# 从 stdin 读取 SOH(\x01) 分隔行，按指定字段的协议顺序排序
# 保留旧函数名以兼容已有调用；用法：some_command | sort_tsv_by_protocol 1
sort_tsv_by_protocol() {
  local field="${1:-1}"
  while IFS= read -r line; do
    [ -z "$line" ] && continue
    local fval
    fval="$(echo "$line" | cut -d$'\x01' -f"$field")"
    printf '%s\t%s\n' "$(node_protocol_sort_key "$fval")" "$line"
  done | sort -t$'\t' -k1,1 | cut -f2-
}

# >>>>>>>>> END MODULE: 00_base.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 01_utils.sh <<<<<<<<<<<
# ============================================================
# 模块: 01_utils.sh
# 职责: 通用工具函数（无业务逻辑依赖）
# ============================================================

require_root() {
  if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    err "请使用 root 运行此脚本。"
    exit 1
  fi
}

has_cmd() { command -v "$1" >/dev/null 2>&1; }

make_disk_tmp_dir() {
  local prefix="${1:-sb-install}" base="/var/tmp" tmp_dir
  mkdir -p "$base" 2>/dev/null || base="/tmp"
  tmp_dir="$(mktemp -d "${base}/${prefix}.XXXXXX")" || return 1
  echo "$tmp_dir"
}

random_b64_password() {
  local bytes="${1:-16}" value
  value="$(openssl rand -base64 "$bytes" 2>/dev/null || true)"
  if [ -z "$value" ]; then
    value="$(head -c "$bytes" /dev/urandom 2>/dev/null | openssl base64 -A 2>/dev/null || true)"
  fi
  [ -n "$value" ] && echo "$value"
}

# 生成 URL 安全的随机密码（仅含字母与数字，避免 / + = @ : 截断通用链接或对接串）
random_url_safe_password() {
  local length="${1:-16}" value="" chunk
  while [ "${#value}" -lt "$length" ]; do
    chunk="$(openssl rand -base64 $((length * 2)) 2>/dev/null | tr -dc 'A-Za-z0-9' || true)"
    if [ -z "$chunk" ]; then
      chunk="$(head -c $((length * 4)) /dev/urandom 2>/dev/null | tr -dc 'A-Za-z0-9' || true)"
    fi
    [ -n "$chunk" ] || break
    value="${value}${chunk}"
  done
  [ "${#value}" -ge "$length" ] && printf '%s\n' "${value:0:$length}"
}

# URL 解码（纯 awk 实现，兼容 %XX 编码与未编码的存量字符串）
url_decode() {
  printf '%s' "${1:-}" | LC_ALL=C awk '
    BEGIN {
      for (i = 0; i < 256; i++) ord[sprintf("%02X", i)] = sprintf("%c", i)
    }
    {
      s = $0
      out = ""
      n = length(s)
      i = 1
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "%" && i + 2 <= n) {
          hex = toupper(substr(s, i + 1, 2))
          if (hex in ord) {
            out = out ord[hex]
            i += 3
            continue
          }
        }
        out = out c
        i += 1
      }
      printf "%s", out
    }
  '
}

run_with_timeout() {
  local seconds="$1"
  shift
  if has_cmd timeout; then
    timeout "$seconds" "$@"
  else
    "$@"
  fi
}

download_file() {
  local url="$1" output="$2" connect_timeout="${3:-20}" retry_count="${4:-3}" label="${5:-正在下载}"
  if [ ! -t 1 ] || [ ! -t 2 ]; then
    curl -fsSL --connect-timeout "$connect_timeout" --speed-limit 1024 --speed-time 20 --retry "$retry_count" "$url" -o "$output" >/dev/null 2>&1
    return $?
  fi

  local total tmp_err curl_pid rc size prev_size=0 speed=0 tick=0
  printf '\r  %b⠋%b %s（连接中...）\033[K' "$C" "$NC" "$label" >&2
  total="$(download_file_total_bytes "$url" "$connect_timeout")"
  tmp_err="$(mktemp /tmp/sb-download-err.XXXXXX)" || return 1
  rm -f "$output" >/dev/null 2>&1 || true

  curl -fsSL --connect-timeout "$connect_timeout" --speed-limit 1024 --speed-time 20 --retry "$retry_count" "$url" -o "$output" 2>"$tmp_err" &
  curl_pid=$!
  while kill -0 "$curl_pid" 2>/dev/null; do
    size="$(file_size_bytes "$output")"
    if [ "$size" -ge "$prev_size" ]; then
      speed=$((size - prev_size))
    else
      speed=0
    fi
    prev_size="$size"
    print_download_progress "$size" "$total" "$tick" "$speed" "$label"
    tick=$((tick + 1))
    sleep 1
  done

  if wait "$curl_pid"; then
    rc=0
  else
    rc=$?
  fi

  clear_download_progress
  if [ "$rc" -eq 0 ]; then
    size="$(file_size_bytes "$output")"
    printf '  %b✓%b %s 完成 %b(%s)%b\n' "$G" "$NC" "$label" "$D" "$(format_download_bytes "$size")" "$NC" >&2
  else
    printf '  %b✗%b %s 失败（网络中断、超时或传输过慢，请稍后重试）\n' "$R" "$NC" "$label" >&2
    if [ -s "$tmp_err" ]; then
      sed 's/^/  /' "$tmp_err" >&2
    fi
  fi
  rm -f "$tmp_err" >/dev/null 2>&1 || true
  return "$rc"
}

download_file_total_bytes() {
  local url="$1" connect_timeout="${2:-20}" total
  [ "$connect_timeout" -gt 5 ] && connect_timeout=5
  total="$(curl -fsSIL --connect-timeout "$connect_timeout" --max-time 8 "$url" 2>/dev/null \
    | awk 'tolower($1) == "content-length:" {gsub(/\r/,"",$2); n=$2} END {if (n ~ /^[0-9]+$/) print n}')" || true
  echo "${total:-0}"
}

file_size_bytes() {
  local file="$1" size
  [ -f "$file" ] || { echo 0; return 0; }
  size="$(stat -c '%s' "$file" 2>/dev/null || wc -c < "$file" 2>/dev/null || echo 0)"
  size="${size//[[:space:]]/}"
  [[ "$size" =~ ^[0-9]+$ ]] || size=0
  echo "$size"
}

format_download_bytes() {
  local bytes="${1:-0}"
  awk -v b="$bytes" 'BEGIN {
    if (b >= 1073741824) printf "%.1f GB", b / 1073741824;
    else if (b >= 1048576) printf "%.1f MB", b / 1048576;
    else if (b >= 1024) printf "%.1f KB", b / 1024;
    else printf "%d B", b;
  }'
}

print_download_progress() {
  local size="${1:-0}" total="${2:-0}" tick="${3:-0}" speed="${4:-0}" label="${5:-正在下载}" width=22
  local percent filled empty bar="" i speed_txt="" eta_txt=""
  if [[ "$speed" =~ ^[0-9]+$ ]] && [ "$speed" -gt 0 ]; then
    speed_txt="  $(format_download_bytes "$speed")/s"
    # 计算 ETA（预计剩余时间）
    if [[ "$total" =~ ^[0-9]+$ ]] && [ "$total" -gt 0 ] && [ "$size" -lt "$total" ]; then
      local remaining eta_sec
      remaining=$((total - size))
      eta_sec=$((remaining / speed))
      if [ "$eta_sec" -gt 0 ]; then
        eta_txt="  剩余 ${eta_sec}s"
      fi
    fi
  fi
  if [[ "$total" =~ ^[0-9]+$ ]] && [ "$total" -gt 0 ]; then
    percent=$((size * 100 / total))
    [ "$percent" -gt 100 ] && percent=100
    filled=$((percent * width / 100))
    empty=$((width - filled))
    for ((i=0; i<filled; i++)); do bar+="█"; done
    for ((i=0; i<empty; i++)); do bar+="░"; done
    printf '\r  %b%s%b [%b%s%b] %3d%%  %s / %s%s%s\033[K' \
      "$C" "$label" "$NC" "$G" "$bar" "$NC" "$percent" \
      "$(format_download_bytes "$size")" "$(format_download_bytes "$total")" "$speed_txt" "$eta_txt" >&2
  else
    local frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    local elapsed_txt=""
    [ "${tick:-0}" -gt 0 ] && elapsed_txt="  已用 ${tick}s"
    printf '\r  %b%s%b %s  %s%s%s\033[K' \
      "$C" "${frames[$((tick % 10))]}" "$NC" "$label" "$(format_download_bytes "$size")" "$speed_txt" "$elapsed_txt" >&2
  fi
}

clear_download_progress() {
  printf '\r\033[K' >&2
}

now_ms() {
  local value
  value="$(date +%s%3N 2>/dev/null || true)"
  if [[ "$value" =~ ^[0-9]{13,}$ ]]; then
    echo "$value"
    return 0
  fi
  value="$(date +%s 2>/dev/null || true)"
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    echo $((value * 1000))
  else
    echo 0
  fi
}

# ---------- 包管理器 / init 系统检测 ----------

detect_pkg_manager() {
  if has_cmd apt-get; then echo "apt"
  elif has_cmd apk;   then echo "apk"
  else                     echo "unknown"
  fi
}
PKG_MANAGER="$(detect_pkg_manager)"

detect_init_system() {
  if has_cmd systemctl && systemctl --version >/dev/null 2>&1; then echo "systemd"
  elif has_cmd rc-service; then echo "openrc"
  else                          echo "unknown"
  fi
}
INIT_SYSTEM="$(detect_init_system)"

# ---------- 包管理抽象 ----------

pkg_installed() {
  case "$PKG_MANAGER" in
    apt) [ "$(dpkg-query -W -f='${db:Status-Status}' "$1" 2>/dev/null || true)" = "installed" ] ;;
    apk) apk info -e "$1" >/dev/null 2>&1 ;;
    *)   return 1 ;;
  esac
}

pkg_update_once() {
  local stamp="/tmp/.sb_pkg_updated"
  [ -f "$stamp" ] && return 0
  case "$PKG_MANAGER" in
    apt)
      [ "${_PKG_INSTALL_QUIET:-0}" = "1" ] || say "更新包索引..."
      if [ "${_PKG_INSTALL_QUIET:-0}" = "1" ]; then
        apt-get update -y >/dev/null 2>&1
      else
        apt-get update -y
      fi
      ;;
    apk)
      [ "${_PKG_INSTALL_QUIET:-0}" = "1" ] || say "更新包索引..."
      if [ "${_PKG_INSTALL_QUIET:-0}" = "1" ]; then
        apk update -q >/dev/null 2>&1
      else
        apk update -q
      fi
      ;;
  esac
  touch "$stamp"
}

install_pkg() {
  local pkg="$1"
  pkg_installed "$pkg" && return 0
  pkg_update_once
  [ "${_PKG_INSTALL_QUIET:-0}" = "1" ] || say "安装依赖: $pkg"
  case "$PKG_MANAGER" in
    apt)
      if [ "${_PKG_INSTALL_QUIET:-0}" = "1" ]; then
        apt-get install -y "$pkg" >/dev/null 2>&1 || { err "依赖安装失败：$pkg"; return 1; }
      else
        apt-get install -y "$pkg"
      fi
      ;;
    apk)
      if [ "${_PKG_INSTALL_QUIET:-0}" = "1" ]; then
        apk add -q "$pkg" >/dev/null 2>&1 || { err "依赖安装失败：$pkg"; return 1; }
      else
        apk add -q "$pkg"
      fi
      ;;
    *)   err "不支持的包管理器，请手动安装: $pkg"; return 1 ;;
  esac
}

# 保留旧名以避免遗漏调用
install_pkg_apt() { install_pkg "$@"; }
apt_update_once()  { pkg_update_once; }

# ---------- 服务检测 ----------

singbox_service_active() {
  case "$INIT_SYSTEM" in
    systemd) has_cmd systemctl && systemctl is-active --quiet sing-box 2>/dev/null ;;
    openrc)  rc-service sing-box status >/dev/null 2>&1 ;;
    *)       return 1 ;;
  esac
}

generate_random_alpha_path() {
  local s
  s="$(openssl rand -base64 32 2>/dev/null | tr -dc 'A-Za-z' | head -c 7 || true)"
  [ ${#s} -ge 7 ] || s="$(head -c 32 /dev/urandom 2>/dev/null | tr -dc 'A-Za-z' | head -c 7 || echo "xBqLmRt")"
  echo "/${s:0:7}"
}

normalize_ws_path() {
  local p="${1:-}"
  if [ -z "$p" ]; then
    generate_random_alpha_path
    return 0
  fi
  [[ "$p" != /* ]] && p="/$p"
  echo "$p"
}

# （get_public_ip 已迁移至下方统一实现，支持并行竞速与 meta.json 缓存）

local_warp_socks_proxy_url() {
  local proxy_file="/etc/wireguard/proxy.conf"
  local port
  [ -s "$proxy_file" ] || return 1
  port="$(awk -F: '/^[[:space:]]*BindAddress[[:space:]]*=/{gsub(/[[:space:]]/,"",$NF); print $NF; exit}' "$proxy_file" 2>/dev/null || true)"
  [ -n "$port" ] || port="40000"
  has_cmd ss || return 1
  ss -nltp 2>/dev/null | awk -v p=":${port}" '$4 ~ p {found=1} END {exit !found}' || return 1
  echo "socks5h://127.0.0.1:${port}"
}

curl_maybe_warp() {
  local proxy tmp_file
  proxy="$(local_warp_socks_proxy_url 2>/dev/null || true)"
  if [ -n "$proxy" ]; then
    tmp_file="$(mktemp /tmp/sb-curl-warp.XXXXXX)" || {
      curl --proxy "$proxy" "$@" || curl "$@"
      return $?
    }
    if curl --proxy "$proxy" "$@" > "$tmp_file"; then
      cat "$tmp_file"
      rm -f "$tmp_file" >/dev/null 2>&1 || true
      return 0
    fi
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    curl "$@"
  else
    curl "$@"
  fi
}

parse_plus_selections() {
  local s="$1"
  local -A seen=()
  local out=()
  local x
  # 容错：同时支持 +、逗号、空格作为分隔符，自动去重与去空白
  s="$(printf '%s' "$s" | tr ',， ' '+++')"
  IFS='+' read -ra parts <<< "$s"
  for x in "${parts[@]}"; do
    x="${x//[[:space:]]/}"
    [ -z "$x" ] && continue
    if [ -z "${seen[$x]:-}" ]; then
      out+=("$x")
      seen[$x]=1
    fi
  done
  printf "%s\n" "${out[@]}"
}

trim_ws() {
  local v="${1:-}"
  v="${v#"${v%%[![:space:]]*}"}"
  v="${v%"${v##*[![:space:]]}"}"
  printf '%s' "$v"
}

# 格式化主机地址供 URI 使用：IPv6 自动加中括号
format_host_for_uri() {
  local host="${1:-}"
  if [[ "$host" == *:* ]] && [[ "$host" != \[*\] ]]; then
    printf '[%s]' "$host"
  else
    printf '%s' "$host"
  fi
}

# 统一公网 IP 获取：同一次会话复用内存缓存；首次获取实时多源并行竞速，失败再回退 meta.json 兜底
# 参数：$1=force（传 1 忽略内存缓存强制重查）
get_public_ip() {
  local force="${1:-0}"
  if [ "$force" != "1" ] && [ -n "${_CACHED_PUBLIC_IP:-}" ] && [ "$_CACHED_PUBLIC_IP" != "IP" ]; then
    echo "$_CACHED_PUBLIC_IP"
    return 0
  fi

  local tmp_dir ip=""
  tmp_dir="$(mktemp -d /tmp/sb-ip-race.XXXXXX 2>/dev/null || true)"
  if [ -n "$tmp_dir" ] && [ -d "$tmp_dir" ]; then
    (curl -fsS4 --max-time 3 --connect-timeout 2 https://api.ipify.org 2>/dev/null > "${tmp_dir}/1" || true) &
    local p1=$!
    (curl -fsS4 --max-time 3 --connect-timeout 2 https://ifconfig.me 2>/dev/null > "${tmp_dir}/2" || true) &
    local p2=$!
    (curl -fsS4 --max-time 3 --connect-timeout 2 https://icanhazip.com 2>/dev/null > "${tmp_dir}/3" || true) &
    local p3=$!

    local waited=0 f cand
    while [ "$waited" -lt 30 ]; do
      for f in "${tmp_dir}/1" "${tmp_dir}/2" "${tmp_dir}/3"; do
        if [ -s "$f" ]; then
          cand="$(tr -d ' \t\r\n' < "$f" 2>/dev/null || true)"
          if [[ "$cand" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
            ip="$cand"
            break 2
          fi
        fi
      done
      if ! kill -0 "$p1" 2>/dev/null && ! kill -0 "$p2" 2>/dev/null && ! kill -0 "$p3" 2>/dev/null; then
        break
      fi
      sleep 0.1 2>/dev/null || sleep 1
      waited=$((waited + 1))
    done
    kill "$p1" "$p2" "$p3" 2>/dev/null || true
    wait "$p1" "$p2" "$p3" 2>/dev/null || true
    rm -rf "$tmp_dir" 2>/dev/null || true
  fi

  # 若 IPv4 全失败，再尝试一次 IPv6
  if [ -z "$ip" ]; then
    ip="$(curl -fsS --max-time 3 --connect-timeout 2 https://api64.ipify.org 2>/dev/null | tr -d ' \t\r\n' || true)"
  fi

  if [ -n "$ip" ]; then
    _CACHED_PUBLIC_IP="$ip"
    if declare -F meta_load >/dev/null 2>&1 && declare -F meta_save >/dev/null 2>&1 && has_cmd jq; then
      local meta_json
      meta_json="$(meta_load 2>/dev/null || echo '{}')"
      meta_json="$(printf '%s' "$meta_json" | jq --arg ip "$ip" '.public_ip = $ip' 2>/dev/null || true)"
      [ -n "$meta_json" ] && meta_save "$meta_json" >/dev/null 2>&1 || true
    fi
    echo "$ip"
  elif [ -s "${META_FILE:-}" ] && has_cmd jq; then
    local cached_ip
    cached_ip="$(jq -r '.public_ip // ""' "$META_FILE" 2>/dev/null || true)"
    if [ -n "$cached_ip" ] && [ "$cached_ip" != "null" ] && [ "$cached_ip" != "IP" ]; then
      _CACHED_PUBLIC_IP="$cached_ip"
      echo "$cached_ip"
    else
      echo "IP"
    fi
  else
    echo "IP"
  fi
}

# 带 spinner 获取公网 IP，并把结果写入父 shell 的 _CACHED_PUBLIC_IP
ensure_public_ip_cached() {
  local force="${1:-0}"
  if [ "$force" != "1" ] && [ -n "${_CACHED_PUBLIC_IP:-}" ] && [ "$_CACHED_PUBLIC_IP" != "IP" ]; then
    return 0
  fi
  local ip_out_file
  ip_out_file="$(mktemp /tmp/sb-ip-out.XXXXXX)" || { _CACHED_PUBLIC_IP="$(get_public_ip "$force")"; return 0; }
  # 写入临时文件再读回父 shell（避免 run_with_spinner 子进程丢变量）
  _write_public_ip_to_file() {
    get_public_ip "$1" > "$2"
  }
  if [ -t 1 ] && [ -t 2 ]; then
    run_with_spinner "正在获取服务器公网 IP..." _write_public_ip_to_file "$force" "$ip_out_file" || true
  else
    _write_public_ip_to_file "$force" "$ip_out_file" || true
  fi
  local fetched
  fetched="$(tr -d ' \t\r\n' < "$ip_out_file" 2>/dev/null || true)"
  rm -f "$ip_out_file" 2>/dev/null || true
  [ -n "$fetched" ] && _CACHED_PUBLIC_IP="$fetched" || _CACHED_PUBLIC_IP="IP"
}

ask_confirm_yes() {
  local prompt="${1:-输入 yes 确认继续（直接回车取消）: }"
  [[ "$prompt" == "  "* ]] || prompt="  ${prompt}"
  local ans
  printf '%s' "$prompt" >&2
  read -r ans || ans=""
  [[ "${ans,,}" == "yes" ]]
}

ask_confirm_yn() {
  local prompt="${1:-确认继续？[y/N]: }"
  [[ "$prompt" == "  "* ]] || prompt="  ${prompt}"
  local ans
  printf '%s' "$prompt" >&2
  read -r ans || ans=""
  [[ "$ans" =~ ^[Yy]$ ]]
}

ask_confirm_default_yes() {
  local prompt="${1:-是否继续？[Y/n]: }"
  [[ "$prompt" == "  "* ]] || prompt="  ${prompt}"
  local ans
  printf '%s' "$prompt" >&2
  read -r ans || ans=""
  [[ -z "$ans" || "$ans" =~ ^[Yy]$ ]]
}

# 规范化用户输入日期（支持 YYYY-M-D、YYYY-MM-DD、YYYY/M/D 等，合法时输出补零后的 YYYY-MM-DD）
normalize_ymd_date() {
  local value
  value="$(trim_ws "${1:-}")"
  value="${value//\//-}"
  [[ "$value" =~ ^[0-9]{4}-[0-9]{1,2}-[0-9]{1,2}$ ]] || return 1
  awk -v value="$value" '
    function leap(y) { return (y % 4 == 0 && (y % 100 != 0 || y % 400 == 0)) }
    function dim(y, m) {
      if (m == 2) return leap(y) ? 29 : 28
      if (m == 4 || m == 6 || m == 9 || m == 11) return 30
      return 31
    }
    BEGIN {
      split(value, a, "-")
      y = a[1] + 0; m = a[2] + 0; d = a[3] + 0
      if (y < 1 || m < 1 || m > 12 || d < 1 || d > dim(y, m)) exit 1
      printf "%04d-%02d-%02d\n", y, m, d
    }
  '
}

is_valid_ymd_date() {
  local value="${1:-}"
  [[ "$value" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || return 1
  normalize_ymd_date "$value" >/dev/null
}

# 零开销 UUID 生成：优先直接读取 Linux 内核 /proc/sys/kernel/random/uuid，避免反复启动 sing-box 主程序
generate_uuid_fast() {
  if [ -r /proc/sys/kernel/random/uuid ]; then
    local u
    read -r u < /proc/sys/kernel/random/uuid 2>/dev/null || u=""
    if [ -n "$u" ]; then
      printf '%s\n' "$u"
      return 0
    fi
  fi
  if has_cmd uuidgen; then
    uuidgen | tr '[:upper:]' '[:lower:]'
    return 0
  fi
  sing-box generate uuid
}

is_valid_port() {
  local v="$1"
  [[ "$v" =~ ^[0-9]+$ ]] || return 1
  [ "$v" -ge 1 ] && [ "$v" -le 65535 ]
}

ask_port_or_return() {
  local prompt="$1" default="$2" outvar="$3"
  [[ "$prompt" == "  "* ]] || prompt="  ${prompt}"
  local val
  while true; do
    read -r -p "$prompt" val || return 1
    if [ "$val" = "0" ] || [ "${val,,}" = "q" ]; then
      return 1
    fi
    if [ -z "$val" ]; then
      val="$default"
    fi
    if is_valid_port "$val"; then
      printf -v "$outvar" '%s' "$val"
      return 0
    fi
    warn "端口无效（请输入 1-65535，回车默认 ${default}，输入 0 返回）"
  done
}

json_is_object() {
  local s="${1:-}"
  [ -n "$s" ] && printf '%s' "$s" | jq -e 'type=="object"' >/dev/null 2>&1
}

backup_corrupt_json_file() {
  local path="$1" ts backup
  [ -s "$path" ] || return 0
  ts="$(date +%Y%m%d_%H%M%S)"
  backup="${path}.corrupt.${ts}"
  if [ ! -e "$backup" ]; then
    if cp -a "$path" "$backup" 2>/dev/null; then
      warn "检测到文件格式损坏，已自动备份到：${backup}" >&2
      return 0
    else
      err "检测到文件格式损坏，但自动备份失败（请检查磁盘空间或权限）：${path}" >&2
      return 1
    fi
  fi
}

atomic_write_json_file() {
  local target="$1" json="$2" label="${3:-数据文件}"
  local dir tmp_file
  if [ -z "$json" ] || ! printf '%s' "$json" | jq -e 'type == "object"' >/dev/null 2>&1; then
    err "${label}内容为空或格式无效，已放弃写入以保护现有数据。"
    return 1
  fi
  dir="$(dirname "$target")"
  mkdir -p "$dir" || return 1
  chmod 700 "$dir" 2>/dev/null || true
  tmp_file="$(mktemp "${target}.tmp.XXXXXX")" || return 1
  if printf '%s\n' "$json" | jq . > "$tmp_file" && [ -s "$tmp_file" ]; then
    chmod 600 "$tmp_file" 2>/dev/null || true
    if ! mv -f "$tmp_file" "$target"; then
      err "${label}写入失败：${target}"
      rm -f "$tmp_file" >/dev/null 2>&1 || true
      return 1
    fi
    chmod 600 "$target" 2>/dev/null || true
    return 0
  fi
  rm -f "$tmp_file" >/dev/null 2>&1 || true
  err "${label}格式无效，已放弃写入。"
  return 1
}

format_traffic_auto() {
  local bytes="${1:-0}"
  awk -v b="$bytes" 'BEGIN {
    if (b < 1024*1024*1024) printf("%.1f MB", b/1024/1024);
    else if (b < 1024*1024*1024*1024) printf("%.1f GB", b/1024/1024/1024);
    else printf("%.1f TB", b/1024/1024/1024/1024);
  }'
}

format_bytes_human() { format_traffic_auto "$@"; }

reset_day_text() {
  case "${1:-0}" in
    0|"") echo "不重置" ;;
    32) echo "月底" ;;
    *) echo "${1}号" ;;
  esac
}

expire_text() {
  local v="${1:-}"
  [ -n "$v" ] && [ "$v" != "0" ] && echo "$v" || echo "永久"
}

parse_traffic_to_bytes() {
  local raw="${1:-}" normalized num unit sign=1
  normalized="$(printf '%s' "$raw" | tr '[:upper:]' '[:lower:]' | tr -d ' ')"
  if [[ "$normalized" == -* ]]; then
    sign=-1
    normalized="${normalized#-}"
  fi
  if [[ ! "$normalized" =~ ^([0-9]+(\.[0-9])?)(mb|gb|tb)$ ]]; then
    return 1
  fi
  num="${BASH_REMATCH[1]}"
  unit="${BASH_REMATCH[3]}"
  awk -v n="$num" -v u="$unit" -v s="$sign" 'BEGIN {
    if (u == "mb") printf "%.0f", s * n * 1048576;
    else if (u == "gb") printf "%.0f", s * n * 1073741824;
    else if (u == "tb") printf "%.0f", s * n * 1099511627776;
    else exit 1;
  }'
}

is_valid_user_name() {
  local u="${1:-}"
  [[ -n "$u" ]] || return 1
  [[ "$u" =~ ^[A-Za-z0-9._-]+$ ]] || return 1
  [[ "$u" != *"@"* ]] || return 1
  [[ "$u" != *"/"* ]] || return 1
  [[ "$u" != *":"* ]] || return 1
  [[ "$u" != *" "* ]] || return 1
}

user_node_part() {
  local name="${1:-}"
  if [[ "$name" == *"@"* ]]; then
    echo "${name%%@*}"
  else
    echo "$name"
  fi
}

user_business_name() {
  local name="${1:-}"
  if [[ "$name" == *"@"* ]]; then
    echo "${name#*@}"
  else
    echo "admin"
  fi
}

node_user_name() {
  local node_key="$1" username="$2"
  if [ "$username" = "admin" ]; then
    echo "$node_key"
  else
    echo "${node_key}@${username}"
  fi
}

# >>>>>>>>> END MODULE: 01_utils.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 10_config.sh <<<<<<<<<<<
# ============================================================
# 模块: 10_config.sh
# 职责: 配置文件加载/校验/应用/回滚/重启服务
# 依赖: 00_base.sh, 01_utils.sh
# ============================================================

config_min_template() {
  cat <<'JSON'
{
  "log": {"level": "info", "output": "/var/log/sing-box/access.log", "timestamp": true},
  "inbounds": [],
  "outbounds": [
    {"type": "direct", "tag": "direct"},
    {"type": "block", "tag": "reject"}
  ],
  "route": {"rules": [], "final": "reject"},
  "experimental": {"cache_file": {"enabled": true}}
}
JSON
}

config_normalize() {
  local json="$1"
  if [ -z "$json" ]; then
    json="$(config_min_template)"
  fi
  echo "$json" | jq '
    if type != "object" then
      {
        "log": {"level":"info","output":"/var/log/sing-box/access.log","timestamp":true},
        "inbounds": [],
        "outbounds": [
          {"type":"direct","tag":"direct"},
          {"type":"block","tag":"reject"}
        ],
        "route": {"rules": [], "final": "reject"}
      }
    else . end
    | .log = (.log // {"level":"info","output":"/var/log/sing-box/access.log","timestamp":true})
    | .inbounds = (.inbounds // [])
    | .outbounds = (.outbounds // [])
    | .route = (.route // {"rules": [], "final": "reject"})
    | .route.rules = (.route.rules // [])
    | .route.final = "reject"
    | if (.route.rule_set? == null) then .
      else
        .route.rule_set = (
          (.route.rule_set | if type == "array" then . else [.] end)
          | map(
              if ((.type // "") == "remote" and (((.tag // "") | startswith("warp-geosite-")) or ((.tag // "") | startswith("relay-geosite-")))) then
                .format = (.format // "binary")

              else .
              end
            )
          | reduce .[] as $rs ({seen:{}, out:[]};
              ($rs.tag // "") as $tag
              | if $tag == "" then
                  .out += [$rs]
                elif (.seen[$tag] == null) then
                  .seen[$tag] = (.out | length)
                  | .out += [$rs]
                else
                  .out[.seen[$tag]] = $rs
                end
            )
          | .out
        )
      end
    | .experimental = (.experimental // {})
    | .experimental.cache_file = (.experimental.cache_file // {})
    | .experimental.cache_file.enabled = true
    | if (.outbounds | any((.tag // "")=="direct")) then . else .outbounds += [{"type":"direct","tag":"direct"}] end
    | if (.outbounds | any((.tag // "")=="reject")) then . else .outbounds += [{"type":"block","tag":"reject"}] end
  ' | config_migrate_114

}

# Canonical 1.14 format. Preserve custom download detours and direct dialer options.
config_migrate_114() {
  jq '
    . as $root
    | def client($tag):
        ([$root.outbounds[]? | select(.tag == $tag)][0]) as $out
        | if $out.type == "direct" and ($out | del(.type,.tag) | length) == 0
          then {version:2} else {version:2,detour:$tag} end;
    .route.rule_set |= (if . == null then . else map(
      if .type == "remote" then
        if (.http_client? == null) then
          .http_client = (if (.download_detour // "") != "" then client(.download_detour)
            elif ($root.http_clients // [] | length) > 0 or ($root.route.default_http_client // "") != "" then null
            else client(if ($root.route.final // "reject") == "reject" then "direct" else $root.route.final end) end)
        else . end
        | del(.download_detour)
        | if .http_client == null then del(.http_client)
          elif (.http_client|type) == "object" and (.http_client.detour // "") != "" then
            .http_client as $c | client($c.detour) as $base
            | if $base.detour? == null then .http_client |= del(.detour) else . end
          else . end
      else . end) end)
    | if .route.rule_set == null then del(.route.rule_set) else . end
    | [.outbounds[]? | select(.type == "block") | .tag] as $blocks
    | .route.rules |= map(walk(if type == "object" and .outbound? != null
        then .outbound as $o | if ($blocks|index($o)) != null then del(.outbound) | .action="reject" else . end
        else . end))
    | .outbounds |= map(select(.type != "block"))
    | del(.route.final)
    | .route.rules = ([.route.rules[]? | select(. != {action:"reject"})] + [{action:"reject"}])
  '
}

config_load() {
  if [ -s "$CONFIG_FILE" ]; then
    if jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null 2>&1; then
      config_normalize "$(cat "$CONFIG_FILE")"
      return 0
    fi
    backup_corrupt_json_file "$CONFIG_FILE"
  fi
  config_min_template | config_migrate_114
}

config_ensure_exists() {
  mkdir -p /etc/sing-box
  chmod 700 /etc/sing-box 2>/dev/null || true
  if [ ! -e "$CONFIG_FILE" ]; then
    atomic_write_json_file "$CONFIG_FILE" "$(config_min_template | config_migrate_114)" "节点配置" || return 1
    return 0
  fi

  if [ ! -s "$CONFIG_FILE" ] || ! jq -e 'type == "object"' "$CONFIG_FILE" >/dev/null 2>&1; then
    if [ -s "$CONFIG_FILE" ]; then
      backup_corrupt_json_file "$CONFIG_FILE" || true
    fi
    err "节点配置文件已损坏，为保护现有节点，已停止自动重置。"
    tech_detail "请检查 $CONFIG_FILE，或从同目录 .corrupt.* / .bak 备份恢复"
    return 1
  fi
}

ensure_manager_file_permissions() {
  mkdir -p /etc/sing-box "$(dirname "$USER_DB_FILE")" "$(dirname "$META_FILE")"
  chmod 700 /etc/sing-box "$(dirname "$USER_DB_FILE")" "$(dirname "$META_FILE")" 2>/dev/null || true
  [ -e "$CONFIG_FILE" ] && chmod 600 "$CONFIG_FILE" 2>/dev/null || true
  [ -e "$USER_DB_FILE" ] && chmod 600 "$USER_DB_FILE" 2>/dev/null || true
  [ -e "$META_FILE" ] && chmod 600 "$META_FILE" 2>/dev/null || true
}

check_config_or_print() {
  local sb_bin=""
  if [ -n "${SINGBOX_BIN:-}" ] && [ -x "$SINGBOX_BIN" ]; then
    sb_bin="$SINGBOX_BIN"
  elif has_cmd sing-box; then
    sb_bin="sing-box"
  else
    err "未找到 sing-box，请先安装。"
    return 1
  fi
  if [ ! -f "$CONFIG_FILE" ]; then
    err "未找到配置文件：$CONFIG_FILE"
    return 1
  fi
  if "$sb_bin" check -c "$CONFIG_FILE" >/dev/null 2>&1; then
    return 0
  fi
  err "配置检查未通过。"; tech_detail "${sb_bin} check -c $CONFIG_FILE"
  "$sb_bin" check -c "$CONFIG_FILE" 2>&1 | sed 's/^/  /'
  return 1
}

openrc_service_exists() {
  local service="$1"
  [ -e "/etc/init.d/$service" ] || rc-service -e "$service" >/dev/null 2>&1
}

openrc_service_enabled() {
  local service="$1" runlevel="${2:-default}"
  rc-update show "$runlevel" 2>/dev/null | awk -v svc="$service" '$1 == svc {found=1} END {exit !found}'
}

openrc_enable_service() {
  local service="$1" runlevel="${2:-default}"
  openrc_service_enabled "$service" "$runlevel" && return 0
  rc-update add "$service" "$runlevel"
}

openrc_disable_service() {
  local service="$1" runlevel="${2:-default}"
  openrc_service_enabled "$service" "$runlevel" || return 0
  rc-update del "$service" "$runlevel"
}

openrc_service_running() {
  local service="$1"
  rc-service "$service" status >/dev/null 2>&1
}

openrc_start_service() {
  local service="$1"
  openrc_service_running "$service" && return 0
  rc-service "$service" start
}

openrc_stop_service() {
  local service="$1"
  openrc_service_running "$service" || return 0
  rc-service "$service" stop
}

# HUP 会在原进程中重建实例；这里明确重启并验证新的进程，兼顾升级与计费代次。
singbox_process_token() {
  local pid stat boot
  case "$INIT_SYSTEM" in
    systemd) pid="$(systemctl show sing-box -p MainPID --value 2>/dev/null)" || return 1 ;;
    openrc) pid="$(cat /run/sing-box.pid 2>/dev/null)" || return 1 ;;
    *) return 1 ;;
  esac
  [[ "$pid" =~ ^[1-9][0-9]*$ ]] || return 1
  stat="$(cat "/proc/$pid/stat" 2>/dev/null)" || return 1
  # comm 字段可以包含空格及括号；删到最后一个右括号后再取 starttime。
  stat="${stat##*) }"
  stat="$(printf '%s\n' "$stat" | awk '{print $20}')"
  [[ "$stat" =~ ^[0-9]+$ ]] || return 1
  boot="$(cat /proc/sys/kernel/random/boot_id 2>/dev/null)" || return 1
  printf '%s:%s:%s\n' "$boot" "$pid" "$stat"
}

_sb_short_sleep() {
  sleep 0.2 2>/dev/null || sleep 1
}

wait_singbox_ready() {
  local old_token="${1:-}" token="" last_token="" stable=0 attempt api_enabled
  api_enabled="$(jq -r '.experimental.v2ray_api.stats.enabled // false' "$CONFIG_FILE")" || return 1
  for ((attempt=0; attempt<60; attempt++)); do
    token="$(singbox_process_token 2>/dev/null)" || token=""
    if singbox_service_active && [ -n "$token" ] && [ "$token" != "$old_token" ]; then
      if [ "$api_enabled" != true ] || query_v2ray_api_uptime >/dev/null 2>&1; then
        if [ "$token" = "$last_token" ]; then stable=$((stable + 1)); else stable=1; fi
        last_token="$token"
        [ "$stable" -ge 2 ] && return 0
      else
        stable=0
      fi
    else
      stable=0
    fi
    _sb_short_sleep
  done
  err "sing-box 未能在规定时间内正常启动。"; tech_detail "服务未就绪或流量统计接口不可用"
  return 1
}

# 热重载就绪检测：HUP 在原进程内重建实例，PID 不变但统计 API 会短暂重启并归零 uptime
wait_singbox_reloaded() {
  local old_uptime="${1:-}" attempt api_enabled new_uptime
  api_enabled="$(jq -r '.experimental.v2ray_api.stats.enabled // false' "$CONFIG_FILE")" || return 1
  _sb_short_sleep
  for ((attempt=0; attempt<30; attempt++)); do
    if singbox_service_active; then
      if [ "$api_enabled" != true ]; then
        return 0
      fi
      if new_uptime="$(query_v2ray_api_uptime 2>/dev/null)" && [[ "$new_uptime" =~ ^[0-9]+$ ]]; then
        if [ -z "$old_uptime" ] || ! [[ "$old_uptime" =~ ^[0-9]+$ ]] || [ "$old_uptime" -lt 2 ] || [ "$new_uptime" -lt "$old_uptime" ] || [ "$attempt" -ge 3 ]; then
          return 0
        fi
      fi
    fi
    _sb_short_sleep
  done
  return 1
}

reload_or_restart_singbox_safe() {
  check_config_or_print || return 1
  local old_token quiet="${_RESTART_SINGBOX_QUIET_OK:-0}" force_restart="${_CONFIG_FORCE_RESTART:-0}"
  old_token="$(singbox_process_token 2>/dev/null)" || old_token=""

  # 常规配置变更且服务运行中：优先热重载（HUP），提速显著；失败自动兜底重启
  if [ "$force_restart" != "1" ] && [ -n "$old_token" ] && singbox_service_active; then
    local old_uptime="" reloaded=0
    old_uptime="$(query_v2ray_api_uptime 2>/dev/null || true)"
    case "$INIT_SYSTEM" in
      systemd)
        if systemctl reload sing-box >/dev/null 2>&1; then
          reloaded=1
        fi
        ;;
      openrc)
        local pid=""
        pid="$(cat /run/sing-box.pid 2>/dev/null || true)"
        if [[ "$pid" =~ ^[1-9][0-9]*$ ]] && kill -HUP "$pid" >/dev/null 2>&1; then
          reloaded=1
        fi
        ;;
    esac
    if [ "$reloaded" -eq 1 ] && wait_singbox_reloaded "$old_uptime"; then
      [ "$quiet" = "1" ] || ok "sing-box 已热重载并通过运行检查。"
      return 0
    fi
  fi

  case "$INIT_SYSTEM" in
    systemd) systemctl restart sing-box >/dev/null 2>&1 || return 1 ;;
    openrc) rc-service sing-box restart >/dev/null 2>&1 || return 1 ;;
    *) err "无法识别系统的服务管理方式，无法重启 sing-box。"; tech_detail "需要 systemd 或 OpenRC"; return 1 ;;
  esac
  wait_singbox_ready "$old_token" || return 1
  [ "$quiet" = "1" ] || ok "sing-box 已重启并通过运行检查。"
  return 0
}

enable_now_singbox_safe() {
  local quiet="${_SINGBOX_ENABLE_QUIET_OK:-0}"
  if ! check_config_or_print; then
    err "配置有误，已阻止启动 sing-box，请先修复配置。"
    return 1
  fi
  case "$INIT_SYSTEM" in
    systemd)
      systemctl enable sing-box >/dev/null 2>&1 || return 1
      systemctl start sing-box >/dev/null 2>&1 || return 1
      sleep 1
      systemctl is-active --quiet sing-box 2>/dev/null || return 1
      ;;
    openrc)
      openrc_enable_service sing-box default >/dev/null 2>&1 || return 1
      openrc_start_service sing-box >/dev/null 2>&1 || return 1
      sleep 1
      openrc_service_running sing-box || return 1
      ;;
    *)
      err "无法识别系统的服务管理方式，无法启动 sing-box。"; tech_detail "需要 systemd 或 OpenRC"
      return 1
      ;;
  esac
  [ "$quiet" = "1" ] || ok "sing-box 已启用自启并启动。"
}

with_manager_lock() {
  local _lock_fd _rc=0

  # 并发保护：通过 _CONFIG_LOCK_HELD 哨兵防止重入死锁
  if [ "${_CONFIG_LOCK_HELD:-0}" = "1" ]; then
    if "$@"; then return 0; else return $?; fi
  fi

  if ! has_cmd flock; then
    err "缺少必要组件 flock，已停止保存以保护配置。"; tech_detail "Debian/Ubuntu：apt install -y util-linux；Alpine：apk add flock"
    return 1
  fi

  mkdir -p "$(dirname "$SB_LOCK_FILE")" 2>/dev/null || true

  # 注意：exec 行的尾部重定向是永久作用于当前 shell 的，不能写成
  # `exec {_lock_fd}>"$SB_LOCK_FILE" 2>/dev/null`（会把整个 shell 的
  # stderr 永久关闭到 /dev/null，后续 err/warn/read -p 提示全丢失）。
  # 必须用命令组 { ... } 2>/dev/null，把重定向锚定在组作用域内。
  if { exec {_lock_fd}>"$SB_LOCK_FILE"; } 2>/dev/null; then
    local _lock_acquired=0 _lock_start _lock_now _lock_elapsed=0 _lock_shown=0 _lock_tick=0
    local _lock_timeout="${_MANAGER_LOCK_TIMEOUT:-30}"
    local _lock_frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
    if flock -n "$_lock_fd"; then
      _lock_acquired=1
    else
      _lock_start="$(date +%s)"
      while true; do
        if flock -n "$_lock_fd"; then
          _lock_acquired=1
          break
        fi
        _lock_now="$(date +%s)"
        _lock_elapsed=$((_lock_now - _lock_start))
        if [ "$_lock_elapsed" -ge "$_lock_timeout" ]; then
          break
        fi
        if [ "$_lock_elapsed" -ge 2 ] && [ -t 1 ] && [ -t 2 ]; then
          printf '\r%b%s%b 另一项操作正在保存配置，已等待 %ds…\033[K' \
            "$C" "${_lock_frames[$((_lock_tick % 10))]}" "$NC" "$_lock_elapsed" >&2
          _lock_shown=1
          _lock_tick=$((_lock_tick + 1))
        fi
        sleep 0.15 2>/dev/null || sleep 1
      done
      if [ "$_lock_shown" -eq 1 ]; then
        printf '\r\033[K' >&2
      fi
    fi

    if [ "$_lock_acquired" -eq 1 ]; then
      _CONFIG_LOCK_HELD=1
      if "$@"; then _rc=0; else _rc=$?; fi
      _CONFIG_LOCK_HELD=0
      { exec {_lock_fd}>&-; } 2>/dev/null || true
    else
      { exec {_lock_fd}>&-; } 2>/dev/null || true
      err "等待管理锁超时（${_lock_timeout}秒），可能有另一项操作或后台同步正在进行，请稍后重试。"
      _rc=1
    fi
  else
    err "无法创建管理锁：$SB_LOCK_FILE，未执行写入。"
    _rc=1
  fi
  return $_rc
}

config_apply() {
  with_manager_lock _config_apply_body "$@"
}

config_apply_no_usage_sync() {
  _CONFIG_SKIP_USAGE_SYNC=1 config_apply "$@"
}

# 配套提交 config + meta：先 config_apply 后 meta_save，meta_save 失败时回滚 config。
# 用法：config_and_meta_apply <config_json> <meta_json>
# 环境变量 _CONFIG_APPLY_QUIET_OK / _CONFIG_SKIP_USAGE_SYNC 透传给内部 config_apply。
# 整个流程在同一把 with_manager_lock 内执行，避免并发会话在 config 已写、meta 未写的间隙插入修改。
config_and_meta_apply() {
  with_manager_lock _config_and_meta_apply_body "$@"
}

_config_and_meta_apply_body() {
  local config_json="$1" meta_json="$2"
  local old_config
  old_config="$(config_load 2>/dev/null)" || old_config='{}'
  # _config_apply_body 直接调用（持锁状态下 sentinel 会让 config_apply wrapper 走 fast path，
  # 但直接调 body 更清晰，省一次条件判断）
  _config_apply_body "$config_json" || return 1
  if ! meta_save "$meta_json"; then
    err "节点附加信息保存失败，正在恢复原配置..."
    if ! _CONFIG_APPLY_QUIET_OK=1 _CONFIG_SKIP_USAGE_SYNC=1 _config_apply_body "$old_config"; then
      err "恢复原配置也失败了，节点信息可能不一致。"; tech_detail "请检查 $CONFIG_FILE 和 $META_FILE"
    fi
    return 1
  fi
}

_config_apply_body() {
  local json="$1"
  local normalized
  normalized="$(config_normalize "$json")"

  if ! echo "$normalized" | jq -e 'type=="object"' >/dev/null 2>&1; then
    err "生成的配置格式有误，已放弃保存。"; tech_detail "config is not a JSON object"
    return 1
  fi

  if ! echo "$normalized" | jq -e '
    (.route.final // "") as $final
    | ($final == "" or ([.outbounds[]? | (.tag // "")] | index($final) != null))
  ' >/dev/null 2>&1; then
    err "配置检查未通过，已放弃保存。"; tech_detail "route.final 指向的 outbound 不存在"
    return 1
  fi

  # 统一安全收口：任何配置提交路径写盘前，都按锁内最新用户库强制过滤已停用/到期/超额用户
  if declare -F user_db_exists >/dev/null 2>&1 && user_db_exists && declare -F filter_disabled_auth_users >/dev/null 2>&1; then
    normalized="$(filter_disabled_auth_users "$normalized" "$(user_db_load)")" || {
      err "应用用户权限状态失败，已放弃本次配置写入。"
      return 1
    }
  fi

  if [ "${_CONFIG_FORCE_RESTART:-0}" != "1" ] && [ -s "$CONFIG_FILE" ] && singbox_service_active; then
    if [ "$(printf '%s' "$normalized" | jq -Sc .)" = "$(jq -Sc . "$CONFIG_FILE")" ]; then
      return 0
    fi
  fi
  if [ "${_CONFIG_SKIP_USAGE_SYNC:-0}" != "1" ]; then
    sync_user_usage_counters || return 1
  fi

  local tmp_file
  tmp_file="$(mktemp "${CONFIG_FILE}.tmp.XXXXXX")" || {
    err "创建临时配置文件失败。"
    return 1
  }

  echo "$normalized" | jq . > "$tmp_file" || {
    err "配置格式整理失败，已放弃保存。"
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    return 1
  }

  if ! has_cmd sing-box; then
    err "未找到 sing-box，无法校验配置。"
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    return 1
  fi

  if ! sing-box check -c "$tmp_file" >/dev/null 2>&1; then
    local _check_err
    _check_err="$(sing-box check -c "$tmp_file" 2>&1 | head -n 6)"
    err "新配置未通过 sing-box 校验，已保留原配置，当前服务不受影响。"
    warn "建议：检查刚输入的端口、域名或规则参数是否正确。"
    [ -n "$_check_err" ] && printf '%s\n' "$_check_err" | sed "s/^/  /" >&2
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    return 1
  fi

  local ts backup prev_tmp
  ts="$(date +%Y%m%d_%H%M%S)"
  backup="/etc/sing-box/config.json.bak.fail.$ts"
  prev_tmp="$(mktemp "${CONFIG_FILE}.prev.XXXXXX")" || {
    err "创建回滚临时文件失败。"
    rm -f "$tmp_file" >/dev/null 2>&1 || true
    return 1
  }
  chmod 600 "$prev_tmp" 2>/dev/null || true

  if [ -f "$CONFIG_FILE" ]; then
    if ! cp -a "$CONFIG_FILE" "$prev_tmp"; then
      err "无法备份原配置，已放弃保存。"; tech_detail "$CONFIG_FILE → $prev_tmp"
      rm -f "$tmp_file" "$prev_tmp" >/dev/null 2>&1 || true
      return 1
    fi
  else
    if ! : > "$prev_tmp"; then
      err "无法创建备份文件，已放弃保存。"; tech_detail "$prev_tmp"
      rm -f "$tmp_file" "$prev_tmp" >/dev/null 2>&1 || true
      return 1
    fi
  fi

  mv -f "$tmp_file" "$CONFIG_FILE" || {
    err "配置文件写入失败。"; tech_detail "$CONFIG_FILE"
    rm -f "$tmp_file" "$prev_tmp" >/dev/null 2>&1 || true
    return 1
  }
  chmod 600 "$CONFIG_FILE" 2>/dev/null || true

  if [ -t 1 ] && [ -t 2 ] && [ "${_RESTART_SINGBOX_QUIET_OK:-0}" != "1" ]; then
    if run_with_spinner "正在重启 sing-box 服务并等待就绪..." reload_or_restart_singbox_safe; then
      case "$INIT_SYSTEM" in
        systemd) systemctl enable sing-box >/dev/null 2>&1 || true ;;
        openrc)  openrc_enable_service sing-box default >/dev/null 2>&1 || true ;;
      esac
      rm -f "$prev_tmp" >/dev/null 2>&1 || true
      ls -1t /etc/sing-box/config.json.bak.fail.* 2>/dev/null | tail -n +2 | xargs rm -f -- 2>/dev/null || true
      [ "${_CONFIG_APPLY_QUIET_OK:-0}" = "1" ] || ok "配置已生效。"
      return 0
    fi
  elif _RESTART_SINGBOX_QUIET_OK=1 reload_or_restart_singbox_safe; then
    case "$INIT_SYSTEM" in
      systemd) systemctl enable sing-box >/dev/null 2>&1 || true ;;
      openrc)  openrc_enable_service sing-box default >/dev/null 2>&1 || true ;;
    esac
    rm -f "$prev_tmp" >/dev/null 2>&1 || true
    # 自动清理旧备份，保留最近 1 个
    ls -1t /etc/sing-box/config.json.bak.fail.* 2>/dev/null | tail -n +2 | xargs rm -f -- 2>/dev/null || true
    [ "${_CONFIG_APPLY_QUIET_OK:-0}" = "1" ] || ok "配置已生效。"
    return 0
  fi

  err "新配置启动失败，正在自动恢复原配置..."
  if [ -f "$prev_tmp" ] && [ -s "$prev_tmp" ]; then
    cp -a "$prev_tmp" "$backup" || warn "出错的配置未能另存备份。"
    if ! cp -a "$prev_tmp" "$CONFIG_FILE"; then
      err "自动恢复原配置失败，sing-box 可能仍在使用出错的配置。"; tech_detail "手动恢复：cp $prev_tmp $CONFIG_FILE"
      return 1
    fi
    tech_detail "出错的配置已另存：$backup"
  else
    cp -a "$CONFIG_FILE" "$backup" 2>/dev/null || true
    warn "没有可恢复的原配置。"; tech_detail "出错的配置已另存：$backup"
  fi
  rm -f "$prev_tmp" >/dev/null 2>&1 || true
  if ! reload_or_restart_singbox_safe; then
    err "恢复原配置后 sing-box 仍未能启动，当前可能无法正常使用。"
    case "$INIT_SYSTEM" in
      systemd) tech_detail "手动启动：systemctl start sing-box" ;;
      openrc)  tech_detail "手动启动：rc-service sing-box start" ;;
    esac
    tech_detail "出错的配置备份：$backup"
  fi
  return 1
}

config_reset() {
  config_apply "$(config_min_template)"
}

init_manager_env() {
  # 幂等哨兵：首次执行后标记，避免菜单循环重复跑 require_root/has_cmd/磁盘读
  [ "${_MANAGER_ENV_READY:-0}" = "1" ] && return 0
  if [ "${EUID:-$(id -u)}" -ne 0 ]; then
    err "请使用 root 运行此脚本。"
    return 1
  fi
  has_cmd jq || { err "缺少必要组件 jq，请先在「安装与卸载」中安装或更新 sing-box。"; return 1; }
  has_cmd curl || { err "缺少必要组件 curl，请先在「安装与卸载」中安装或更新 sing-box。"; return 1; }
  has_cmd openssl || { err "缺少必要组件 openssl，请先在「安装与卸载」中安装或更新 sing-box。"; return 1; }
  has_cmd sing-box || { err "未找到 sing-box，请先安装。"; return 1; }
  local core_version
  core_version="$(sing-box version | awk '/^sing-box version / {print $3; exit}')"
  version_ge "$core_version" "1.14.0" || { err "当前 sing-box 版本过旧，请先在「更新与卸载」中更新 sing-box。"; return 1; }
  [ "$INIT_SYSTEM" = "unknown" ] && { err "无法识别系统的服务管理方式，本脚本仅支持 systemd 或 OpenRC。"; return 1; }
  config_ensure_exists || return 1
  ensure_manager_file_permissions
  _MANAGER_ENV_READY=1
}

# >>>>>>>>> END MODULE: 10_config.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 20_protocol.sh <<<<<<<<<<<
# ============================================================
# 模块: 20_protocol.sh
# 职责: 协议构建器、TLS 域名选择、证书生成
# 依赖: 00_base.sh (协议注册表), 01_utils.sh
# ============================================================

# ---------- 协议 entry key 映射（基于注册表，取代 6 处 case） ----------

entry_key_prefix_by_type() {
  local proto="$1"
  local prefix="${PROTO_PREFIX[$proto]:-}"
  if [ -z "$prefix" ]; then return 1; fi
  echo "$prefix"
}

entry_key_from_parts() {
  local proto="$1" port="$2"
  local prefix
  prefix="$(entry_key_prefix_by_type "$proto")" || return 1
  echo "${prefix}-${port}"
}

entry_key_to_protocol_label() {
  local key="$1"
  # 从 entry_key 提取 prefix 并查注册表
  local prefix
  for prefix in "${!PREFIX_TO_PROTO[@]}"; do
    if [[ "$key" == "${prefix}-"* ]]; then
      echo "${PREFIX_TO_PROTO[$prefix]}"
      return 0
    fi
  done
  echo "unknown"
}

entry_key_to_port() {
  echo "$1" | awk -F- '{print $NF}'
}

# ---------- TLS 证书 ----------

ensure_self_signed_cert() {
  local cn="$1" crt_path="$2" key_path="$3"
  mkdir -p "$(dirname "$crt_path")" || return 1
  openssl req -x509 -newkey ec:<(openssl ecparam -name prime256v1) \
    -keyout "$key_path" -out "$crt_path" -days 36500 -nodes -subj "/CN=${cn}" >/dev/null 2>&1 || return 1
  [ -s "$crt_path" ] && [ -s "$key_path" ]
}

# 自签证书（按 <前缀>-<端口> 命名，如 hy2-443.crt）：设置 _TLS_CRT/_TLS_KEY，失败返回 1。
# AnyTLS/Trojan/TUIC/Hysteria2 共用同一套逻辑，证书文件一眼能看出属于哪个节点。
tls_cert_for_prefix() {
  local prefix="$1" port="$2" sni="$3"
  _TLS_CRT="/etc/sing-box/${prefix}-${port}.crt"
  _TLS_KEY="/etc/sing-box/${prefix}-${port}.key"
  ensure_self_signed_cert "$sni" "$_TLS_CRT" "$_TLS_KEY"
}

generate_reality_keypair_auto() {
  local out priv pub
  out="$(sing-box generate reality-keypair 2>/dev/null || true)"
  priv="$(printf '%s\n' "$out" | awk -F': *' '/PrivateKey/ {print $2; exit}')"
  pub="$(printf '%s\n' "$out" | awk -F': *' '/PublicKey/ {print $2; exit}')"
  if [ -n "$priv" ] && [ -n "$pub" ]; then
    printf '%s\t%s\n' "$priv" "$pub"
    return 0
  fi
  return 1
}

# ---------- TLS 域名选择 ----------

get_tls_domain_candidates() {
  cat <<'EOF_TLS'
assets.adobedtm.com
lpcdn.lpsnmedia.net
s.go-mpulse.net
d0.m.awsstatic.com
a0.awsstatic.com
devblogs.microsoft.com
ds-aksb-a.akamaihd.net
tag.demandbase.com
electronics.sony.com
tag-logger.demandbase.com
d3agakyjgjv5i8.cloudfront.net
ms-python.gallerycdn.vsassets.io
img-prod-cms-rt-microsoft-com.akamaized.net
cdn.bizible.com
store-images.s-microsoft.com
catalog.gamepass.com
www.nvidia.com
mscom.demdex.net
drivers.amd.com
azure.microsoft.com
downloadmirror.intel.com
prod.us-east-1.ui.gcr-chat.marketing.aws.dev
r.bing.com
www.intel.com
ms-vscode.gallerycdn.vsassets.io
rum.hlx.page
www.tesla.com
ts2.tc.mm.bing.net
res-1.cdn.office.net
cdn-dynmedia-1.microsoft.com
EOF_TLS
}

benchmark_tls_domain_ms() {
  local domain="$1" t1 t2
  t1="$(now_ms)"
  run_with_timeout 1 openssl s_client -connect "${domain}:443" -servername "$domain" </dev/null >/dev/null 2>&1 || return 1
  t2="$(now_ms)"
  if [[ "$t1" =~ ^[0-9]+$ ]] && [[ "$t2" =~ ^[0-9]+$ ]] && [ "$t2" -ge "$t1" ]; then
    echo $((t2 - t1))
  else
    echo 999
  fi
}

# 自签证书协议（AnyTLS/Hysteria2/TUIC/Trojan）无需真实握手，随机秒选一个主流大厂域名即可
random_pick_tls_domain() {
  local -a candidates=()
  mapfile -t candidates < <(get_tls_domain_candidates)
  local total=${#candidates[@]}
  if [ "$total" -eq 0 ]; then
    echo "www.icloud.com"
    return 0
  fi
  echo "${candidates[$((RANDOM % total))]}"
}

# Reality 专用：并行测速挑选真实握手最快的推荐域名（~1.5s 出结果）
auto_pick_tls_domain() {
  local best_domain="" best_ms=999999 ms domain tmp_dir
  local -a candidates=()
  local -a pids=()
  mapfile -t candidates < <(get_tls_domain_candidates)
  # 随机抽取 8 个域名并行测速
  local total=${#candidates[@]}
  if [ "$total" -gt 8 ]; then
    local -a sampled=()
    local -a indices=()
    while [ ${#sampled[@]} -lt 8 ]; do
      local r=$((RANDOM % total))
      local dup=0 idx
      for idx in "${indices[@]}"; do
        [ "$idx" -eq "$r" ] && { dup=1; break; }
      done
      [ $dup -eq 0 ] && { sampled+=("${candidates[$r]}"); indices+=("$r"); }
    done
    candidates=("${sampled[@]}")
  fi

  tmp_dir="$(mktemp -d /tmp/sb-sni-bench.XXXXXX)" || return 1
  local i=0
  for domain in "${candidates[@]}"; do
    [ -n "$domain" ] || continue
    i=$((i + 1))
    (
      local d_ms
      d_ms="$(benchmark_tls_domain_ms "$domain" 2>/dev/null || true)"
      if [ -n "$d_ms" ] && [[ "$d_ms" =~ ^[0-9]+$ ]]; then
        printf '%s\t%s\n' "$d_ms" "$domain" > "${tmp_dir}/${i}"
      fi
    ) &
    pids+=("$!")
  done
  for p in "${pids[@]}"; do
    wait "$p" 2>/dev/null || true
  done

  local f line
  for f in "${tmp_dir}"/*; do
    [ -s "$f" ] || continue
    IFS=$'\t' read -r ms domain < "$f" || continue
    if [[ "$ms" =~ ^[0-9]+$ ]] && [ "$ms" -lt "$best_ms" ]; then
      best_ms="$ms"
      best_domain="$domain"
    fi
  done
  rm -rf "$tmp_dir" 2>/dev/null || true

  [ -n "$best_domain" ] || return 1
  printf '%s\t%s\n' "$best_domain" "$best_ms"
}

# 参数：$1=proto_label，$2=mode（"reality" 需真实握手测速；其他自签协议秒选随机推荐域名）
choose_tls_domain() {
  local proto_label="$1" mode="${2:-selfsigned}" choice manual picked picked_ms tmp_pick
  if [ "$mode" = "reality" ]; then
    ui_echo "  ${C}1.${NC} 自动测速选择推荐域名（推荐）"
    ui_echo "  ${C}2.${NC} 手动输入域名"
    read -r -p "  请选择域名填写方式（回车默认 1）: " choice
    case "${choice:-1}" in
      2)
        read -r -p "  请输入${proto_label}域名（回车返回）: " manual
        manual="$(trim_ws "${manual:-}")"
        [ -n "$manual" ] || return 1
        param_echo "SNI" "$manual"
        echo "$manual"
        ;;
      *)
        tmp_pick="$(mktemp /tmp/sb-sni-pick.XXXXXX)" || { warn "创建临时文件失败。"; return 1; }
        _pick_sni_to_file() { auto_pick_tls_domain > "$1"; }
        if [ -t 1 ] && [ -t 2 ]; then
          run_with_spinner "正在并行测速挑选 Reality 推荐域名..." _pick_sni_to_file "$tmp_pick" || true
        else
          _pick_sni_to_file "$tmp_pick" || true
        fi
        picked="$(cat "$tmp_pick" 2>/dev/null || true)"
        rm -f "$tmp_pick" 2>/dev/null || true
        if [ -n "$picked" ]; then
          picked_ms="${picked#*$'\t'}"
          picked="${picked%%$'\t'*}"
          param_echo "SNI" "${picked} (${picked_ms} ms)"
          echo "$picked"
        else
          warn "自动测速失败，请稍后重试或手动输入域名。"
          pause >&2
          return 1
        fi
        ;;
    esac
  else
    # 自签证书协议无需真实握手，直接随机挑选一个推荐域名或允许手动输入
    local suggested
    suggested="$(random_pick_tls_domain)"
    read -r -p "  伪装域名 SNI（回车默认 ${suggested}，或手动输入）: " manual
    manual="$(trim_ws "${manual:-}")"
    [ -n "$manual" ] || manual="$suggested"
    param_echo "SNI" "$manual"
    echo "$manual"
  fi
}

# ---------- SS 密码规范化 ----------

ss2022_normalize_password_pair() {
  local raw="$1"
  local sp up
  if [ -z "$raw" ]; then
    sp="$(random_b64_password 16)"
    up="$(random_b64_password 16)"
    echo "${sp}:${up}"
    return 0
  fi
  sp="${raw%%:*}"
  up=""
  [[ "$raw" == *:* ]] && up="${raw#*:}"
  if ! echo "$sp" | base64 -d >/dev/null 2>&1; then sp="$(openssl rand -base64 16)"; fi
  if [ -n "$up" ] && ! echo "$up" | base64 -d >/dev/null 2>&1; then up="$(openssl rand -base64 16)"; fi
  if [ -n "$up" ]; then echo "${sp}:${up}"; else echo "$sp"; fi
}

ss2022_password_part_valid() {
  local part="$1"
  local bytes
  [ -n "$part" ] || return 1
  bytes="$(printf '%s' "$part" | base64 -d 2>/dev/null | wc -c | tr -d ' ')" || return 1
  [ "$bytes" = "16" ]
}

ss2022_prepare_password_pair() {
  local raw="${1:-}" sp up
  if [ -z "$raw" ]; then
    sp="$(random_b64_password 16)"
    up="$(random_b64_password 16)"
    [ -n "$sp" ] && [ -n "$up" ] || return 1
    echo "${sp}:${up}"
    return 0
  fi

  sp="${raw%%:*}"
  if [[ "$raw" == *:* ]]; then
    up="${raw#*:}"
  else
    up="$sp"
  fi
  ss2022_password_part_valid "$sp" || return 1
  ss2022_password_part_valid "$up" || return 1
  echo "${sp}:${up}"
}

# ====================================================
# 协议 Inbound 构建器
# 每个协议一个函数，结构统一，互不依赖
# ====================================================

build_vless_reality_inbound() {
  local port="$1" sni="$2" priv="$3" sid="$4"
  local entry_key uuid sid_json
  entry_key="$(entry_key_from_parts vless-reality "$port")"
  uuid="$(generate_uuid_fast)"
  if [ -n "$sid" ]; then
    sid_json="[\"$sid\"]"
  else
    sid_json='[]'
  fi
  jq -n --arg tag "$entry_key" --arg uuid "$uuid" --arg sni "$sni" --arg priv "$priv" --argjson sid "$sid_json" --argjson port "$port" '
    {
      "type":"vless",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"name":$tag,"uuid":$uuid,"flow":"xtls-rprx-vision"}],
      "tls":{
        "enabled":true,
        "server_name":$sni,
        "reality":{
          "enabled":true,
          "handshake":{"server":$sni,"server_port":443},
          "private_key":$priv,
          "short_id":$sid
        }
      }
    }
  '
}

build_anytls_inbound() {
  local port="$1" sni="$2" pass="${3:-}"
  local entry_key crt key
  entry_key="$(entry_key_from_parts anytls "$port")"
  [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
  tls_cert_for_prefix "anytls" "$port" "$sni" || return 1
  crt="$_TLS_CRT"; key="$_TLS_KEY"
  jq -n --arg tag "$entry_key" --arg pass "$pass" --arg sni "$sni" --arg crt "$crt" --arg key "$key" --argjson port "$port" '
    {
      "type":"anytls",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"name":$tag,"password":$pass}],
      "tls":{
        "enabled":true,
        "server_name":$sni,
        "certificate_path":$crt,
        "key_path":$key
      }
    }
  '
}

build_ss_inbound() {
  local port="$1" raw_password="${2:-}"
  local entry_key server_p user_p normalized_pw
  entry_key="$(entry_key_from_parts shadowsocks "$port")"
  normalized_pw="$(ss2022_prepare_password_pair "$raw_password")" || return 1
  server_p="${normalized_pw%%:*}"
  user_p="${normalized_pw#*:}"
  jq -n --arg tag "$entry_key" --arg sp "$server_p" --arg up "$user_p" --argjson port "$port" '
    {
      "type":"shadowsocks",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "method":"2022-blake3-aes-128-gcm",
      "password":$sp,
      "users":[{"name":$tag,"password":$up}]
    }
  '
}

build_trojan_inbound() {
  local port="$1" sni="$2" pass="${3:-}"
  local entry_key crt key
  entry_key="$(entry_key_from_parts trojan "$port")"
  [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
  tls_cert_for_prefix "trojan" "$port" "$sni" || return 1
  crt="$_TLS_CRT"; key="$_TLS_KEY"
  jq -n --arg tag "$entry_key" --arg pass "$pass" --arg sni "$sni" --arg crt "$crt" --arg key "$key" --argjson port "$port" '
    {
      "type":"trojan",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"name":$tag,"password":$pass}],
      "tls":{
        "enabled":true,
        "server_name":$sni,
        "certificate_path":$crt,
        "key_path":$key
      }
    }
  '
}

build_vmess_ws_inbound() {
  local port="$1" listen="$2" path="$3"
  local entry_key uuid
  entry_key="$(entry_key_from_parts vmess-ws "$port")"
  uuid="$(generate_uuid_fast)"
  jq -n --arg tag "$entry_key" --arg uuid "$uuid" --arg listen "$listen" --arg path "$path" --argjson port "$port" '
    {
      "type":"vmess",
      "tag":$tag,
      "listen":$listen,
      "listen_port":$port,
      "users":[{"name":$tag,"uuid":$uuid,"alterId":0}],
      "transport":{"type":"ws","path":$path}
    }
  '
}

build_vless_ws_inbound() {
  local port="$1" listen="$2" path="$3"
  local entry_key uuid
  entry_key="$(entry_key_from_parts vless-ws "$port")"
  uuid="$(generate_uuid_fast)"
  jq -n --arg tag "$entry_key" --arg uuid "$uuid" --arg listen "$listen" --arg path "$path" --argjson port "$port" '
    {
      "type":"vless",
      "tag":$tag,
      "listen":$listen,
      "listen_port":$port,
      "users":[{"name":$tag,"uuid":$uuid}],
      "transport":{"type":"ws","path":$path}
    }
  '
}

build_tuic_inbound() {
  local port="$1" sni="$2" pass="${3:-}"
  local entry_key uuid crt key
  entry_key="$(entry_key_from_parts tuic "$port")"
  uuid="$(generate_uuid_fast)"
  [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
  tls_cert_for_prefix "tuic" "$port" "$sni" || return 1
  crt="$_TLS_CRT"; key="$_TLS_KEY"
  jq -n --arg tag "$entry_key" --arg uuid "$uuid" --arg pass "$pass" --arg sni "$sni" --arg crt "$crt" --arg key "$key" --argjson port "$port" '
    {
      "type":"tuic",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"name":$tag,"uuid":$uuid,"password":$pass}],
      "tls":{"enabled":true,"server_name":$sni,"alpn":["h3"],"certificate_path":$crt,"key_path":$key},
      "congestion_control":"bbr"
    }
  '
}

build_hysteria2_inbound() {
  local port="$1" sni="$2" pass="${3:-}" obfs_type="${4:-}" obfs_pass="${5:-}"
  local entry_key crt key
  entry_key="$(entry_key_from_parts hysteria2 "$port")"
  case "$obfs_type" in
    ""|salamander|gecko) ;;
    *) err "不支持的 Hysteria2 混淆类型：$obfs_type"; return 1 ;;
  esac
  [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
  if [ -n "$obfs_type" ]; then
    [ -n "$obfs_pass" ] || obfs_pass="$(random_url_safe_password 16)"
  fi
  tls_cert_for_prefix "hy2" "$port" "$sni" || return 1
  crt="$_TLS_CRT"; key="$_TLS_KEY"
  # 带宽不限：不写 up_mbps/down_mbps；不设 gecko min/max 包大小，用 sing-box 默认 512/1200。
  # 忽略客户端上报带宽、双端强制走 BBR：不写 up/down 时 ignore_client_bandwidth=true 才会生效，
  # 客户端报多少都不切 Brutal；若以后填了 up/down，二者会冲突，届时须去掉这一行。
  jq -n --arg tag "$entry_key" --arg pass "$pass" --arg sni "$sni" --arg crt "$crt" --arg key "$key" \
    --arg obfs_type "$obfs_type" --arg obfs_pass "$obfs_pass" --argjson port "$port" '
    {
      "type":"hysteria2",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"name":$tag,"password":$pass}],
      "ignore_client_bandwidth":true,
      "tls":{"enabled":true,"server_name":$sni,"alpn":["h3"],"certificate_path":$crt,"key_path":$key}
    }
    | if $obfs_type != "" then .obfs = {"type":$obfs_type,"password":$obfs_pass} else . end
  '
}

# mieru：免证书、走 TCP（QX 只支持 TCP）；不设流量模式与强制用户提示，客户端兼容面最广。
build_mieru_inbound() {
  local port="$1" pass="${2:-}"
  local entry_key
  entry_key="$(entry_key_from_parts mieru "$port")"
  [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
  jq -n --arg tag "$entry_key" --arg pass "$pass" --argjson port "$port" '
    {
      "type":"mieru",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "transport":"TCP",
      "users":[{"name":$tag,"password":$pass}]
    }
  '
}

# 当前 sing-box 是否内置 mieru（旧版本没有）：用 sing-box check 校验一个最小 mieru 配置
singbox_supports_mieru() {
  local bin="${1:-$SINGBOX_BIN}" tmp rc
  [ -x "$bin" ] || return 1
  tmp="$(mktemp /tmp/sb-mieru-check.XXXXXX)" || return 1
  printf '%s' '{"inbounds":[{"type":"mieru","tag":"mieru-check","listen":"127.0.0.1","listen_port":1,"transport":"TCP","users":[{"name":"check","password":"check"}]}]}' > "$tmp"
  "$bin" check -c "$tmp" >/dev/null 2>&1
  rc=$?
  rm -f "$tmp"
  return "$rc"
}

build_socks_inbound() {
  local port="$1" password="${2:-}"
  local entry_key
  entry_key="$(entry_key_from_parts socks "$port")"
  [ -n "$password" ] || password="$(random_url_safe_password 16)"
  jq -n --arg tag "$entry_key" --arg password "$password" --argjson port "$port" '
    {
      "type":"socks",
      "tag":$tag,
      "listen":"::",
      "listen_port":$port,
      "users":[{"username":$tag,"password":$password}]
    }
  '
}

# ---------- 用户对象构建（按协议类型分派） ----------

build_user_object_from_inbound() {
  local inbound="$1" full_name="$2"
  local inbound_type
  inbound_type="$(echo "$inbound" | jq -r '.type')"
  case "$inbound_type" in
    vless)
      if echo "$inbound" | jq -e '.tls.reality.enabled == true' >/dev/null 2>&1; then
        jq -n --arg name "$full_name" --arg uuid "$(generate_uuid_fast)" '{name:$name,uuid:$uuid,flow:"xtls-rprx-vision"}'
      else
        jq -n --arg name "$full_name" --arg uuid "$(generate_uuid_fast)" '{name:$name,uuid:$uuid}'
      fi
      ;;
    vmess)
      jq -n --arg name "$full_name" --arg uuid "$(generate_uuid_fast)" '{name:$name,uuid:$uuid,alterId:0}'
      ;;
    shadowsocks)
      jq -n --arg name "$full_name" --arg pass "$(random_b64_password 16)" '{name:$name,password:$pass}'
      ;;
    anytls|trojan|hysteria2|mieru)
      jq -n --arg name "$full_name" --arg pass "$(random_url_safe_password 16)" '{name:$name,password:$pass}'
      ;;
    tuic)
      jq -n --arg name "$full_name" --arg uuid "$(generate_uuid_fast)" --arg pass "$(random_url_safe_password 16)" '{name:$name,uuid:$uuid,password:$pass}'
      ;;
    socks)
      jq -n --arg username "$full_name" --arg pass "$(random_url_safe_password 16)" '{username:$username,password:$pass}'
      ;;
    *)
      return 1
      ;;
  esac
}

find_user_obj_in_inbound() {
  local inbound="$1" full_name="$2"
  echo "$inbound" | jq -c --arg n "$full_name" '(.users // [])[]? | select(((.name // .username // "") == $n))' | head -n1
}

# >>>>>>>>> END MODULE: 20_protocol.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 30_route.sh <<<<<<<<<<<
# ============================================================
# 模块: 30_route.sh
# 职责: 路由重建、协议清单、端口冲突检测、inbound/relay 删除
# 依赖: 00_base.sh (JQ_SHARED), 10_config.sh, 20_protocol.sh
# ============================================================

# ---------- 中转命名约定 ----------

relay_user_name() {
  local entry_key="$1" land="$2"
  echo "${entry_key}-to-${land}"
}

relay_outbound_tag() {
  local entry_key="$1" land="$2"
  echo "to-${land}"
}

relay_user_to_outbound() {
  if [[ "$1" =~ -to-(.+)$ ]]; then echo "to-${BASH_REMATCH[1]}"; else echo "out-$1"; fi
}

# ---------- 协议清单（使用共享 jq 模板） ----------

protocol_entry_inventory() {
  local json="$1"
  echo "$json" | jq -r "${JQ_DETECT_PROTOCOL}"'
    .inbounds[]?
    | (detect_protocol) as $proto
    | select($proto != "")
    | [(.tag // ""), $proto, ((.listen_port // 0) | tostring)]
    | join("\u0001")
  '
}

protocol_entry_inventory_ext() {
  local json="$1"
  echo "$json" | jq -r "${JQ_DETECT_PROTOCOL}"'
    .inbounds
    | to_entries[]?
    | .key as $idx
    | .value as $ib
    | ($ib | detect_protocol) as $proto
    | select($proto != "")
    | [$idx, ($ib.tag // ""), $proto, (($ib.listen_port // 0) | tostring)]
    | join("\u0001")
  '
}

inbound_protocol_name() {
  local inbound="$1"
  echo "$inbound" | jq -r "${JQ_DETECT_PROTOCOL}"'detect_protocol'
}

# ---------- 端口冲突检测（使用注册表） ----------

protocol_transport_layer() {
  local proto="$1"
  echo "${PROTO_TRANSPORT[$proto]:-tcp}"
}

config_port_in_use_by_layer() {
  local json="$1" port="$2" layer="$3" exclude_tag="${4:-}"
  echo "$json" | jq -e --arg p "$port" --arg ex "$exclude_tag" --arg layer "$layer" '
    .inbounds[]?
    | select((.listen_port? // empty | tostring) == $p)
    | select(($ex == "") or ((.tag // "") != $ex))
    | (if .type == "tuic" or .type == "hysteria2" or .type == "hysteria" then ["udp"]
       elif .type == "shadowsocks" then
         if (.network // "") == "" then ["tcp","udp"]
         elif (.network|type) == "array" then .network else (.network|split(",")) end
       else ["tcp"] end) as $layers
    | select(($layers | index($layer)) != null)
  ' >/dev/null 2>&1
}

port_conflict_for_protocol() {
  local json="$1" proto="$2" port="$3" exclude_tag="${4:-}"
  local layer
  layer="$(protocol_transport_layer "$proto")"
  local transport
  for transport in $layer; do
    if config_port_in_use_by_layer "$json" "$port" "$transport" "$exclude_tag"; then return 0; fi
  done
  return 1
}

# ====================================================
# Hysteria2 端口跳跃
# sing-box 只监听一个 UDP 端口；跳跃靠防火墙把一段 UDP 端口重定向到监听端口。
# 跳跃范围存在 meta.json（config.json 没有这个字段），按 entry_key 记，如 hy2-443。
# ====================================================

HY2_HOP_DEFAULT_START=42310
HY2_HOP_DEFAULT_END=45545

hy2_hop_range_valid() {
  local start="$1" end="$2" listen_port="$3"
  [[ "$start" =~ ^[0-9]+$ ]] && [[ "$end" =~ ^[0-9]+$ ]] && [[ "$listen_port" =~ ^[0-9]+$ ]] || return 1
  [ "$start" -ge 1024 ] && [ "$end" -le 65535 ] && [ "$end" -gt "$start" ] || return 1
  # 范围不能包含监听端口
  { [ "$listen_port" -lt "$start" ] || [ "$listen_port" -gt "$end" ]; } || return 1
  return 0
}

# 解析 "42310-45545" 为 _HOP_START/_HOP_END，格式不对返回 1。
hy2_parse_hop_range() {
  local range="${1:-}"
  [[ "$range" =~ ^([0-9]+)-([0-9]+)$ ]] || return 1
  _HOP_START="${BASH_REMATCH[1]}"
  _HOP_END="${BASH_REMATCH[2]}"
}

hy2_hop_range_from_meta() {
  local meta_json="${1:-}" tag="$2"
  [ -n "$meta_json" ] || meta_json='{}'
  echo "$meta_json" | jq -r --arg t "$tag" '
    (.[$t].hop_start // null) as $s | (.[$t].hop_end // null) as $e
    | if ($s != null and $e != null) then "\($s)-\($e)" else "" end'
}

hy2_hop_range_set_in_meta() {
  local meta_json="${1:-}" tag="$2" start="$3" end="$4"
  [ -n "$meta_json" ] || meta_json='{}'
  echo "$meta_json" | jq --arg t "$tag" --argjson s "$start" --argjson e "$end" \
    '.[$t] = ((.[$t] // {}) + {hop_start:$s, hop_end:$e})'
}

hy2_hop_range_del_from_meta() {
  local meta_json="${1:-}" tag="$2"
  [ -n "$meta_json" ] || meta_json='{}'
  echo "$meta_json" | jq --arg t "$tag" '
    del(.[$t].hop_start, .[$t].hop_end)
    | if (.[$t] // null) == {} then del(.[$t]) else . end'
}

# 指定的范围是否已被其它 hy2 节点占用（排除自己，用于重装换范围时判断）。
hy2_hop_range_in_use_by_meta() {
  local meta_json="${1:-}" start="$2" end="$3" exclude_tag="${4:-}"
  [ -n "$meta_json" ] || meta_json='{}'
  echo "$meta_json" | jq -e --argjson s "$start" --argjson e "$end" --arg ex "$exclude_tag" '
    [ to_entries[]
      | select((.key | startswith("hy2-")) and .key != $ex)
      | (.value.hop_start // null) as $hs | (.value.hop_end // null) as $he
      | select($hs != null and $he != null)
      | select(($s <= $he) and ($e >= $hs)) ] | length > 0' >/dev/null 2>&1
}

hy2_hop_rule_present() {
  local table_cmd="$1" start="$2" end="$3" port="$4"
  "$table_cmd" -t nat -C PREROUTING -p udp --dport "${start}:${end}" -j REDIRECT --to-port "$port" 2>/dev/null
}

# 仅在没有 iptables 时的 nft 兜底（有 iptables 的系统走 iptables-nft 即可）。
hy2_hop_apply_nft() {
  local start="$1" end="$2" port="$3"
  if nft list ruleset 2>/dev/null | grep -Fq "udp dport ${start}-${end} redirect to :${port}"; then return 0; fi
  nft add table ip nat 2>/dev/null || true
  nft add chain ip nat prerouting '{ type nat hook prerouting priority 0; }' 2>/dev/null || true
  nft add rule ip nat prerouting udp dport "${start}-${end}" redirect to ":${port}" || return 1
}

# 最近一次 hy2_hop_persist 失败的原因（成功时为空），供调用方在警告里具体说明。
_HY2_PERSIST_FAIL=""

# 持久化重定向规则：只用已装好的工具保存，不自动装包（不装 iptables-persistent）；
# 保存不了返回 1，并把原因记在 _HY2_PERSIST_FAIL 里，由调用方明确提醒用户手动保存，不悄悄跳过。
# 注意：只写 /etc/iptables/rules.v4 并不能保证开机自动恢复（没装 iptables-persistent
# 的系统开机时没人读这个文件）；开机恢复靠下面的 hy2_hop_restore_* 服务/cron。
hy2_hop_persist() {
  _HY2_PERSIST_FAIL=""
  if has_cmd netfilter-persistent; then
    if netfilter-persistent save >/dev/null 2>&1; then return 0; fi
    _HY2_PERSIST_FAIL="netfilter-persistent save 执行失败"
  else
    _HY2_PERSIST_FAIL="未安装 iptables-persistent（没有 netfilter-persistent 命令）"
  fi
  if [ "$PKG_MANAGER" = "apk" ] && has_cmd iptables-save; then
    # Alpine OpenRC 的 iptables 服务从 /etc/iptables/rules-save 恢复
    if mkdir -p /etc/iptables 2>/dev/null && iptables-save > /etc/iptables/rules-save 2>/dev/null; then
      return 0
    fi
    _HY2_PERSIST_FAIL="iptables-save 写入 /etc/iptables/rules-save 失败"
    return 1
  fi
  if has_cmd iptables-save; then
    # 新装系统常没有 /etc/iptables 目录：自己建目录再保存，不装任何包。
    if mkdir -p /etc/iptables 2>/dev/null && iptables-save > /etc/iptables/rules.v4 2>/dev/null; then
      if has_cmd ip6tables-save; then ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true; fi
      return 0
    fi
    _HY2_PERSIST_FAIL="无法创建 /etc/iptables 或 iptables-save 执行失败"
    return 1
  fi
  _HY2_PERSIST_FAIL="本机没有 iptables-save 可用"
  return 1
}

# 只加规则（先查后加，不持久化），供 hy2_hop_apply 与开机恢复共用。
_hy2_hop_add_rule() {
  local start="$1" end="$2" port="$3"
  local applied=0
  if has_cmd iptables; then
    if ! hy2_hop_rule_present iptables "$start" "$end" "$port"; then
      iptables -t nat -A PREROUTING -p udp --dport "${start}:${end}" -j REDIRECT --to-port "$port" || return 1
    fi
    applied=1
  fi
  if has_cmd ip6tables; then
    if ! hy2_hop_rule_present ip6tables "$start" "$end" "$port"; then
      ip6tables -t nat -A PREROUTING -p udp --dport "${start}:${end}" -j REDIRECT --to-port "$port" || return 1
    fi
    applied=1
  fi
  if [ "$applied" -eq 0 ]; then
    if has_cmd nft; then
      hy2_hop_apply_nft "$start" "$end" "$port" || return 1
    else
      err "系统缺少防火墙工具，无法开启端口跳跃。"; tech_detail "需要 iptables 或 nft"
      return 1
    fi
  fi
  return 0
}

# 验证规则确实在防火墙里（安装后立即核对，不只信“执行成功”）。
# 有 iptables 就要求 v4 规则在，有 ip6tables 就要求 v6 规则也在；只有 nft 时查 ruleset。
hy2_hop_rule_verified() {
  local start="$1" end="$2" port="$3"
  if has_cmd iptables || has_cmd ip6tables; then
    if has_cmd iptables && ! hy2_hop_rule_present iptables "$start" "$end" "$port"; then return 1; fi
    if has_cmd ip6tables && ! hy2_hop_rule_present ip6tables "$start" "$end" "$port"; then return 1; fi
    return 0
  fi
  if has_cmd nft; then
    nft list ruleset 2>/dev/null | grep -Fq "udp dport ${start}-${end} redirect to :${port}"
    return $?
  fi
  return 1
}

# 应用端口跳跃重定向（先查后加，重装不重复）。持久化失败只警告，不回滚已生效的规则；
# 持久化失败时尽量装好开机自恢复服务，重启后规则能自动补回。
hy2_hop_apply() {
  local start="$1" end="$2" port="$3"
  _hy2_hop_add_rule "$start" "$end" "$port" || return 1
  if ! hy2_hop_persist; then
    if hy2_hop_restore_sync 2>/dev/null; then
      warn "端口跳跃已生效，防火墙规则未能保存，已改为开机自动恢复。"; tech_detail "${_HY2_PERSIST_FAIL}"
    else
      warn "端口跳跃已生效，但重启服务器后会失效。"; tech_detail "${_HY2_PERSIST_FAIL}；可手动保存：apt install -y iptables-persistent && netfilter-persistent save"
    fi
  fi
  return 0
}

# 删除端口跳跃重定向（规则不存在也不报错）。调用前请先确认没有其它 hy2 节点还在用这个范围。
hy2_hop_remove() {
  local start="$1" end="$2" port="$3"
  if has_cmd iptables; then
    iptables -t nat -D PREROUTING -p udp --dport "${start}:${end}" -j REDIRECT --to-port "$port" 2>/dev/null || true
  fi
  if has_cmd ip6tables; then
    ip6tables -t nat -D PREROUTING -p udp --dport "${start}:${end}" -j REDIRECT --to-port "$port" 2>/dev/null || true
  fi
  if ! has_cmd iptables && ! has_cmd ip6tables && has_cmd nft; then
    local fam handle
    for fam in ip ip6; do
      while IFS= read -r handle; do
        [ -n "$handle" ] && nft delete rule "$fam" nat prerouting handle "$handle" 2>/dev/null || true
      done < <(nft -a list chain "$fam" nat prerouting 2>/dev/null \
        | awk -v pat="udp dport ${start}-${end} redirect to :${port}" 'index($0, pat) && /# handle [0-9]+/ { print $NF }')
    done
  fi
  hy2_hop_persist >/dev/null 2>&1 || true
  return 0
}

# 彻底卸载时调用：按 meta 清理全部端口跳跃防火墙规则与开机自恢复服务。
hy2_hop_remove_all_from_meta() {
  local meta_json _tag _start _end _port
  meta_json="$(meta_load 2>/dev/null)" || meta_json='{}'
  [ -n "$meta_json" ] || meta_json='{}'
  while IFS=' ' read -r _tag _start _end; do
    [ -n "$_tag" ] || continue
    _port="$(entry_key_to_port "$_tag")"
    [ -n "$_port" ] || continue
    hy2_hop_remove "$_start" "$_end" "$_port" 2>/dev/null || true
  done < <(printf '%s\n' "$meta_json" | jq -r '
    to_entries[]
    | select(.key | startswith("hy2-"))
    | select(.value.hop_start != null and .value.hop_end != null)
    | "\(.key) \(.value.hop_start) \(.value.hop_end)"
  ' 2>/dev/null)
  hy2_hop_restore_remove >/dev/null 2>&1 || true
}

# ====================================================
# Hysteria2 端口跳跃：开机自恢复（方案 B，不装 iptables-persistent）
# 原理：规则只在内存里，重启会丢。服务/cron 在开机时读 meta.json，
# 把每个 hy2 节点存的跳跃范围重新加回防火墙。服务由脚本自己建、
# 卸载时自己拆，不动系统包。
# ====================================================

HY2_HOP_RESTORE_SERVICE="/etc/systemd/system/sing-box-hy2-hop-restore.service"
HY2_HOP_RESTORE_CRON_MARK="sing-box-hy2-hop-restore"

# meta 里是否还有任何 hy2 节点的跳跃范围。
hy2_hop_has_any_range() {
  local meta_json="${1:-}"
  [ -n "$meta_json" ] || meta_json='{}'
  echo "$meta_json" | jq -e '
    [ to_entries[]
      | select(.key | startswith("hy2-"))
      | select(.value.hop_start != null and .value.hop_end != null) ] | length > 0' >/dev/null 2>&1
}

# 开机恢复入口（sb.sh --restore-hy2-hops 调用）：按 meta 把所有跳跃规则补回来。
# 不调持久化——恢复本身就是持久化的手段；失败返回 1 供 systemd/cron 日志查看。
hy2_hop_restore_all() {
  local meta_json
  meta_json="$(meta_load 2>/dev/null)" || meta_json='{}'
  [ -n "$meta_json" ] || meta_json='{}'
  local _ok=0 _tag _start _end _port
  while IFS=' ' read -r _tag _start _end; do
    [ -n "$_tag" ] || continue
    _port="$(entry_key_to_port "$_tag")"
    if ! hy2_hop_range_valid "$_start" "$_end" "$_port" 2>/dev/null; then
      warn "开机恢复跳过无效的跳跃范围：${_tag} ${_start}-${_end}。"
      _ok=1
      continue
    fi
    if ! _hy2_hop_add_rule "$_start" "$_end" "$_port"; then
      warn "开机恢复跳跃规则失败：${_tag} UDP ${_start}-${_end} -> ${_port}。"
      _ok=1
    fi
  done <<EOF
$(echo "$meta_json" | jq -r 'to_entries[] | select(.key | startswith("hy2-")) | select(.value.hop_start != null and .value.hop_end != null) | "\(.key) \(.value.hop_start) \(.value.hop_end)"' 2>/dev/null)
EOF
  return $_ok
}

_hy2_hop_restore_service_installed() {
  [ -f "$HY2_HOP_RESTORE_SERVICE" ] && grep -Fq -- "--restore-hy2-hops" "$HY2_HOP_RESTORE_SERVICE" 2>/dev/null
}

_hy2_hop_restore_cron_installed() {
  has_cmd crontab || return 1
  crontab -l 2>/dev/null | grep -Fq "$HY2_HOP_RESTORE_CRON_MARK"
}

# 装开机恢复：优先 systemd oneshot 服务；没有 systemd 时退到 @reboot cron；
# 两者都没有则返回 1，由调用方提醒用户手动处理。
hy2_hop_restore_install() {
  if _hy2_hop_restore_service_installed || _hy2_hop_restore_cron_installed; then return 0; fi
  if has_cmd systemctl && [ -d /run/systemd/system ]; then
    mkdir -p /etc/systemd/system || return 1
    cat > "$HY2_HOP_RESTORE_SERVICE" <<EOF
[Unit]
Description=Restore Hysteria2 port hopping iptables rules
After=network.target
[Service]
Type=oneshot
ExecStart=/bin/bash ${SB_TARGET_SCRIPT} --restore-hy2-hops
RemainAfterExit=yes
[Install]
WantedBy=multi-user.target
EOF
    systemctl daemon-reload >/dev/null 2>&1 || true
    systemctl enable sing-box-hy2-hop-restore.service >/dev/null 2>&1 || return 1
    _hy2_hop_restore_service_installed
    return $?
  fi
  if has_cmd crontab; then
    local tmp
    tmp="$(mktemp)" || return 1
    crontab -l 2>/dev/null | grep -v "$HY2_HOP_RESTORE_CRON_MARK" > "$tmp" || true
    echo "@reboot /bin/bash ${SB_TARGET_SCRIPT} --restore-hy2-hops >/dev/null 2>&1 # ${HY2_HOP_RESTORE_CRON_MARK}" >> "$tmp"
    crontab "$tmp" || { rm -f "$tmp"; return 1; }
    rm -f "$tmp"
    _hy2_hop_restore_cron_installed
    return $?
  fi
  return 1
}

# 拆开机恢复（服务和 cron 都清，只在没有跳跃范围剩下时调用）。
hy2_hop_restore_remove() {
  if [ -f "$HY2_HOP_RESTORE_SERVICE" ]; then
    systemctl disable --now sing-box-hy2-hop-restore.service >/dev/null 2>&1 || true
    rm -f "$HY2_HOP_RESTORE_SERVICE" || true
    systemctl daemon-reload >/dev/null 2>&1 || true
  fi
  if has_cmd crontab; then
    local tmp
    tmp="$(mktemp)" || return 0
    crontab -l 2>/dev/null | grep -v "$HY2_HOP_RESTORE_CRON_MARK" > "$tmp" || true
    if [ -s "$tmp" ]; then
      crontab "$tmp" || true
    else
      crontab -r 2>/dev/null || true
    fi
    rm -f "$tmp"
  fi
  return 0
}

# 按 meta 现状同步开机恢复：还有跳跃范围就确保装好，一个不剩就拆掉。
hy2_hop_restore_sync() {
  local meta_json
  meta_json="$(meta_load 2>/dev/null)" || meta_json='{}'
  [ -n "$meta_json" ] || meta_json='{}'
  if hy2_hop_has_any_range "$meta_json"; then
    hy2_hop_restore_install
  else
    hy2_hop_restore_remove
  fi
}

find_inbound_by_entry_key() {
  local json="$1" entry_key="$2"
  echo "$json" | jq -c --arg ek "$entry_key" '.inbounds[]? | select(.tag==$ek)' | head -n1
}

# ---------- 辅助：列出所有节点 key ----------

list_all_node_keys() {
  local json="$1"
  {
    echo "$json" | jq -r '.inbounds[]?.tag // empty'
    echo "$json" | jq -r '
      .inbounds[]?
      | (.users // [])[]?
      | (.name // .username // empty)
    ' | while IFS= read -r n; do
      [ -n "$n" ] || continue
      np="$(user_node_part "$n")"
      if [[ "$np" == *"-to-"* ]]; then
        echo "$np"
      fi
    done
  } | awk 'NF' | LC_ALL=C sort -u | sort_node_keys_by_protocol
}

# ====================================================
# 路由重建（核心函数，使用共享 jq 模板去重）
# ====================================================

route_rebuild(){
  local json="$1"
  local meta_json="${2:-}"
  local normalized core_auth_users_json relay_pairs_json preserved_rules_json
  local warp_mode="off" warp_tags_json='[]'
  local warp_available_tags_json='[]'
  local relay_rule_groups_json='[]'
  local relay_available_groups_json='[]'

  normalized="$(config_normalize "$json")" || return 1

  [ -n "$meta_json" ] || meta_json="$(meta_load)"

  if echo "$meta_json" | jq -e . >/dev/null 2>&1; then
    warp_mode="$(echo "$meta_json" | jq -r 'if (.warp.mode // "off") == "all" then "all" elif (.warp.mode // "off") == "rules" then "rules" else "off" end' 2>/dev/null || echo "off")"
    if [ "$warp_mode" = "rules" ]; then
      warp_tags_json="$(echo "$meta_json" | jq -c '
        [
          .warp.rules[]?
          | (.file // "") as $file
          | select($file != "")
          | "relay-" + (($file | sub("\\.srs$"; "")) | gsub("[^A-Za-z0-9_-]"; "-"))
        ] | unique
      ' 2>/dev/null || echo '[]')"
    fi
  fi
  if ! echo "$normalized" | jq -e '((.outbounds // []) + (.endpoints // []))[]? | select((.tag // "") == "warp")' >/dev/null 2>&1; then
    warp_mode="off"
    warp_tags_json='[]'
  fi
  if [ "$warp_mode" = "rules" ]; then
    warp_available_tags_json="$(
      echo "$normalized" | jq -c --argjson wanted "$warp_tags_json" '
        [
          .route.rule_set[]?
          | (.tag // empty) as $tag
          | select(($wanted | index($tag)) != null)
          | $tag
        ] | unique
      '
    )" || warp_available_tags_json='[]'
  else
    warp_available_tags_json='[]'
  fi

  if echo "$meta_json" | jq -e . >/dev/null 2>&1; then
    relay_rule_groups_json="$(echo "$meta_json" | jq -c '
      (.relay // {}) as $relay
      | ($relay.landing // null) as $legacy_landing
      | (
          if (($relay.landings // null) | type) == "object" then
            ($relay.landings // {})
          elif (($legacy_landing // null) | type) == "object" then
            {($legacy_landing.id // "default"): $legacy_landing}
          else
            {}
          end
        ) as $landings
      | [
          ($relay.rules // [])[]?
          | (.landing_id // ($legacy_landing.id // "default")) as $landing_id
          | select(($landing_id != "") and (($landings[$landing_id] // null) != null))
          | (.tag // empty) as $tag
          | select($tag != "")
          | {tag:$tag, out:("relay-" + $landing_id)}
        ]
    ' 2>/dev/null || echo '[]')"
  fi
  relay_available_groups_json="$(
    echo "$normalized" | jq -c --argjson wanted "$relay_rule_groups_json" '
      def uniq:
        reduce .[] as $x ([]; if index($x) then . else . + [$x] end);
      ([.route.rule_set[]?.tag // empty] | uniq) as $available_rules
      | ([.outbounds[]?.tag // empty] | uniq) as $available_outbounds
      | [
          ($wanted // [])[]
          | . as $wanted_rule
          | select(($available_rules | index($wanted_rule.tag)) != null)
          | select(($available_outbounds | index($wanted_rule.out)) != null)
        ]
      | group_by(.out)
      | map({o:.[0].out, tags:([.[].tag] | uniq | sort)})
    '
  )" || relay_available_groups_json='[]'

  core_auth_users_json="$(echo "$normalized" | jq -c "${JQ_NODE_PART}"'
    [.inbounds[]? | .tag as $entry | .users[]? | (.name // .username // "")
      | select(. != "" and node_part(.) == $entry)] | unique
  ')" || return 1
  relay_pairs_json="$(relay_list_table "$normalized" | jq -Rsc --argjson config "$normalized" '
    [$config.outbounds[]?.tag] as $tags
    | [split("\n")[] | select(length > 0) | split("\u0001")
       | select(.[1] != "" and .[2] != "") | {u:.[1],o:.[2]}
       | select(.o as $o | ($tags|index($o)) != null)] | sort_by(.o,.u) | unique_by(.u)
  ')" || return 1

  preserved_rules_json="$(
    echo "$normalized" | jq -c '
      [ .route.rules[]? | select(.auth_user? == null and .inbound? == null and . != {action:"reject"} and . != {action:"sniff"}) ]
    '
  )" || return 1

  echo "$normalized" | jq \
    --argjson core_auth "$core_auth_users_json" \
    --argjson relay "$relay_pairs_json" \
    --argjson kept "$preserved_rules_json" \
    --argjson relay_rule_groups "$relay_available_groups_json" \
    --argjson warp_tags "$warp_available_tags_json" \
    --arg warp_mode "$warp_mode" '
    .route.rules = (
      [{action:"sniff"}]
      + ($kept // [])
      + (($relay // []) | group_by(.o) | map({auth_user:(map(.u) | unique | sort), outbound:.[0].o}))
      + (if ($core_auth | length) > 0 then (($relay_rule_groups // []) | map(select((.tags // []) | length > 0) | {auth_user:($core_auth | unique | sort),rule_set:(.tags | unique | sort),outbound:.o})) else [] end)
      + (if (($core_auth | length) > 0 and $warp_mode == "rules" and ($warp_tags | length) > 0) then [{auth_user:($core_auth | unique | sort),rule_set:$warp_tags,outbound:"warp"}] else [] end)
      + (if ($core_auth | length) > 0 then [{auth_user:($core_auth | unique | sort),outbound:(if $warp_mode == "all" then "warp" else "direct" end)}] else [] end)
    )
    # 保留规则的完整条件和顺序；生成的用户列表已在上面 unique。
    # 不可用 outbound/auth_user/rule_set 三字段对用户规则做全局去重。
    | . as $root
    | .outbounds |= map(
        (.tag // "") as $tag
        | select(
            (
              ($tag != "direct")
              and (($tag | startswith("out-")) or ($tag | startswith("to-")) or ($tag | startswith("relay-")))
              and (([$root.route.rules[]? | .outbound // empty] | index($tag)) == null)
            ) | not
          )
      )
    | if (.route.rule_set? == null) then .
      else
        (($warp_tags // []) + (($relay_rule_groups // []) | map(.tags[]?))) as $active_split_rule_tags
        | .route.rule_set = (
            ((.route.rule_set // []) | if type == "array" then . else [.] end)
            | map(
                (.tag // "") as $tag
                | select(
                    (
                      ((($tag | startswith("warp-geosite-")) or ($tag | startswith("relay-geosite-")))
                        and (($active_split_rule_tags | index($tag)) == null))
                    ) | not
                  )
              )
          )
      end
    | .route.rules += [{action:"reject"}]
    | del(.route.final)
  ' || return 1
}

# ====================================================
# 删除操作（使用共享 jq 模板去重）
# ====================================================

remove_relays_by_user_names(){
  local json="$1" users_json="$2"
  local updated_json

  updated_json="$(
    echo "$json" | jq "${JQ_AUTH_USERS}"'
      .inbounds |= map(
        if .users? then
          .users |= map(select(((.name // .username // "") as $n | ($users | index($n))) == null))
        else . end
      )
      | .route.rules |= map(
          if (.auth_user? == null) then .
          else
            (auth_users_array | [.[] | . as $u | select(($users | index($u)) == null)]) as $remain
            | if ($remain | length) == 0 then empty
              elif ($remain | length) == 1 then .auth_user = $remain[0]
              else .auth_user = $remain
              end
          end
        )
    ' --argjson users "$users_json"
  )" || return 1

  route_rebuild "$updated_json" || return 1
}

remove_inbound_by_entry_key(){
  local json="$1" entry_key="$2"
  local inbound_users_json related_outbounds_json updated_json

  inbound_users_json="$(
    echo "$json" | jq -c --arg ek "$entry_key" '
      [
        .inbounds[]?
        | select(.tag == $ek)
        | (.users // [])[]?
        | (.name // .username // empty)
        | select(. != "")
      ]
    '
  )" || return 1

  related_outbounds_json="$(
    echo "$json" | jq -c "${JQ_AUTH_USERS}"'
      (
        [
          .route.rules[]?
          | select((auth_users_array | any(. as $u | (($users | index($u)) != null))))
          | .outbound // empty
          | select(. != "" and . != "direct")
        ]
        + [
            ($users // [])[] as $u
            | (["out-" + $u] + (if ($u | contains("-to-")) then ["out-to-" + (($u | capture(".*-to-(?<land>.+)$").land)), "to-" + (($u | capture(".*-to-(?<land>.+)$").land))] else [] end))[] as $cand
            | .outbounds[]?
            | .tag // empty
            | select(. == $cand)
          ]
      ) | unique
    ' --argjson users "$inbound_users_json"
  )" || return 1

  updated_json="$(
    echo "$json" | jq "${JQ_AUTH_USERS}"'
      .inbounds |= map(select((.tag // "") != $ek))
      | .route.rules |= map(
          select(
            (
              .auth_user? as $au
              | if $au == null then true
                else
                  (
                    if ($au | type) == "array" then $au else [ $au ] end
                  ) as $arr
                  | any($arr[]; . as $u | (($users | index($u)) != null)) | not
                end
            )
          )
        )
    ' --arg ek "$entry_key" --argjson users "$inbound_users_json"
  )" || return 1

  echo "$updated_json" | jq --argjson outs "$related_outbounds_json" '
    . as $root
    | .outbounds |= map(
        (.tag // "") as $tag
        | select(
            (
              (($outs | index($tag)) != null)
              and (([$root.route.rules[]? | .outbound // empty] | index($tag)) == null)
            ) | not
          )
      )
  ' || return 1
}

remove_relays_for_entry_key() {
  local json="$1" entry_key="$2"
  local relay_users_json

  relay_users_json="$(
    echo "$json" | jq -c "${JQ_NODE_PART}"'
      [
        .inbounds[]?
        | select(.tag == $ek)
        | (.users // [])[]?
        | (.name // .username // empty)
        | select(. != "" and (node_part(.) | contains("-to-")))
      ]
    ' --arg ek "$entry_key"
  )"

  remove_relays_by_user_names "$json" "$relay_users_json"
}

# >>>>>>>>> END MODULE: 30_route.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 35_split_rule_conflict.sh <<<<<<<<<<<
# ============================================================
# 模块: 35_split_rule_conflict.sh
# 职责: WARP 分流与部分流量中转之间的规则归属互斥
# 依赖: 00_base.sh, 01_utils.sh, 40_relay.sh, 64_warp.sh
# ============================================================

split_rule_files_json_from_args() {
  if [ "$#" -eq 0 ]; then
    echo '[]'
    return 0
  fi
  printf '%s\n' "$@" | awk 'NF' | jq -R . | jq -s 'unique'
}

split_rule_relay_conflicts_json() {
  local files_json="$1"
  relay_meta_rules_json | jq -c --argjson files "$files_json" '
    [
      .[]?
      | (.file // "") as $file
      | select($file != "" and (($files | index($file)) != null))
    ] | unique_by(.file)
  '
}

split_rule_warp_conflicts_json() {
  local files_json="$1"
  warp_meta_rules_json | jq -c --argjson files "$files_json" '
    [
      .[]?
      | (.file // "") as $file
      | select($file != "" and (($files | index($file)) != null))
    ] | unique_by(.file)
  '
}

split_rule_has_warp_conflicts() {
  local files_json="$1" conflicts
  conflicts="$(split_rule_warp_conflicts_json "$files_json")" || return 1
  [ "$(echo "$conflicts" | jq 'length')" -gt 0 ]
}

split_rule_clear_all_meta() {
  local meta_json
  meta_json="$(meta_load)"
  meta_json="$(echo "$meta_json" | jq 'del(.warp) | del(.relay)')" || return 1
  meta_save "$meta_json"
}

SPLIT_RULE_BASE_URL="https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set"
SPLIT_RULE_LOOKUP_URL="https://github.com/SagerNet/sing-geosite/tree/rule-set"

split_rule_preset_item() {
  case "${1:-}" in
    1) echo "AI 服务|geosite-category-ai-!cn.srs" ;;
    2) echo "Google|geosite-google.srs" ;;
    3) echo "Netflix|geosite-netflix.srs" ;;
    4) echo "Disney+|geosite-disney.srs" ;;
    5) echo "YouTube|geosite-youtube.srs" ;;
    6) echo "TikTok|geosite-tiktok.srs" ;;
    *) return 1 ;;
  esac
}

split_rule_normalize_file() {
  local raw="${1:-}" name
  name="$(printf '%s' "$raw" | tr -d '[:space:]')"
  [ -n "$name" ] || return 1
  if [[ "$name" == *"://"* ]]; then
    err "请输入规则文件名（如 openai 或 geosite-openai.srs），不要输入完整链接。"
    return 1
  fi
  name="${name##*/}"
  name="${name%.srs}"
  [[ "$name" == geosite-* ]] || name="geosite-${name}"
  if [[ ! "$name" =~ ^geosite-[A-Za-z0-9._!@+-]+$ ]]; then
    err "规则名称格式不对：${raw}"
    return 1
  fi
  echo "${name}.srs"
}

split_rule_validate_remote_file() {
  local file="$1" url
  url="${SPLIT_RULE_BASE_URL}/${file}"
  run_with_spinner "正在验证规则文件 ${file}..." \
    curl_maybe_warp -fsIL --connect-timeout 8 --max-time 15 "$url"
}

split_rule_confirm_relay_to_warp() {
  local files_json="$1" conflicts count
  conflicts="$(split_rule_relay_conflicts_json "$files_json")" || return 1
  count="$(printf '%s\n' "$conflicts" | jq 'length')" || return 1
  [ "$count" -gt 0 ] || return 0

  warn "以下规则当前正在走部分流量中转："
  printf '%s\n' "$conflicts" | jq -r '
    .[]?
    | "  - \(.name // .file) -> 落地 \(.landing_id // "未设置")（\(.file // "")）"
  '
  ask_confirm_yn "是否切换为 WARP 分流？[y/N]: " || return 1
}

split_rule_confirm_warp_to_relay() {
  local files_json="$1" conflicts count
  conflicts="$(split_rule_warp_conflicts_json "$files_json")" || return 1
  count="$(printf '%s\n' "$conflicts" | jq 'length')" || return 1
  [ "$count" -gt 0 ] || return 0

  warn "以下规则当前正在走 WARP 分流："
  printf '%s\n' "$conflicts" | jq -r '
    .[]?
    | "  - \(.name // .file)（\(.file // "")）"
  '
  ask_confirm_yn "是否切换为部分流量中转？[y/N]: " || return 1
}

split_rule_take_over_warp_to_relay() {
  local files_json="$1"
  warp_rule_remove_meta_by_files_json "$files_json"
}

# 预设规则的规范显示名：按 file 反查，未匹配返回空。
# relay/warp 两边的"规则展示"都走它，避免老 meta 里 .name 与新预设名不同步。
split_rule_preset_display_name() {
  case "${1:-}" in
    geosite-category-ai-!cn.srs) echo "AI 服务" ;;
    geosite-google.srs)          echo "Google" ;;
    geosite-netflix.srs)         echo "Netflix" ;;
    geosite-disney.srs)          echo "Disney+" ;;
    geosite-youtube.srs)         echo "YouTube" ;;
    geosite-tiktok.srs)          echo "TikTok" ;;
    *) echo "" ;;
  esac
}

# 分流总览：把 relay 部分流量规则与 WARP 分流规则合并展示，按预设顺序输出"规则名 → 去向"。
# 中转管理菜单与 WARP 分流管理菜单顶部都调它，两边视图一字不差。
split_rule_overview_lines() {
  local relay_rules warp_rules combined count sorted file name dest display arrow padded
  relay_rules="$(relay_meta_rules_json 2>/dev/null)" || relay_rules='[]'
  warp_rules="$(warp_meta_rules_json 2>/dev/null)" || warp_rules='[]'
  [ -n "$relay_rules" ] || relay_rules='[]'
  [ -n "$warp_rules" ] || warp_rules='[]'
  combined="$(jq -nc \
    --argjson relay "$relay_rules" \
    --argjson warp "$warp_rules" '
    ($relay | map({file:(.file // ""), name:(.name // ""), dest:("relay:" + (.landing_id // "未设置"))}))
    + ($warp | map({file:(.file // ""), name:(.name // ""), dest:"warp"}))
    | unique_by(.file)
  ' 2>/dev/null)" || combined='[]'
  count="$(echo "$combined" | jq 'length' 2>/dev/null)" || count=0
  if [ "$count" -eq 0 ]; then
    echo "直连节点分流：暂无规则"
    return 0
  fi
  echo "直连节点分流：（共 ${count} 条）"
  sorted="$(echo "$combined" | jq -r '
    def preset_index($file):
      if   $file == "geosite-category-ai-!cn.srs" then 0
      elif $file == "geosite-google.srs"          then 1
      elif $file == "geosite-netflix.srs"         then 2
      elif $file == "geosite-disney.srs"          then 3
      elif $file == "geosite-youtube.srs"         then 4
      elif $file == "geosite-tiktok.srs"          then 5
      else 99 end;
    sort_by(preset_index(.file), .file, .name)
    | .[]
    | (.file // "") + "" + (.name // "") + "" + (.dest // "")
  ' 2>/dev/null)" || return 0
  while IFS=$'\x01' read -r file name dest; do
    [ -z "$file" ] && [ -z "$name" ] && continue
    display="$(split_rule_preset_display_name "$file")"
    [ -n "$display" ] || display="$name"
    [ -n "$display" ] || display="$file"
    case "$dest" in
      warp)    arrow="WARP" ;;
      relay:*) arrow="落地机 ${dest#relay:}" ;;
      *)       arrow="$dest" ;;
    esac
    padded="$(pad_display_text "$display" 24)"
    printf '  %s → %s\n' "$padded" "$arrow"
  done <<< "$sorted"
}

# >>>>>>>>> END MODULE: 35_split_rule_conflict.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 40_relay.sh <<<<<<<<<<<
# ============================================================
# 模块: 40_relay.sh
# 职责: 中转节点列表、全量中转、部分流量中转、删除、菜单
# 依赖: 00_base.sh, 10_config.sh, 20_protocol.sh, 30_route.sh
# ============================================================

RELAY_RULE_BASE_URL="https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set"
RELAY_RULE_LOOKUP_URL="https://github.com/SagerNet/sing-geosite/tree/rule-set"

relay_hr() {
  ui_hr
}

relay_partial_outbound_tag() {
  local land="$1"
  echo "relay-${land}"
}

# ---------- 中转节点列表（纯数据查询） ----------

relay_list_table() {
  local json="$1"
  echo "$json" | jq -r "${JQ_SHARED}"'
    . as $root
    | [
        .inbounds[]?
        | select((detect_protocol) != "")
        | .tag as $entry
        | (.users // [])[]?
        | (.name // .username // empty) as $name
        | (node_part($name)) as $node
        | select($name != "" and $node != $entry and ($node | contains("-to-")))
        | [
            $root.route.rules[]?
            | select((auth_users_array | index($name)) != null)
            | .outbound // empty
            | select(. != "" and . != "direct")
          ] as $outs
        | [
            (["out-" + $node] + (if ($node | contains("-to-")) then ["out-to-" + (($node | capture(".*-to-(?<land>.+)$").land)), "to-" + (($node | capture(".*-to-(?<land>.+)$").land))] else [] end))[] as $cand
            | $root.outbounds[]?
            | .tag // empty
            | select(. == $cand)
          ] as $fallback_outs
        | [$entry, $name, (if ($outs | length) > 0 then $outs[0] elif ($fallback_outs | length) > 0 then $fallback_outs[0] else "" end)]
      ]
    | unique
    | .[]
    | join("\u0001")
  ' || return 1
}

# ---------- UI: 显示全量中转节点 ----------

show_managed_relay_lines() {
  local json="$1"
  local found=0
  local seen=""
  local relay_node
  while IFS=$'\x01' read -r entry relay_user out_tag; do
    [ -z "${relay_user:-}" ] && continue
    relay_node="$(user_node_part "$relay_user")"
    [ -n "$relay_node" ] || continue
    if printf '%s\n' "$seen" | grep -Fxq "$relay_node"; then
      continue
    fi
    seen="${seen}${relay_node}"$'\n'
    found=1
    echo -e "  - ${G}${relay_node}${NC}"
  done < <(relay_list_table "$json")
  [ $found -eq 1 ]
}

relay_full_summary_lines() {
  local json="$1" pairs node land padded
  pairs="$(
    relay_list_table "$json" | awk -F '\x01' '
      function node_part(s) { sub(/@.*/, "", s); return s }
      function land_part(s) { sub(/^.*-to-/, "", s); return s }
      NF >= 2 {
        node = node_part($2)
        if (node !~ /-to-/) next
        land = land_part(node)
        if (!(node in seen)) {
          seen[node] = 1
          printf "%s\x01%s\n", node, land
        }
      }
    '
  )"
  if [ -z "$pairs" ]; then
    echo "中转节点（全部流量转发）：未启用"
    return 0
  fi
  echo "中转节点（全部流量转发）："
  while IFS=$'\x01' read -r node land; do
    [ -n "$node" ] || continue
    padded="$(pad_display_text "$node" 24)"
    printf '  %s → 落地机：%s\n' "$padded" "$land"
  done <<< "$pairs"
}

# ---------- SOCKS 落地 ----------

relay_socks_outbound_json() {
  local tag="$1" ip="$2" port="$3" username="${4:-}" password="${5:-}"
  jq -n --arg tag "$tag" --arg ip "$ip" --arg username "$username" --arg password "$password" --argjson p "$port" '
    {type:"socks", tag:$tag, server:$ip, server_port:$p}
    | if $username != "" then . + {username:$username, password:$password} else . end
  '
}

is_valid_landing_id() {
  local v="${1:-}"
  [ -n "$v" ] || return 1
  # 支持中文、字母、数字、点、下划线、短横线；禁止空白、控制字符、分隔/引号保留字符以及 -to- 子串
  [[ "$v" =~ [[:space:][:cntrl:]] ]] && return 1
  case "$v" in
    *@*|*/*|*:*|*\"*|*\'*|*\\*|*-to-*) return 1 ;;
  esac
  return 0
}

relay_prompt_landing_id() {
  local land_var="$1" _land
  read -r -p "  落地标识（回车返回，如 香港 或 sg）: " _land
  _land="$(trim_ws "${_land:-}")"
  [ -n "${_land:-}" ] || return 2
  if ! is_valid_landing_id "$_land"; then
    warn "落地标识不能包含空格、@ / : 引号或 -to-。"
    return 1
  fi
  printf -v "$land_var" '%s' "$_land"
}

relay_prompt_landing_details() {
  local ip_var="$2" port_var="$3" username_var="$4" password_var="$5"
  local _ip _relay_port _username _password input

  echo ""
  echo -e "  ${C}请粘贴落地机对接串（格式：socks5://user:pass@ip:port）${NC}"
  echo -e "  ${D}或直接回车手动输入各项参数${NC}"
  read -r -p "  > " input
  input="$(trim_ws "${input:-}")"

  # 尝试解析 SOCKS5 URI（支持有密码、无密码、URL 编码与含 / 的存量密码、无认证，兼容 IPv6 [::1]:port）
  if [[ "$input" =~ ^socks5:// ]]; then
    local rest="${input#socks5://}"
    rest="${rest%%#*}"
    local auth_part="" hostport=""
    if [[ "$rest" == *"@"* ]]; then
      auth_part="${rest%@*}"
      hostport="${rest##*@}"
    else
      hostport="$rest"
    fi
    hostport="${hostport%%/*}"
    if [[ "$hostport" =~ ^\[([^\]]+)\]:([0-9]+)$ ]]; then
      _ip="${BASH_REMATCH[1]}"
      _relay_port="${BASH_REMATCH[2]}"
    elif [[ "$hostport" =~ ^([^:]+):([0-9]+)$ ]]; then
      _ip="${BASH_REMATCH[1]}"
      _relay_port="${BASH_REMATCH[2]}"
    else
      _ip=""
      _relay_port=""
    fi
    if [ -n "$_ip" ] && is_valid_port "$_relay_port"; then
      if [ -n "$auth_part" ]; then
        if [[ "$auth_part" == *:* ]]; then
          _username="$(url_decode "${auth_part%%:*}")"
          _password="$(url_decode "${auth_part#*:}")"
        else
          _username="$(url_decode "$auth_part")"
          _password=""
        fi
      else
        _username=""
        _password=""
      fi

      param_echo "解析成功" "IP=${_ip}，端口=${_relay_port}，用户=${_username:-无}"

      printf -v "$ip_var" '%s' "$_ip"
      printf -v "$port_var" '%s' "$_relay_port"
      printf -v "$username_var" '%s' "${_username:-}"
      printf -v "$password_var" '%s' "${_password:-}"
      return 0
    fi
  fi

  # 未识别为 SOCKS5 URI 或用户直接回车，进入手动输入模式
  if [ -n "$input" ]; then
    warn "无法解析对接串格式，请手动输入各项参数"
    echo ""
  fi

  read -r -p "  落地 IP 地址（回车返回）: " _ip
  [ -n "${_ip:-}" ] || return 2

  read -r -p "  落地 SOCKS 端口（回车默认 1080）: " _relay_port
  _relay_port="${_relay_port:-1080}"
  if ! is_valid_port "$_relay_port"; then
    warn "落地 SOCKS 端口无效。"
    return 1
  fi

  read -r -p "  落地 SOCKS Username（无认证可留空）: " _username
  if [ -n "${_username:-}" ]; then
    read -r -p "  落地 SOCKS Password: " _password
  else
    _password=""
  fi

  printf -v "$ip_var" '%s' "$_ip"
  printf -v "$port_var" '%s' "$_relay_port"
  printf -v "$username_var" '%s' "${_username:-}"
  printf -v "$password_var" '%s' "${_password:-}"
  return 0
}

relay_landing_to_meta_json() {
  local land="$1" ip="$2" port="$3" username="${4:-}" password="${5:-}"
  jq -n --arg id "$land" --arg server "$ip" --arg username "$username" --arg password "$password" --argjson port "$port" '
    {id:$id, server:$server, port:$port, username:$username, password:$password}
  '
}

relay_landing_from_outbound_json() {
  local json="$1" land="$2" tag="$3"
  echo "$json" | jq -c --arg id "$land" --arg tag "$tag" '
    .outbounds[]?
    | select((.tag // "") == $tag and (.type // "") == "socks")
    | {
        id:$id,
        server:(.server // ""),
        port:(.server_port // 0),
        username:(.username // ""),
        password:(.password // "")
      }
  ' | head -n1
}

relay_known_landing_json() {
  local json="$1" land="$2" existing=""
  existing="$(relay_meta_json | jq -c --arg id "$land" '.landings[$id] // empty' 2>/dev/null || true)"
  if [ -n "$existing" ]; then
    echo "$existing"
    return 0
  fi
  existing="$(relay_landing_from_outbound_json "$json" "$land" "$(relay_outbound_tag "" "$land")" 2>/dev/null || true)"
  if [ -n "$existing" ]; then
    echo "$existing"
    return 0
  fi
  existing="$(relay_landing_from_outbound_json "$json" "$land" "$(relay_partial_outbound_tag "$land")" 2>/dev/null || true)"
  if [ -n "$existing" ]; then
    echo "$existing"
    return 0
  fi
  echo "null"
}

relay_landing_display() {
  local landing_json="$1"
  echo "$landing_json" | jq -r '
    "\(.id // "default")（\(.server // ""):\(.port // 0)" +
    (if (.username // "") != "" then "，认证：" + (.username // "") else "，无认证" end) +
    "）"
  '
}

relay_choose_landing_or_return() {
  local json="$1" outvar="$2"
  local selected_land

  relay_prompt_landing_id selected_land || return $?
  relay_choose_landing_by_id_or_return "$json" "$selected_land" "$outvar"
}

relay_choose_landing_by_id_or_return() {
  local json="$1" selected_land="$2" outvar="$3"
  local selected_ip selected_port selected_username selected_password candidate existing choice

  existing="$(relay_known_landing_json "$json" "$selected_land")"

  if echo "$existing" | jq -e 'type == "object" and (.server // "") != ""' >/dev/null 2>&1; then
    echo ""
    echo -e "  ${D}当前落地机：${NC}${UI_TXT}$(relay_landing_display "$existing")${NC}"
    echo ""
    echo -e "  ${C}1.${NC} ${UI_TXT}使用已有落地机${NC}"
    echo -e "  ${C}2.${NC} ${UI_TXT}更新落地机信息${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    read -r -p "  请选择操作: " choice
    case "${choice:-}" in
      1) printf -v "$outvar" '%s' "$existing"; return 0 ;;
      2)
        relay_prompt_landing_details "$selected_land" selected_ip selected_port selected_username selected_password || return $?
        candidate="$(relay_landing_to_meta_json "$selected_land" "$selected_ip" "$selected_port" "$selected_username" "$selected_password")" || return 1
        printf -v "$outvar" '%s' "$candidate"
        return 0
        ;;
      ''|0) return 2 ;;
      *) warn "输入无效：$choice"; return 1 ;;
    esac
  fi

  relay_prompt_landing_details "$selected_land" selected_ip selected_port selected_username selected_password || return $?
  candidate="$(relay_landing_to_meta_json "$selected_land" "$selected_ip" "$selected_port" "$selected_username" "$selected_password")" || return 1
  printf -v "$outvar" '%s' "$candidate"
  return 0
}

# ---------- 全部流量中转 ----------

relay_add() {
  init_manager_env || { pause; return 0; }
  local json lines=() entry_key choice land ip relay_port username password relay_user out_tag inbound landing_json
  json="$(config_load)"

  mapfile -t lines < <(protocol_entry_inventory "$json" | sort_tsv_by_protocol 1 | head -100)
  if [ ${#lines[@]} -eq 0 ]; then
    err "当前没有任何入站节点，请先在「节点管理」里安装节点。"
    pause
    return 1
  fi

  clear
  print_rect_title "本机作为中转机" 48
  echo -e "  ${D}请选择要转发的入站节点：${NC}"
  local i=1 tag proto port
  for line in "${lines[@]}"; do
    IFS=$'\x01' read -r tag proto port <<< "$line"
    echo -e "  ${C}${i}.${NC} ${UI_TXT}${tag}${NC}"
    i=$((i+1))
  done
  echo ""
  echo -e "  ${D}当前已配置全部流量中转：${NC}"
  if ! show_managed_relay_lines "$json"; then
    echo -e "    ${D}暂无全部流量中转${NC}"
  fi
  echo ""
  read -r -p "  请选择编号（回车返回）: " choice
  if [ -z "${choice:-}" ]; then
    return 0
  fi
  if ! [[ "${choice:-}" =~ ^[0-9]+$ ]] || [ "$choice" -lt 1 ] || [ "$choice" -gt "${#lines[@]}" ]; then
    warn "输入无效：$choice"
    pause
    return 0
  fi
  IFS=$'\x01' read -r entry_key _ _ <<< "${lines[$((choice-1))]}"
  inbound="$(find_inbound_by_entry_key "$json" "$entry_key")"

  relay_choose_landing_or_return "$json" landing_json || { pause_unless_cancelled $?; return 0; }
  IFS=$'\x01' read -r land ip relay_port username password < <(
    echo "$landing_json" | jq -r '[.id, .server, ((.port // 0) | tostring), (.username // ""), (.password // "")] | join("\u0001")'
  )

  relay_user="$(relay_user_name "$entry_key" "$land")"
  out_tag="$(relay_outbound_tag "$entry_key" "$land")"

  local new_user new_out updated_json meta_json relay_json
  # 若该入口+落地组合已有中转凭据，优先复用原凭据，避免更新落地地址后老客户端链接失效
  new_user="$(find_user_obj_in_inbound "$inbound" "$relay_user")"
  if [ -z "$new_user" ] && user_db_exists; then
    new_user="$(user_db_load | jq -c --arg ru "$relay_user" '.users.admin.credentials[$ru] // empty' 2>/dev/null || true)"
  fi
  if [ -z "$new_user" ]; then
    new_user="$(build_user_object_from_inbound "$inbound" "$relay_user")" || {
      err "不支持的入站协议，无法生成中转用户。"
      pause
      return 1
    }
  fi
  new_out="$(relay_socks_outbound_json "$out_tag" "$ip" "$relay_port" "$username" "$password")"

  updated_json="$(echo "$json" | jq "${JQ_AUTH_USERS}"'
    .inbounds |= map(
      if .tag == $ek then
        .users = (((.users // []) | map(select((.name // .username // "") != $ru))) + [$nu])
      else
        if .users? then .users |= map(select((.name // .username // "") != $ru)) else . end
      end
    )
    | .outbounds = (
        ((.outbounds // []) | map(
          if (.tag // "") == $ot then $no else . end
        ))
        | if any(.[]?; (.tag // "") == $ot) then . else . + [$no] end
      )
    | .route.rules = (
        ((.route.rules // [])
          | map(select(((auth_users_array | index($ru)) == null) and ((.outbound // "") != $ot)))
        )
        + [{auth_user:[$ru], outbound:$ot}]
      )
  ' --arg ek "$entry_key" --arg ru "$relay_user" --arg ot "$out_tag" --argjson nu "$new_user" --argjson no "$new_out")"
  relay_json="$(relay_meta_upsert_landing_to_json "$(relay_meta_json)" "$landing_json")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$(meta_load)" "$relay_json")" || return 1
  updated_json="$(relay_project_partial_state_with_meta "$updated_json" "$meta_json")" || {
    err "路由更新失败，未写入配置。"
    pause
    return 1
  }
  local _relay_ok=0
  if user_db_exists; then
    local db_json
    sync_user_usage_counters || true
    db_json="$(user_db_load)"
    db_json="$(user_db_on_node_added "$db_json" "$relay_user")"
    _relay_apply_with_db() { _USER_KEEP_LATEST_DB=1 _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_apply_changes "$1" "$2" "$3"; }
    if run_with_spinner "正在应用中转配置..." _relay_apply_with_db "$db_json" "$updated_json" "$meta_json"; then
      _relay_ok=1
    fi
  else
    _relay_apply_plain() { _CONFIG_APPLY_QUIET_OK=1 config_and_meta_apply "$1" "$2"; }
    if run_with_spinner "正在应用中转配置..." _relay_apply_plain "$updated_json" "$meta_json"; then
      _relay_ok=1
    fi
  fi
  if [ "$_relay_ok" -eq 1 ]; then
    ok "全部流量中转已添加：${relay_user}（落地 SOCKS：${ip}:${relay_port}）"
  else
    warn "全部流量中转添加失败。"
  fi
  pause
  return 0
}

# ---------- 部分流量中转元数据 ----------

relay_meta_json_from_meta() {
  local meta_json="$1"
  echo "$meta_json" | jq -c '
    (.relay // {}) as $relay
    | ($relay.landing // null) as $legacy_landing
    | (
        if (($relay.landings // null) | type) == "object" then
          ($relay.landings // {})
        elif (($legacy_landing // null) | type) == "object" then
          {($legacy_landing.id // "default"): $legacy_landing}
        else
          {}
        end
      ) as $landings
    | ($legacy_landing.id // "default") as $legacy_id
    | {
        landings: $landings,
        rules: [
          ($relay.rules // [])[]?
          | (.landing_id = (.landing_id // $legacy_id))
          | select((.tag // "") != "" and (.file // "") != "" and (.landing_id // "") != "")
        ]
      }
  '
}

relay_meta_json() {
  relay_meta_json_from_meta "$(meta_load)"
}

relay_meta_rules_json() {
  relay_meta_json | jq -c '[.rules[]? | select((.tag // "") != "" and (.file // "") != "" and (.landing_id // "") != "")] | unique_by(.tag)'
}

relay_meta_landings_json() {
  relay_meta_json | jq -c '.landings // {}'
}

relay_meta_save_obj() {
  local relay_json="$1" meta_json
  meta_json="$(meta_load)"
  meta_json="$(echo "$meta_json" | jq --argjson r "$relay_json" '.relay = $r')" || return 1
  meta_save "$meta_json"
}

relay_meta_save_rules_obj() {
  local relay_json="$1"
  relay_json="$(echo "$relay_json" | jq '
    .landings = (.landings // {})
    | .rules = (.rules // [])
  ')" || return 1
  relay_meta_save_obj "$relay_json"
}

relay_meta_normalize_obj() {
  local relay_json="$1"
  echo "$relay_json" | jq -c '
    .landings = (.landings // {})
    | .rules = (.rules // [])
  '
}

relay_meta_replace_in_meta_json() {
  local meta_json="$1" relay_json="$2" normalized
  normalized="$(relay_meta_normalize_obj "$relay_json")" || return 1
  echo "$meta_json" | jq --argjson r "$normalized" '.relay = $r'
}

relay_meta_upsert_landing() {
  local landing_json="$1" relay_json
  relay_json="$(relay_meta_json | jq --argjson landing "$landing_json" '
    .landings = (.landings // {})
    | .landings[$landing.id] = $landing
  ')" || return 1
  relay_meta_save_rules_obj "$relay_json"
}

relay_rule_tag_for_file() {
  local file="$1" base tag
  base="${file%.srs}"
  tag="${base//[^A-Za-z0-9_-]/-}"
  echo "relay-${tag}"
}

relay_rule_url_for_file() {
  echo "${RELAY_RULE_BASE_URL}/$1"
}

relay_meta_upsert_landing_to_json() {
  local relay_json="$1" landing_json="$2"
  echo "$relay_json" | jq --argjson landing "$landing_json" '
    .landings = (.landings // {})
    | .landings[$landing.id] = $landing
  '
}

relay_rule_add_meta_to_json() {
  local relay_json="$1" name="$2" file="$3" landing_json="$4" tag url
  tag="$(relay_rule_tag_for_file "$file")"
  url="$(relay_rule_url_for_file "$file")"
  echo "$relay_json" | jq --arg name "$name" --arg file "$file" --arg tag "$tag" --arg url "$url" --argjson landing "$landing_json" '
    .landings = (.landings // {})
    | .landings[$landing.id] = $landing
    | .rules = (
        ((.rules // []) | map(select((.tag // "") != $tag)))
        + [{name:$name,file:$file,tag:$tag,url:$url,landing_id:$landing.id}]
      )
  '
}

relay_rule_remove_meta_by_tags_json_from() {
  local relay_json="$1" tags_json="$2"
  echo "$relay_json" | jq --argjson tags "$tags_json" '
    .rules = [
      (.rules // [])[]
      | (.tag // "") as $tag
      | select(($tags | index($tag)) == null)
    ]
  '
}

relay_rule_remove_meta_by_files_json_from() {
  local relay_json="$1" files_json="$2"
  echo "$relay_json" | jq --argjson files "$files_json" '
    .rules = [
      (.rules // [])[]
      | (.file // "") as $file
      | select(($files | index($file)) == null)
    ]
  '
}

relay_normalize_rule_file() {
  split_rule_normalize_file "$@"
}

relay_validate_rule_file() {
  split_rule_validate_remote_file "$@"
}

relay_preset_rule() {
  split_rule_preset_item "$@"
}

relay_rule_add_meta() {
  local name="$1" file="$2" landing_json="$3" relay_json
  relay_json="$(relay_rule_add_meta_to_json "$(relay_meta_json)" "$name" "$file" "$landing_json")" || return 1
  relay_meta_save_rules_obj "$relay_json"
}

relay_rule_remove_meta_by_tags_json() {
  local tags_json="$1" relay_json
  relay_json="$(relay_rule_remove_meta_by_tags_json_from "$(relay_meta_json)" "$tags_json")" || return 1
  relay_meta_save_rules_obj "$relay_json"
}

relay_rule_remove_meta_by_files_json() {
  local files_json="$1" relay_json
  relay_json="$(relay_rule_remove_meta_by_files_json_from "$(relay_meta_json)" "$files_json")" || return 1
  relay_meta_save_rules_obj "$relay_json"
}

relay_rule_clear_meta() {
  relay_meta_save_obj '{"landings":{},"rules":[]}'
}

relay_rules_count() {
  relay_meta_rules_json | jq 'length'
}

relay_rules_print_summary() {
  local relay_json rules_json count
  relay_json="$(relay_meta_json)"
  rules_json="$(echo "$relay_json" | jq -c '.rules // []')"
  count="$(echo "$rules_json" | jq 'length')"
  if [ "$count" -eq 0 ]; then
    echo "部分流量转发：无"
    return 0
  fi
  echo "部分流量转发："
  echo "$relay_json" | jq -r '
    (.landings // {}) as $landings
    | (.rules // [])
    | sort_by(.landing_id // "", .name // "")
    | group_by(.landing_id // "")
    | .[]
    | (.[0].landing_id // "未设置") as $landing_id
    | "  - \($landing_id)：\([.[].name] | join("、"))"
  '
}

relay_rules_print_numbered() {
  local idx=0 file name display landing
  while IFS=$'\x01' read -r file name landing; do
    [ -z "$file" ] && continue
    idx=$((idx+1))
    display="$(split_rule_preset_display_name "$file")"
    [ -n "$display" ] || display="$name"
    [ -n "$display" ] || display="$file"
    printf '  %s. %s -> %s：%s\n' "$idx" "$display" "$landing" "$file"
  done < <(relay_meta_rules_json | jq -r '.[] | (.file // "") + "" + (.name // "") + "" + (.landing_id // "")')
}

relay_select_or_prompt_partial_landing() {
  local json="$1" outvar="$2"
  relay_choose_landing_or_return "$json" "$outvar"
}

relay_config_project_json() {
  local json="$1" rules_json="$2" landings_json="$3"
  echo "$json" | jq \
    --argjson rules "$rules_json" \
    --argjson landings "$landings_json" '
    def socks_out($tag; $landing):
      ({type:"socks", tag:$tag, server:($landing.server // ""), server_port:(($landing.port // 0) | tonumber)}
      | if (($landing.username // "") != "") then . + {username:$landing.username, password:($landing.password // "")} else . end);
    def rule_set_array:
      ((.rule_set // []) | if type == "array" then . else [.] end);
    ($rules | map(.tag // "") | unique) as $managed_tags
    |
    ($rules | map(.landing_id // "") | unique | map(select(. != "" and (($landings[.] // null) != null)))) as $used_landings
    |
    .route = (.route // {"rules":[],"final":"reject"})
    | .route.rules = (.route.rules // [])
    | .route.rules = (
        .route.rules
        | map(select(
            (((.outbound // "") == "relay-partial") | not)
            and (((.outbound // "") | startswith("relay-")) | not)
            and ((rule_set_array | any(. as $tag | ($managed_tags | index($tag)) != null)) | not)
          ))
      )
    | .route.rule_set = (
        ((.route.rule_set // [])
          | map((.tag // "") as $tag | select(($managed_tags | index($tag)) == null))
        )
        + (if (($rules | length) > 0 and ($used_landings | length) > 0) then
            ($rules | map(. as $rule | select(($used_landings | index($rule.landing_id // "")) != null) | {type:"remote", tag:$rule.tag, format:"binary", url:$rule.url, http_client:{version:2,detour:"direct"}}))
          else [] end)
      )
    | .outbounds = (
        ((.outbounds // [])
          | map(
              (.tag // "") as $tag
              | if ($tag | startswith("to-")) and (($landings[($tag | sub("^to-"; ""))] // null) != null) then
                  socks_out($tag; $landings[($tag | sub("^to-"; ""))])
                else .
                end
            )
          | map(select(((.tag // "") != "relay-partial") and (((.tag // "") | startswith("relay-")) | not)))
        )
        + (if ($used_landings | length) > 0 then
            ($used_landings | map(. as $landing_id | socks_out(("relay-" + $landing_id); $landings[$landing_id])))
          else [] end)
      )
  '
}

relay_project_partial_state_with_meta() {
  local json="$1" meta_json="$2" relay_json rules_json landings_json projected
  relay_json="$(relay_meta_json_from_meta "$meta_json")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  rules_json="$(echo "$relay_json" | jq -c '[.rules[]? | select((.tag // "") != "" and (.file // "") != "" and (.landing_id // "") != "")] | unique_by(.tag)')" || return 1
  landings_json="$(echo "$relay_json" | jq -c '.landings // {}')" || return 1
  projected="$(relay_config_project_json "$json" "$rules_json" "$landings_json")" || return 1
  route_rebuild "$projected" "$meta_json"
}

relay_project_partial_state() {
  relay_project_partial_state_with_meta "$1" "$(meta_load)"
}

relay_apply_meta_json_state() {
  local meta_json="$1" json projected normalized_relay
  normalized_relay="$(relay_meta_json_from_meta "$meta_json")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$normalized_relay")" || return 1
  json="$(config_load)"
  projected="$(relay_project_partial_state_with_meta "$json" "$meta_json")" || return 1
  _CONFIG_APPLY_QUIET_OK=1 config_and_meta_apply "$projected" "$meta_json"
}

relay_apply_partial_state() {
  relay_apply_meta_json_state "$(meta_load)"
}

relay_add_preset_rules() {
  local raw="$1" picks=() names=() files=() pick preset item name file landing_json json files_json has_warp_conflict=0
  local meta_json relay_json warp_json
  init_manager_env || return 1
  json="$(config_load)"
  mapfile -t picks < <(parse_plus_selections "$raw")
  [ "${#picks[@]}" -gt 0 ] || return 1
  for pick in "${picks[@]}"; do
    if ! [[ "$pick" =~ ^[2-7]$ ]]; then
      err "只能使用 2-7，并用 + 连接。"
      pause
      return 1
    fi
  done
  for pick in "${picks[@]}"; do
    preset=$((pick - 1))
    item="$(relay_preset_rule "$preset")" || return 1
    name="${item%%|*}"
    file="${item#*|}"
    names+=("$name")
    files+=("$file")
  done
  files_json="$(split_rule_files_json_from_args "${files[@]}")" || return 1
  if split_rule_has_warp_conflicts "$files_json"; then
    has_warp_conflict=1
    split_rule_confirm_warp_to_relay "$files_json" || return 0
  fi
  relay_select_or_prompt_partial_landing "$json" landing_json || { pause_unless_cancelled $?; return 0; }
  meta_json="$(meta_load)"
  warp_json="$(warp_rule_remove_meta_by_files_json_from "$(warp_meta_json)" "$files_json")" || return 1
  relay_json="$(relay_meta_json)"
  for pick in "${!files[@]}"; do
    relay_json="$(relay_rule_add_meta_to_json "$relay_json" "${names[$pick]}" "${files[$pick]}" "$landing_json")" || return 1
  done
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  relay_apply_meta_json_state "$meta_json" || return 1
  ok "部分流量中转规则已应用。"
  pause
}

relay_custom_rule_menu() {
  local raw file name landing_json json files_json has_warp_conflict=0 meta_json relay_json warp_json
  init_manager_env || return 1
  json="$(config_load)"
  clear
  print_rect_title "自定义网站规则" 50
  echo -e "  ${D}说明：填入 SagerNet 规则名（如 openai），该网站流量将转发至所选落地机。${NC}"
  echo -e "  ${D}规则列表：${RELAY_RULE_LOOKUP_URL}${NC}"
  echo ""
  read -r -p "  请输入规则名（回车返回）: " raw
  [ -n "${raw:-}" ] || return 0
  file="$(relay_normalize_rule_file "$raw")" || { pause; return 1; }
  if ! relay_validate_rule_file "$file"; then
    err "未在 SagerNet rule-set 中找到：$file"
    pause
    return 1
  fi
  name="自定义：${file%.srs}"
  files_json="$(split_rule_files_json_from_args "$file")" || return 1
  if split_rule_has_warp_conflicts "$files_json"; then
    has_warp_conflict=1
    split_rule_confirm_warp_to_relay "$files_json" || return 0
  fi
  relay_select_or_prompt_partial_landing "$json" landing_json || { pause_unless_cancelled $?; return 0; }
  meta_json="$(meta_load)"
  warp_json="$(warp_rule_remove_meta_by_files_json_from "$(warp_meta_json)" "$files_json")" || return 1
  relay_json="$(relay_rule_add_meta_to_json "$(relay_meta_json)" "$name" "$file" "$landing_json")" || return 1
  meta_json="$(warp_meta_replace_in_meta_json "$meta_json" "$warp_json")" || return 1
  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  relay_apply_meta_json_state "$meta_json" || return 1
  ok "自定义部分流量中转已添加：$file"
  pause
}

# ---------- 删除中转规则 ----------

relay_delete() {
  init_manager_env || { pause; return 0; }
  local json lines=() node_lines=() partial_json partial_count item_lines=() choice picks=()
  local updated_json line entry relay_user out_tag node_key users_json type payload display idx part
  local partial_changed=0 full_changed=0 has_delete_all=0 tags_json tag final_json meta_json relay_json
  local -a selected_tags=()

  json="$(config_load)"
  mapfile -t lines < <(relay_list_table "$json")
  mapfile -t node_lines < <(
    printf '%s\n' "${lines[@]}" | awk -F '\x01' '
      function node_part(s) { sub(/@.*/, "", s); return s }
      NF>=2 {
        node=node_part($2)
        if (!(node in seen)) {
          seen[node]=1
          print $1 "\001" node "\001" $3
        }
      }' | sort_tsv_by_protocol 2
  )
  partial_json="$(relay_meta_rules_json)"
  partial_count="$(echo "$partial_json" | jq 'length')"
  if [ ${#node_lines[@]} -eq 0 ] && [ "$partial_count" -eq 0 ]; then
    warn "当前没有中转规则。"
    pause
    return 0
  fi

  clear
  print_rect_title "删除中转规则" 50
  local i=1
  if [ ${#node_lines[@]} -gt 0 ]; then
    echo -e "  ${D}全部流量转发至落地机：${NC}"
    for line in "${node_lines[@]}"; do
      IFS=$'\x01' read -r entry relay_user out_tag <<< "$line"
      display="全部流量：${relay_user}"
      item_lines+=("full"$'\x01'"$relay_user"$'\x01'"$display")
      echo -e "  ${C}${i}.${NC} ${UI_TXT}${display}${NC}"
      i=$((i+1))
    done
  fi
  if [ "$partial_count" -gt 0 ]; then
    echo -e "  ${D}部分流量转发至落地机：${NC}"
    while IFS=$'\x01' read -r tag display; do
      item_lines+=("partial"$'\x01'"$tag"$'\x01'"部分流量：${display}")
      echo -e "  ${C}${i}.${NC} ${UI_TXT}部分流量：${display}${NC}"
      i=$((i+1))
    done < <(echo "$partial_json" | jq -r '.[] | [(.tag // ""), ((.landing_id // "未设置") + "：" + (.name // "") + "：" + (.file // ""))] | join("\u0001")')
  fi
  echo ""
  echo -e "  ${R}99.${NC} ${UI_TXT}删除全部中转规则${NC}"
  echo -e "  ${D}0. 返回${NC}"
  echo ""
  echo -e "  ${D}提示：多个编号用 + 连接，例如 1+3${NC}"
  read -r -p "  请输入要删除的编号（回车返回）: " choice
  [ -n "${choice:-}" ] || return 0
  [ "$choice" = "0" ] && return 0

  mapfile -t picks < <(parse_plus_selections "$choice")
  [ "${#picks[@]}" -gt 0 ] || { warn "未选择任何中转规则。"; pause; return 0; }
  for part in "${picks[@]}"; do
    [ "$part" = "99" ] && has_delete_all=1
  done
  if [ "$has_delete_all" = "1" ]; then
    if [ "${#picks[@]}" -ne 1 ]; then
      err "删除全部中转规则不能和其他编号一起使用。"
      pause
      return 1
    fi
    ask_confirm_yn "确认删除全部中转规则？[y/N]: " || return 0
  fi

  updated_json="$json"
  meta_json="$(meta_load)"
  relay_json="$(relay_meta_json)"
  if [ "$has_delete_all" = "1" ]; then
    for line in "${node_lines[@]}"; do
      IFS=$'\x01' read -r entry node_key out_tag <<< "$line"
      users_json="$({
        printf '%s\n' "${lines[@]}" | awk -F '\x01' -v n="$node_key" '
          function node_part(s) { sub(/@.*/, "", s); return s }
          node_part($2)==n { print $2 }'
      } | awk 'NF' | sort -u | jq -R . | jq -s '.')"
      updated_json="$(remove_relays_by_user_names "$updated_json" "$users_json")" || {
        err "删除全部流量中转失败，未写入配置。"
        pause
        return 1
      }
      full_changed=1
    done
    relay_json='{"landings":{},"rules":[]}'
    [ "$partial_count" -gt 0 ] && partial_changed=1
  else
    for part in "${picks[@]}"; do
      if ! [[ "$part" =~ ^[0-9]+$ ]] || [ "$part" -lt 1 ] || [ "$part" -gt "${#item_lines[@]}" ]; then
        err "编号超出范围：$part"
        pause
        return 1
      fi
      idx=$((part-1))
      IFS=$'\x01' read -r type payload display <<< "${item_lines[$idx]}"
      case "$type" in
        full)
          node_key="$payload"
          users_json="$({
            printf '%s\n' "${lines[@]}" | awk -F '\x01' -v n="$node_key" '
              function node_part(s) { sub(/@.*/, "", s); return s }
              node_part($2)==n { print $2 }'
          } | awk 'NF' | sort -u | jq -R . | jq -s '.')"
          updated_json="$(remove_relays_by_user_names "$updated_json" "$users_json")" || {
            err "删除全部流量中转失败，未写入配置。"
            pause
            return 1
          }
          full_changed=1
          ;;
        partial)
          selected_tags+=("$payload")
          partial_changed=1
          ;;
      esac
    done
    if [ ${#selected_tags[@]} -gt 0 ]; then
      tags_json="$(printf '%s\n' "${selected_tags[@]}" | jq -R . | jq -s '.')" || { pause; return 1; }
      relay_json="$(relay_rule_remove_meta_by_tags_json_from "$relay_json" "$tags_json")" || return 1
    fi
  fi

  meta_json="$(relay_meta_replace_in_meta_json "$meta_json" "$relay_json")" || return 1
  final_json="$(relay_project_partial_state_with_meta "$updated_json" "$meta_json")" || {
    err "中转规则更新失败，未写入配置。"
    pause
    return 1
  }

  local _delete_ok=0
  if user_db_exists; then
    local db_json
    sync_user_usage_counters || true
    db_json="$(user_db_load)"
    db_json="$(user_db_cleanup_missing_nodes "$db_json" "$final_json")"
    _relay_del_with_db() { _USER_KEEP_LATEST_DB=1 _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_apply_changes "$1" "$2" "$3"; }
    if run_with_spinner "正在删除中转规则并应用配置..." _relay_del_with_db "$db_json" "$final_json" "$meta_json"; then
      _delete_ok=1
    fi
  else
    _relay_del_plain() { _CONFIG_APPLY_QUIET_OK=1 config_and_meta_apply "$1" "$2"; }
    if run_with_spinner "正在删除中转规则并应用配置..." _relay_del_plain "$final_json" "$meta_json"; then
      _delete_ok=1
    fi
  fi

  if [ "$_delete_ok" -eq 1 ]; then
    if [ "$full_changed" -eq 1 ] && [ "$partial_changed" -eq 1 ]; then
      ok "中转规则已删除。"
    elif [ "$full_changed" -eq 1 ]; then
      ok "全部流量中转已删除。"
    else
      ok "部分流量中转已删除。"
    fi
  else
    warn "中转规则删除失败。"
  fi
  pause
  return 0
}

# ---------- 中转管理主菜单 ----------

manage_relay_nodes() {
  init_manager_env || { pause; return 0; }
  while true; do
    clear
    local json act count
    json="$(config_load)"
    print_rect_title "中转管理" 54
    echo -e "  ${D}说明：先在落地机安装 SOCKS5 并复制对接串，再到这里粘贴即可对接。${NC}"
    echo ""
    ui_thin_hr 54
    echo -e "  ${D}当前中转规则：${NC}"
    while IFS= read -r line; do
      echo "  $line"
    done < <(relay_full_summary_lines "$json")
    echo ""
    while IFS= read -r line; do
      echo "  $line"
    done < <(split_rule_overview_lines)
    ui_thin_hr 54
    ui_section "全部流量转发至落地机"
    echo -e "    ${C}1.${NC} ${UI_TXT}本机作为中转机${NC}"
    ui_section "部分流量转发至落地机"
    echo -e "    ${C}2.${NC} ${UI_TXT}AI 服务${NC}"
    echo -e "    ${C}3.${NC} ${UI_TXT}Google${NC}"
    echo -e "    ${C}4.${NC} ${UI_TXT}Netflix${NC}"
    echo -e "    ${C}5.${NC} ${UI_TXT}Disney+${NC}"
    echo -e "    ${C}6.${NC} ${UI_TXT}YouTube${NC}"
    echo -e "    ${C}7.${NC} ${UI_TXT}TikTok${NC}"
    echo -e "    ${C}8.${NC} ${UI_TXT}自定义网站规则${NC}"
    count="$(relay_rules_count)"
    if [ "$count" -gt 0 ] || relay_list_table "$json" | awk 'NF {found=1} END {exit !found}'; then
      echo -e "    ${R}9.${NC} ${UI_TXT}删除中转规则${NC}"
    fi
    echo -e "    ${D}0. 返回${NC}"
    echo ""
    echo -e "  ${D}提示：2-7 支持多选（如 2+4+7）${NC}"
    read -r -p "  请选择操作（回车返回）: " act
    case "${act:-}" in
      1) relay_add || true ;;
      8) relay_custom_rule_menu || true ;;
      9) relay_delete || true ;;
      0|q|Q|"") return 0 ;;
      *+*|[2-7]) relay_add_preset_rules "$act" || true ;;
      *) warn "无效输入：$act"; sleep 1 ;;
    esac
  done
}

# >>>>>>>>> END MODULE: 40_relay.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 50_v2ray_api.sh <<<<<<<<<<<
# ============================================================
# 模块: 50_v2ray_api.sh
# 职责: gRPC 流量统计查询、meta 存储、grpcurl 安装
# 依赖: 00_base.sh, 01_utils.sh
# ============================================================

# ---------- Proto 文件管理 ----------

ensure_v2ray_api_proto_files() {
  mkdir -p /etc/sing-box
  cat > "$V2RAY_PROTO_V2RAY" <<'EOF_V2V'
syntax = "proto3";
package v2ray.core.app.stats.command;
message GetStatsRequest { string name = 1; bool reset = 2; }
message Stat { string name = 1; int64 value = 2; }
message GetStatsResponse { Stat stat = 1; }
message QueryStatsRequest { string pattern = 1; bool reset = 2; repeated string patterns = 3; bool regexp = 4; }
message QueryStatsResponse { repeated Stat stat = 1; }
message SysStatsRequest {}
message SysStatsResponse {
  uint32 NumGoroutine = 1; uint32 NumGC = 2; uint64 Alloc = 3; uint64 TotalAlloc = 4;
  uint64 Sys = 5; uint64 Mallocs = 6; uint64 Frees = 7; uint64 LiveObjects = 8; uint64 PauseTotalNs = 9; uint32 Uptime = 10;
}
service StatsService {
  rpc GetStats (GetStatsRequest) returns (GetStatsResponse);
  rpc QueryStats (QueryStatsRequest) returns (QueryStatsResponse);
  rpc GetSysStats (SysStatsRequest) returns (SysStatsResponse);
}
EOF_V2V
}

# ---------- grpcurl 管理 ----------

ensure_grpcurl() {
  if [ -x "$GRPCURL_BIN" ]; then
    return 0
  fi
  local ver="${GRPCURL_PINNED_VERSION:-1.9.3}" asset_name download_url tmp_dir
  case "$(uname -m)" in
    x86_64) asset_name="grpcurl_${ver}_linux_x86_64.tar.gz" ;;
    aarch64|arm64) asset_name="grpcurl_${ver}_linux_arm64.tar.gz" ;;
    *)
      warn "当前 CPU 架构不支持自动安装流量统计组件：$(uname -m)"
      return 1
      ;;
  esac
  download_url="https://github.com/fullstorydev/grpcurl/releases/download/v${ver}/${asset_name}"
  tmp_dir="$(make_disk_tmp_dir sb-install)" || { warn "创建临时目录失败。"; return 1; }
  if ! download_file "$download_url" "$tmp_dir/grpcurl.tar.gz" 20 3 "下载流量统计组件 (v${ver})"; then
    rm -rf "$tmp_dir"
    warn "下载流量统计组件失败。"
    return 1
  fi
  tar -xzf "$tmp_dir/grpcurl.tar.gz" -C "$tmp_dir" || { rm -rf "$tmp_dir"; warn "流量统计组件解压失败。"; return 1; }
  [ -f "$tmp_dir/grpcurl" ] || { rm -rf "$tmp_dir"; warn "流量统计组件安装包不完整。"; return 1; }
  install -m 755 "$tmp_dir/grpcurl" "$GRPCURL_BIN" || { rm -rf "$tmp_dir"; warn "流量统计组件安装失败。"; return 1; }
  rm -rf "$tmp_dir"
  return 0
}

ensure_grpcurl_logged() {
  if [ -x "$GRPCURL_BIN" ]; then
    return 0
  fi
  if ensure_grpcurl; then
    return 0
  fi
  warn "流量统计组件安装失败，用户流量可能无法统计。"
  return 1
}

# ---------- V2Ray API 配置注入 ----------

ensure_v2ray_api_on_json() {
  local json="$1"
  local users_json
  users_json="$(
    echo "$json" | jq -c "${JQ_AUTH_USERS}"'
      [
        .route.rules[]?
        | auth_users_array[]?
        | select(length > 0)
      ] | unique | sort
    '
  )"
  echo "$json" | jq --arg listen "$V2RAY_API_LISTEN" --argjson users "$users_json" '
    .experimental = (.experimental // {})
    | .experimental.v2ray_api = (.experimental.v2ray_api // {})
    | .experimental.v2ray_api.listen = $listen
    | .experimental.v2ray_api.stats = {
        "enabled": true,
        "users": $users
      }
  '
}

# ---------- 流量查询 ----------

v2ray_api_query() {
  local method="$1" payload="$2"
  [ -x "$GRPCURL_BIN" ] || { warn "缺少流量统计组件，暂时无法统计流量。"; return 1; }
  [ -s "$V2RAY_PROTO_V2RAY" ] || ensure_v2ray_api_proto_files || return 1
  "$GRPCURL_BIN" -plaintext -connect-timeout 2 -max-time 3 \
    -import-path "$(dirname "$V2RAY_PROTO_V2RAY")" -proto "$(basename "$V2RAY_PROTO_V2RAY")" \
    -d "$payload" "$V2RAY_API_LISTEN" "v2ray.core.app.stats.command.StatsService/$method"
}

query_v2ray_api_stats_json() {
  local out
  out="$(v2ray_api_query QueryStats '{"patterns":["user>>>"],"reset":false,"regexp":false}')" || return 1
  printf '%s' "$out" | jq -ce '(.stat // []) | select(type == "array")'
}

query_v2ray_api_uptime() {
  local out
  out="$(v2ray_api_query GetSysStats '{}')" || return 1
  printf '%s' "$out" | jq -er '(.Uptime // .uptime // 0) | tonumber | select(. >= 0)'
}

query_usage_snapshot() {
  local before after last stats monotonic
  before="$(singbox_process_token)" || return 1
  stats="$(query_v2ray_api_stats_json)" || return 1
  last="$(query_v2ray_api_uptime)" || return 1
  monotonic="$(awk '{print int($1)}' /proc/uptime)" || return 1
  after="$(singbox_process_token)" || return 1
  [ "$before" = "$after" ] || return 1
  jq -nc --arg process "$after" --argjson start "$((monotonic - last))" --argjson stats "$stats" \
    '{process:$process, start:$start, stats:$stats}'
}

# 纯变换：按完整 auth_user 保存基线，再聚合业务用户。start 用单调时钟，避免 NTP 校时误判。
account_usage_snapshot() {
  local db="$1" snapshot="$2"
  printf '%s' "$db" | jq --argjson snap "$snapshot" '
    def business($name): if ($name|contains("@")) then ($name|split("@")[1]) else "admin" end;
    def delta($now; $old): if $now >= $old then $now-$old else $now end;
    . as $db
    | (.meta.usage // {}) as $prev
    | (($prev.process // "") != $snap.process or (($prev.start // 0) - $snap.start | fabs) > 2) as $new_epoch
    | (reduce ($snap.stats[]? | select((.name // "")|test("^user>>>.+>>>traffic>>>(uplink|downlink)$"))) as $s
        ({}; ($s.name|capture("^user>>>(?<user>.+)>>>traffic>>>(?<dir>uplink|downlink)$")) as $m
          | .[$m.user][$m.dir] = (($s.value // 0)|tonumber))) as $live
    | (reduce ($live|to_entries[]) as $item ({};
        business($item.key) as $u
        | ($item.value.uplink // 0) as $up | ($item.value.downlink // 0) as $down
        | (if $new_epoch then {} else ($prev.counters[$item.key] // {}) end) as $old
        | .[$u].up = ((.[$u].up // 0) + delta($up; ($old.uplink // 0)))
        | .[$u].down = ((.[$u].down // 0) + delta($down; ($old.downlink // 0)))
        | .[$u].live_up = ((.[$u].live_up // 0) + $up)
        | .[$u].live_down = ((.[$u].live_down // 0) + $down))) as $usage
    | .users |= with_entries(
        .key as $u | .value as $v | ($usage[$u] // {}) as $n
        # 首次从旧版迁移：沿用旧聚合基线结算一次，然后保存节点基线。
        | .value.used_up_bytes = (($v.used_up_bytes // 0) +
            (if $prev.process == null then delta(($n.live_up // 0); ($v.last_live_up_bytes // 0)) else ($n.up // 0) end))
        | .value.used_down_bytes = (($v.used_down_bytes // 0) +
            (if $prev.process == null then delta(($n.live_down // 0); ($v.last_live_down_bytes // 0)) else ($n.down // 0) end))
        | .value.last_live_up_bytes = ($n.live_up // 0)
        | .value.last_live_down_bytes = ($n.live_down // 0))
    | .meta.usage = {
        process:$snap.process,
        start:(if $new_epoch then $snap.start else $prev.start end),
        counters:((if $new_epoch then {} else ($prev.counters // {}) end) * $live)
      }
  '
}

sync_user_usage_counters() {
  with_manager_lock _sync_user_usage_counters_body || return $?
  _LAST_USAGE_SYNC_TS="$(date +%s)"
  return 0
}

# 交互展示专用短缓存采样：默认 10 秒内复用上次采样结果，避免翻页/切子菜单反复启动 grpcurl 卡顿
sync_user_usage_counters_cached() {
  local max_age="${1:-10}" now
  now="$(date +%s)"
  if [ -n "${_LAST_USAGE_SYNC_TS:-}" ] && [ $((now - _LAST_USAGE_SYNC_TS)) -ge 0 ] && [ $((now - _LAST_USAGE_SYNC_TS)) -lt "$max_age" ]; then
    return 0
  fi
  sync_user_usage_counters
}

_sync_user_usage_counters_body() {
  user_db_exists || return 0
  singbox_service_active || return 0
  # 尚未启用统计的首次安装，不读取不存在的 API。
  jq -e '.experimental.v2ray_api.stats.enabled == true' "$CONFIG_FILE" >/dev/null 2>&1 || return 0
  local snapshot db_json
  snapshot="$(query_usage_snapshot)" || { warn "流量采样失败，本次保持原统计数据不变。"; return 1; }
  db_json="$(account_usage_snapshot "$(user_db_load)" "$snapshot")" || return 1
  user_db_save "$db_json" || { warn "流量数据保存失败。"; tech_detail "$USER_DB_FILE"; return 1; }
}

# ---------- Meta 存储（Reality 公钥、分流与跳跃元数据） ----------

meta_load() {
  if [ -s "$META_FILE" ]; then
    if jq -e 'type == "object"' "$META_FILE" >/dev/null 2>&1; then
      cat "$META_FILE"
      return 0
    fi
    backup_corrupt_json_file "$META_FILE"
  fi
  echo '{}'
}

meta_save() {
  with_manager_lock _meta_save_body "$@"
}

_meta_save_body() {
  local meta_json="$1"
  atomic_write_json_file "$META_FILE" "$meta_json" "节点元数据"
}

meta_get_reality_public_key() {
  local tag="$1"
  meta_load | jq -r --arg t "$tag" '.[$t].public_key // ""'
}

# >>>>>>>>> END MODULE: 50_v2ray_api.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 60_user_db.sh <<<<<<<<<<<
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

# >>>>>>>>> END MODULE: 60_user_db.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 61_user_manager.sh <<<<<<<<<<<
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

# >>>>>>>>> END MODULE: 61_user_manager.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 62_user_menu.sh <<<<<<<<<<<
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

# >>>>>>>>> END MODULE: 62_user_menu.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 63_telegram_bot.sh <<<<<<<<<<<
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
#!/usr/bin/env python3
import contextlib
import datetime
import fcntl
import hmac
import http.server
import json
import logging
import os
import re
import secrets
import shutil
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

CONFIG_PATH = sys.argv[1] if len(sys.argv) > 1 else "/etc/sing-box-manager/telegram.json"
LOCK_PATH = os.environ.get("SB_LOCK_FILE") or "/var/lock/singbox-manager.lock"
REPORT_ONLINE_SECONDS = 900
TASK_TTL_SECONDS = 600
MAX_REQUEST_BYTES = 1024 * 1024  # 1 MiB ceiling against malformed/oversized POST payloads
TASK_EVENTS_LOCK = threading.Lock()
TASK_EVENTS = {}


def get_vps_event(vps_id):
    with TASK_EVENTS_LOCK:
        ev = TASK_EVENTS.get(vps_id)
        if ev is None:
            ev = threading.Event()
            TASK_EVENTS[vps_id] = ev
        return ev


def notify_vps_task(vps_id):
    if not vps_id:
        return
    get_vps_event(vps_id).set()


def vps_offline_notify_enabled(cfg, vps_id):
    vcfg = (cfg.get("vps_settings") or {}).get(vps_id) or {}
    return bool(vcfg.get("offline_notify", True))


def admin_notify_enabled(cfg, admin_id):
    settings = (cfg.get("user_settings") or {}).get(str(admin_id)) or {}
    return bool(settings.get("notify", True))


def send_admin_alert(cfg, text):
    for admin_id in cfg.get("admin_chat_ids") or []:
        if admin_notify_enabled(cfg, admin_id):
            send_message(admin_id, text)

logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
)
logger = logging.getLogger("sb-tg-center")


def load_config():
    if not os.path.exists(CONFIG_PATH):
        return {}
    try:
        with open(CONFIG_PATH, "r", encoding="utf-8") as f:
            data = json.load(f)
            return data if isinstance(data, dict) else {}
    except Exception as exc:
        logger.warning("Failed to parse %s: %s", CONFIG_PATH, exc)
        try:
            backup = f"{CONFIG_PATH}.corrupt.{int(time.time())}"
            if not os.path.exists(backup):
                shutil.copy2(CONFIG_PATH, backup)
        except OSError:
            pass
        return {}


def save_config(cfg):
    # 与 bash 端 with_manager_lock 共享同一个 lock 文件。
    # 这是"单次写"的对外入口，自带文件锁。RMW（load→改→save）必须用 cfg_lock() 包，
    # 否则 load 和 save 之间存在间隙，跨进程 RMW 仍会丢更新。
    with file_lock():
        save_config_unlocked(cfg)


@contextlib.contextmanager
def file_lock():
    """跨进程文件锁，与 bash with_manager_lock 共享 SB_LOCK_FILE。"""
    os.makedirs(os.path.dirname(LOCK_PATH) or ".", exist_ok=True)
    fd = os.open(LOCK_PATH, os.O_CREAT | os.O_WRONLY, 0o600)
    try:
        fcntl.flock(fd, fcntl.LOCK_EX)
        yield
    finally:
        try:
            fcntl.flock(fd, fcntl.LOCK_UN)
        except OSError:
            pass
        try:
            os.close(fd)
        except OSError:
            pass


def save_config_unlocked(cfg):
    """save_config 的不持锁版本——调用方已在 file_lock / cfg_lock 内时用这个。"""
    cfg_dir = os.path.dirname(CONFIG_PATH) or "."
    os.makedirs(cfg_dir, exist_ok=True)
    fd, tmp = tempfile.mkstemp(prefix=".telegram.tmp.", dir=cfg_dir)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(cfg, f, ensure_ascii=False, indent=2)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, 0o600)
        os.replace(tmp, CONFIG_PATH)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


@contextlib.contextmanager
def cfg_lock():
    """RMW 双锁：threading.Lock 防同进程多线程竞争 + file_lock 防跨进程并发。
    替代 `with CFG_LOCK:` 块——后者只防同进程线程，没防 bash 与 Python 跨进程 RMW 丢更新。
    内部 load_config / save_config_unlocked 在同一把锁内进行。
    注意：CFG_LOCK 是非重入 threading.Lock，调用方不能在已持有 cfg_lock 的情况下再进入。"""
    with CFG_LOCK:
        with file_lock():
            yield


CFG_LOCK = threading.Lock()


def bot_api(method, payload=None):
    cfg = load_config()
    token = cfg.get("bot_token", "")
    if not token:
        return {"ok": False, "description": "bot token missing"}
    data = json.dumps(payload or {}).encode("utf-8")
    req = urllib.request.Request(
        f"https://api.telegram.org/bot{token}/{method}",
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=25) as resp:
            return json.loads(resp.read().decode("utf-8"))
    except urllib.error.HTTPError as exc:
        try:
            return json.loads(exc.read().decode("utf-8"))
        except Exception:
            return {"ok": False, "description": str(exc)}
    except Exception as exc:
        return {"ok": False, "description": str(exc)}


def send_message(chat_id, text, keyboard=None):
    payload = {
        "chat_id": chat_id,
        "text": text,
        "disable_web_page_preview": True,
    }
    if keyboard is not None:
        payload["reply_markup"] = {"inline_keyboard": keyboard}
    return bot_api("sendMessage", payload)


def edit_message(chat_id, message_id, text, keyboard=None):
    payload = {
        "chat_id": chat_id,
        "message_id": message_id,
        "text": text,
        "disable_web_page_preview": True,
    }
    if keyboard is not None:
        payload["reply_markup"] = {"inline_keyboard": keyboard}
    return bot_api("editMessageText", payload)


def render_page(chat_id, text, keyboard=None, message_id=None):
    if message_id:
        resp = edit_message(chat_id, message_id, text, keyboard)
        if resp.get("ok") or "message is not modified" in (resp.get("description") or ""):
            return resp
    return send_message(chat_id, text, keyboard)


def answer_callback(callback_id, text=None):
    payload = {"callback_query_id": callback_id}
    if text:
        payload["text"] = text
    bot_api("answerCallbackQuery", payload)


def get_bot_username(cfg):
    """读 bot_username。如果 cfg 里缺，在线 getMe 获取并写入 cfg（**只更新内存**）。
    调用方负责后续 save——避免与外层 cfg_lock 嵌套死锁（CFG_LOCK 是非重入锁）。"""
    username = cfg.get("bot_username") or ""
    if username:
        return username
    resp = bot_api("getMe", {})
    username = ((resp.get("result") or {}).get("username") or "")
    if username:
        cfg["bot_username"] = username
    return username


def today():
    # 锁定北京时间（UTC+8），与 bash 端的 user_today_date / BUSINESS_TZ 保持一致。
    return (datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=8)).date()


def parse_date(value):
    if not value or value == "0":
        return None
    try:
        return datetime.date.fromisoformat(value)
    except ValueError:
        return None


def fmt_bytes(value):
    try:
        b = float(value or 0)
    except Exception:
        b = 0.0
    gb = 1024 ** 3
    tb = 1024 ** 4
    if abs(b) >= tb:
        return f"{b / tb:.1f}TB"
    return f"{b / gb:.1f}GB"


def user_total(user):
    return int(user.get("used_up_bytes") or 0) + int(user.get("used_down_bytes") or 0) + int(user.get("manual_added_bytes") or 0)


def status_text(user):
    if user.get("enabled") is True:
        return "正常"
    reason = user.get("disabled_reason")
    if reason == "expired":
        return "已过期停用"
    if reason in ("quota_exceeded", "quota"):
        return "超流量停用"
    return "手动停用"


def find_report_user(cfg, binding):
    report = (cfg.get("reports") or {}).get(binding.get("vps_id") or "")
    if not report:
        return None, None
    username = binding.get("username") or ""
    bound_uid = binding.get("account_uid") or ""
    for user in report.get("users") or []:
        if user.get("username") == username:
            user_uid = user.get("uid") or ""
            # 若账号带唯一身份且与绑定记录不符，说明原账号已被删并重建同名新号，阻止串号
            if bound_uid and user_uid and bound_uid != user_uid:
                return report, None
            return report, user
    return report, None


def is_admin(cfg, tg_id):
    return str(tg_id) in {str(x) for x in cfg.get("admin_chat_ids") or []}


def user_home_keyboard(bindings=None):
    bindings = bindings or []
    rows = []
    row = []
    for idx, binding in enumerate(bindings):
        label = binding.get("vps_name") or binding.get("vps_id") or str(idx + 1)
        row.append({"text": label, "callback_data": f"u:detail:{idx}"})
        if len(row) == 2:
            rows.append(row)
            row = []
    if row:
        rows.append(row)
    if bindings:
        rows.append([{"text": "提醒设置", "callback_data": "u:notify"}, {"text": "解除绑定", "callback_data": "u:bind"}])
    return rows


def render_unbound_user_state(chat_id, message_id=None, text=None):
    render_page(
        chat_id,
        text or "当前没有绑定。\n请联系管理员生成绑定链接。\n生成绑定链接后发送到此",
        None,
        message_id,
    )


def back_keyboard(back_to):
    return [[{"text": "返回", "callback_data": back_to}]]


def clear_waiting_input(tg_id):
    with cfg_lock():
        cfg = load_config()
        waiting = cfg.setdefault("waiting_inputs", {})
        if str(tg_id) in waiting:
            waiting.pop(str(tg_id), None)
            save_config_unlocked(cfg)


def send_home(chat_id, tg_id, message_id=None):
    cfg = load_config()
    if is_admin(cfg, tg_id):
        admin_overview(chat_id, message_id)
    else:
        user_status(chat_id, tg_id, message_id)


def bind_token(chat_id, tg_id, token):
    with cfg_lock():
        cfg = load_config()
        pending = cfg.setdefault("pending_bind_tokens", {})
        item = pending.get(token)
        now = int(time.time())
        if not item or int(item.get("expires_at") or 0) < now:
            send_message(chat_id, "绑定链接已失效，请联系管理员重新生成。")
            return
        bindings = cfg.setdefault("bindings", [])
        exists = False
        for b in bindings:
            if str(b.get("tg_user_id")) == str(tg_id) and b.get("vps_id") == item.get("vps_id") and b.get("username") == item.get("username"):
                b["active"] = True
                b["chat_id"] = chat_id
                b["account_uid"] = item.get("account_uid") or ""
                exists = True
                break
        if not exists:
            bindings.append({
                "tg_user_id": tg_id,
                "chat_id": chat_id,
                "vps_id": item.get("vps_id"),
                "vps_name": item.get("vps_name"),
                "username": item.get("username"),
                "account_uid": item.get("account_uid") or "",
                "active": True,
                "created_at": now,
            })
        pending.pop(token, None)
        settings = cfg.setdefault("user_settings", {})
        settings.setdefault(str(tg_id), {"notify": True})
        save_config_unlocked(cfg)
    send_message(chat_id, f"绑定成功：{item.get('vps_name')} / {item.get('username')}")
    send_home(chat_id, tg_id)


def user_bindings(cfg, tg_id):
    return [
        b for b in (cfg.get("bindings") or [])
        if b.get("active") is not False and str(b.get("tg_user_id")) == str(tg_id)
    ]


def user_status(chat_id, tg_id, message_id=None):
    cfg = load_config()
    bindings = user_bindings(cfg, tg_id)
    if not bindings:
        render_unbound_user_state(chat_id, message_id)
        return
    lines = ["我的绑定", ""]
    for b in bindings:
        lines.append(f"{b.get('vps_name') or b.get('vps_id')} / {b.get('username')}")
    render_page(chat_id, "\n".join(lines), user_home_keyboard(bindings), message_id)


def user_detail(chat_id, tg_id, idx, message_id=None):
    cfg = load_config()
    bindings = user_bindings(cfg, tg_id)
    if idx < 0 or idx >= len(bindings):
        user_status(chat_id, tg_id, message_id)
        return
    binding = bindings[idx]
    report, user = find_report_user(cfg, binding)
    title = f"{binding.get('vps_name') or binding.get('vps_id')} / {binding.get('username')}"
    if report is None:
        render_page(chat_id, f"{title}\n状态：节点暂无上报", back_keyboard("u:home"), message_id)
        return
    if user is None:
        render_page(chat_id, f"{title}\n状态：绑定已失效，请联系管理员", back_keyboard("u:home"), message_id)
        return
    render_page(chat_id, "\n".join(user_detail_lines(title, report, user)), back_keyboard("u:home"), message_id)


def notify_settings(chat_id, tg_id, admin=False, message_id=None):
    cfg = load_config()
    settings = cfg.setdefault("user_settings", {})
    item = settings.setdefault(str(tg_id), {"notify": True})
    state = "开启" if item.get("notify", True) else "关闭"
    text = f"提醒设置\n\n提醒：{state}\n规则：流量达到{cfg.get('notify_threshold', 90)}%、到期前{cfg.get('expire_warn_days', 3)}天提醒"
    back_to = "a:home" if admin else "u:home"
    keyboard = [[
        {"text": "关闭提醒" if item.get("notify", True) else "开启提醒", "callback_data": "a:toggle_notify" if admin else "u:toggle_notify"},
        {"text": "返回", "callback_data": back_to},
    ]]
    render_page(chat_id, text, keyboard, message_id)


def toggle_notify(chat_id, tg_id, admin=False, message_id=None):
    with cfg_lock():
        cfg = load_config()
        settings = cfg.setdefault("user_settings", {})
        item = settings.setdefault(str(tg_id), {"notify": True})
        item["notify"] = not bool(item.get("notify", True))
        save_config_unlocked(cfg)
    notify_settings(chat_id, tg_id, admin, message_id)


def binding_list(chat_id, tg_id, message_id=None):
    cfg = load_config()
    bindings = user_bindings(cfg, tg_id)
    if not bindings:
        render_page(chat_id, "当前没有绑定的用户。", back_keyboard("u:home"), message_id)
        return
    lines = ["绑定状态", "", "已绑定："]
    keyboard = []
    for idx, b in enumerate(bindings):
        label = f"{b.get('vps_name') or b.get('vps_id')} / {b.get('username')}"
        lines.append(f"- {label}")
        keyboard.append([{"text": f"解绑 {label}", "callback_data": f"u:ask_unbind:{idx}"}])
    keyboard.append([{"text": "返回", "callback_data": "u:home"}])
    render_page(chat_id, "\n".join(lines), keyboard, message_id)


def ask_unbind(chat_id, tg_id, idx, message_id=None):
    cfg = load_config()
    bindings = user_bindings(cfg, tg_id)
    if idx < 0 or idx >= len(bindings):
        binding_list(chat_id, tg_id, message_id)
        return
    b = bindings[idx]
    label = f"{b.get('vps_name') or b.get('vps_id')} / {b.get('username')}"
    render_page(chat_id, f"确认解除绑定：{label}？", [
        [{"text": "确认解除", "callback_data": f"u:do_unbind:{idx}"}, {"text": "取消", "callback_data": "u:bind"}],
    ], message_id)


def do_unbind(chat_id, tg_id, idx, message_id=None):
    remaining = 0
    with cfg_lock():
        cfg = load_config()
        real_indices = [
            i for i, b in enumerate(cfg.get("bindings") or [])
            if b.get("active") is not False and str(b.get("tg_user_id")) == str(tg_id)
        ]
        if idx < 0 or idx >= len(real_indices):
            save_config_unlocked(cfg)
            binding_list(chat_id, tg_id, message_id)
            return
        cfg["bindings"][real_indices[idx]]["active"] = False
        remaining = len(real_indices) - 1
        save_config_unlocked(cfg)
    if remaining > 0:
        binding_list(chat_id, tg_id, message_id)
    else:
        render_unbound_user_state(chat_id, message_id, "绑定已解除。\n当前没有绑定。\n请联系管理员生成绑定链接。\n生成绑定链接后发送到此")


def quota_text(quota):
    quota = int(quota or 0)
    return "不限" if quota == 0 else f"{quota}GB"


def reset_day_text(value):
    try:
        value = int(value or 0)
    except Exception:
        value = 0
    if value == 0:
        return "不重置"
    if value == 32:
        return "月底"
    return f"{value}号"


def user_summary_line(user):
    total = fmt_bytes(user_total(user))
    quota = quota_text(user.get("quota_gb") or 0)
    expire = user.get("expire_at") or "0"
    exp = parse_date(expire)
    if exp is None:
        exp_text = "永久"
    else:
        days = (exp - today()).days
        exp_text = f"剩{days}天" if days > 0 else "已过期"
    return f"{user.get('username')}：{total}/{quota}，{exp_text}，{status_text(user)}"


def expire_display(value):
    return "永久" if not value or value == "0" else str(value)


def usage_current_line(user):
    return f"当前用量：{fmt_bytes(user_total(user))} / {quota_text(user.get('quota_gb') or 0)}"


def traffic_detail_lines(user):
    return [
        f"上传：{fmt_bytes(user.get('used_up_bytes') or 0)}",
        f"下载：{fmt_bytes(user.get('used_down_bytes') or 0)}",
        f"修正：{fmt_bytes(user.get('manual_added_bytes') or 0)}",
    ]


def usage_summary(user):
    return [usage_current_line(user)]


def used_detail_text(user):
    total = user_total(user)
    quota = int(user.get("quota_gb") or 0)
    if quota > 0:
        return f"{fmt_bytes(total)} / {quota}GB（{int(total * 100 / (quota * 1024 ** 3))}%）"
    return f"{fmt_bytes(total)} / 不限"


def expire_detail_text(user):
    expire = user.get("expire_at") or "0"
    exp = parse_date(expire)
    if exp is None:
        return "永久"
    days = (exp - today()).days
    return f"{expire}（剩余{days}天）" if days > 0 else f"{expire}（已过期）"


def user_detail_lines(title, report, user):
    return [
        title,
        f"状态：{status_text(user)}",
        f"已用：{used_detail_text(user)}",
        *traffic_detail_lines(user),
        f"重置日：{reset_day_text(user.get('reset_day') or 0)}",
        f"到期日：{expire_detail_text(user)}",
        f"更新时间：{report.get('updated_at_text') or '未知'}",
    ]


def report_user_title(report, vps_id, user):
    return f"{report.get('vps_name') or vps_id} / {user.get('username')}"


def add_calendar_months(base_date, months):
    def last_day(year, month):
        if month == 12:
            nxt = datetime.date(year + 1, 1, 1)
        else:
            nxt = datetime.date(year, month + 1, 1)
        return (nxt - datetime.timedelta(days=1)).day

    is_eom = base_date.day == last_day(base_date.year, base_date.month)
    total = base_date.year * 12 + (base_date.month - 1) + int(months)
    year = total // 12
    month = total % 12 + 1
    day = last_day(year, month) if is_eom else min(base_date.day, last_day(year, month))
    return datetime.date(year, month, day)


def renewal_preview(user, months):
    current = user.get("expire_at") or "0"
    current_date = parse_date(current)
    if current_date is None:
        return None
    base_date = today() if today() >= current_date else current_date
    return add_calendar_months(base_date, int(months)).isoformat()


def renew_months_text(months):
    months = int(months)
    if months == 1:
        return "1 个月"
    if months == 3:
        return "1 个季度"
    return f"{months} 个月"


def renew_confirm_text(report, vps_id, user, months):
    new_expire = renewal_preview(user, months)
    if new_expire is None:
        return None
    return "\n".join([
        f"当前到期：{expire_display(user.get('expire_at') or '0')}",
        f"续期后：{new_expire}",
        "",
        f"确认将 {report_user_title(report, vps_id, user)}",
        f"续期 {renew_months_text(months)}？",
    ])


def signed_gb_text(bytes_value):
    return f"{float(bytes_value) / (1024 ** 3):+.1f}GB"


def sorted_reports(reports):
    return sorted(
        (reports or {}).items(),
        key=lambda item: ((item[1].get("vps_name") or item[0]).casefold(), item[0]),
    )


def admin_machine_keyboard(reports):
    buttons = [
        {"text": (report.get("vps_name") or vps_id), "callback_data": f"a:vps:{vps_id}"}
        for vps_id, report in sorted_reports(reports)
    ]
    rows = []
    i = 0
    while i + 1 < len(buttons):
        rows.append([buttons[i], buttons[i + 1]])
        i += 2
    if i < len(buttons):
        rows.append([buttons[i]])
    rows.append([{"text": "刷新", "callback_data": "a:home"}, {"text": "提醒设置", "callback_data": "a:notify"}])
    return rows


def admin_overview(chat_id, message_id=None):
    cfg = load_config()
    reports = cfg.get("reports") or {}
    if not reports:
        render_page(chat_id, "当前没有节点上报数据。", [[{"text": "刷新", "callback_data": "a:home"}, {"text": "提醒设置", "callback_data": "a:notify"}]], message_id)
        return
    lines = []
    now = int(time.time())
    for vps_id, report in sorted_reports(reports):
        users = report.get("users") or []
        warn_count = 0
        expire_count = 0
        for user in users:
            quota = int(user.get("quota_gb") or 0)
            if quota > 0 and user_total(user) >= quota * 1024 ** 3 * int(cfg.get("notify_threshold", 90)) / 100:
                warn_count += 1
            exp = parse_date(user.get("expire_at") or "0")
            if exp is not None and 1 <= (exp - today()).days <= int(cfg.get("expire_warn_days", 3)):
                expire_count += 1
        age = now - int(report.get("received_at") or now)
        state_text = "在线 ✅" if age <= REPORT_ONLINE_SECONDS else "离线 ❌"
        parts = [f"{report.get('vps_name') or vps_id}：用户{len(users)}"]
        if warn_count > 0:
            parts.append(f"预警{warn_count}⚠️")
        if expire_count > 0:
            parts.append(f"到期{expire_count}⚠️")
        parts.append(state_text)
        lines.append("，".join(parts))
    render_page(chat_id, "\n".join(lines), admin_machine_keyboard(reports), message_id)


def is_report_offline(report, now=None):
    now = int(time.time()) if now is None else int(now)
    received_at = int((report or {}).get("received_at") or 0)
    return received_at > 0 and (now - received_at > REPORT_ONLINE_SECONDS)


def admin_vps(chat_id, vps_id, message_id=None):
    cfg = load_config()
    report = (cfg.get("reports") or {}).get(vps_id)
    if not report:
        admin_overview(chat_id, message_id)
        return
    users = report.get("users") or []
    offline = is_report_offline(report)
    offline_on = vps_offline_notify_enabled(cfg, vps_id)
    offline_btn = {
        "text": "关闭本机失联提醒" if offline_on else "开启本机失联提醒",
        "callback_data": f"a:toggle_vps_offline:{vps_id}",
    }
    action_row = [offline_btn]
    if offline:
        action_row.append({"text": "移除本机", "callback_data": f"a:ask_remove_vps:{vps_id}"})
    if len(users) == 1:
        u_ref = make_user_ref(vps_id, 0, users[0])
        lines = user_detail_lines(report_user_title(report, vps_id, users[0]), report, users[0])
        if offline:
            lines.append("机器状态：已离线")
        lines.append(f"失联提醒：{'已开启' if offline_on else '已关闭'}")
        kb = admin_user_keyboard(vps_id, u_ref, users[0], "a:home")
        kb.insert(-1, action_row)
        render_page(chat_id, "\n".join(lines), kb, message_id)
        return
    lines = [
        f"{report.get('vps_name') or vps_id}{'（已离线）' if offline else ''}",
        f"失联提醒：{'已开启' if offline_on else '已关闭'}",
        "",
    ]
    keyboard = []
    row = []
    for idx, user in enumerate(users):
        lines.append(user_summary_line(user))
        u_ref = make_user_ref(vps_id, idx, user)
        row.append({"text": str(user.get("username") or idx), "callback_data": f"a:user:{vps_id}:{u_ref}"})
        if len(row) == 2:
            keyboard.append(row)
            row = []
    if row:
        keyboard.append(row)
    keyboard.append(action_row)
    keyboard.append([{"text": "返回", "callback_data": "a:home"}])
    render_page(chat_id, "\n".join(lines), keyboard, message_id)


def ask_remove_vps(chat_id, vps_id, message_id=None):
    cfg = load_config()
    report = (cfg.get("reports") or {}).get(vps_id)
    if not report:
        admin_overview(chat_id, message_id)
        return
    vps_name = report.get("vps_name") or vps_id
    text = f"确认移除离线机器「{vps_name}」？\n移除后将从列表清除；若该机器仍在线，下次上报会自动重新显示。"
    keyboard = [[
        {"text": "确认移除", "callback_data": f"a:do_remove_vps:{vps_id}"},
        {"text": "取消", "callback_data": f"a:vps:{vps_id}"},
    ]]
    render_page(chat_id, text, keyboard, message_id)


def do_remove_vps(chat_id, vps_id, message_id=None):
    with cfg_lock():
        cfg = load_config()
        (cfg.get("reports") or {}).pop(vps_id, None)
        (cfg.get("vps_settings") or {}).pop(vps_id, None)
        notify_state = cfg.get("notify_state") or {}
        notify_state.pop(f"admin:offline:{vps_id}", None)
        save_config_unlocked(cfg)
    admin_overview(chat_id, message_id)


def toggle_vps_offline_notify(chat_id, vps_id, message_id=None):
    with cfg_lock():
        cfg = load_config()
        vsettings = cfg.setdefault("vps_settings", {})
        item = vsettings.setdefault(vps_id, {})
        item["offline_notify"] = not bool(item.get("offline_notify", True))
        save_config_unlocked(cfg)
    admin_vps(chat_id, vps_id, message_id)


def make_user_ref(vps_id, idx, user):
    uname = str((user or {}).get("username") or "")
    # 优先使用真实用户名作为按钮标识（彻底避免行号飘移改错人）；超长或含冒号时退回下标
    if uname and ":" not in uname and len(f"a:reset_day_set:{vps_id}:{uname}") <= 62:
        return uname
    return str(idx)


def find_report_user_by_index(cfg, vps_id, ref):
    report = (cfg.get("reports") or {}).get(vps_id)
    if not report:
        return None, None
    users = report.get("users") or []
    ref_str = str(ref)
    for user in users:
        if str(user.get("username") or "") == ref_str:
            return report, user
    if ref_str.isdigit():
        idx = int(ref_str)
        if 0 <= idx < len(users):
            return report, users[idx]
    return report, None


def admin_user_back_data(report, vps_id):
    return "a:home" if len(report.get("users") or []) == 1 else f"a:vps:{vps_id}"


def admin_user_keyboard(vps_id, idx, user, back_data=None):
    toggle_text = "停用" if user.get("enabled") is True else "启用"
    back_data = back_data or f"a:vps:{vps_id}"
    return [
        [{"text": toggle_text, "callback_data": f"a:toggle:{vps_id}:{idx}"}, {"text": "续期", "callback_data": f"a:renew_menu:{vps_id}:{idx}"}],
        [{"text": "套餐", "callback_data": f"a:quota_menu:{vps_id}:{idx}"}, {"text": "更多", "callback_data": f"a:more:{vps_id}:{idx}"}],
        [{"text": "返回", "callback_data": back_data}],
    ]


def admin_user_detail(chat_id, vps_id, idx, message_id=None):
    cfg = load_config()
    report, user = find_report_user_by_index(cfg, vps_id, idx)
    if not report or not user:
        admin_vps(chat_id, vps_id, message_id)
        return
    render_page(
        chat_id,
        "\n".join(user_detail_lines(report_user_title(report, vps_id, user), report, user)),
        admin_user_keyboard(vps_id, idx, user, admin_user_back_data(report, vps_id)),
        message_id,
    )


def admin_quota_menu(chat_id, vps_id, idx, message_id=None):
    cfg = load_config()
    report, user = find_report_user_by_index(cfg, vps_id, idx)
    if not report or not user:
        admin_vps(chat_id, vps_id, message_id)
        return
    text = f"套餐设置\n\n{report.get('vps_name') or vps_id} / {user.get('username')}\n流量上限：{quota_text(user.get('quota_gb') or 0)}"
    keyboard = [
        [{"text": "50G", "callback_data": f"a:quota:{vps_id}:{idx}:50"}, {"text": "100G", "callback_data": f"a:quota:{vps_id}:{idx}:100"}, {"text": "250G", "callback_data": f"a:quota:{vps_id}:{idx}:250"}],
        [{"text": "自定义", "callback_data": f"a:quota_custom:{vps_id}:{idx}"}, {"text": "返回", "callback_data": f"a:user:{vps_id}:{idx}"}],
    ]
    render_page(chat_id, text, keyboard, message_id)


def admin_renew_menu(chat_id, vps_id, idx, message_id=None):
    cfg = load_config()
    report, user = find_report_user_by_index(cfg, vps_id, idx)
    if not report or not user:
        admin_vps(chat_id, vps_id, message_id)
        return
    text = f"一键续期\n\n{report.get('vps_name') or vps_id} / {user.get('username')}\n当前到期：{user.get('expire_at') or '0'}"
    keyboard = [
        [{"text": "1个月", "callback_data": f"a:renew:{vps_id}:{idx}:1"}, {"text": "1季度", "callback_data": f"a:renew:{vps_id}:{idx}:3"}],
        [{"text": "自定义", "callback_data": f"a:renew_custom:{vps_id}:{idx}"}, {"text": "返回", "callback_data": f"a:user:{vps_id}:{idx}"}],
    ]
    render_page(chat_id, text, keyboard, message_id)


def admin_more_menu(chat_id, vps_id, idx, message_id=None):
    cfg = load_config()
    report, user = find_report_user_by_index(cfg, vps_id, idx)
    if not report or not user:
        admin_vps(chat_id, vps_id, message_id)
        return
    text = f"更多操作\n\n{report.get('vps_name') or vps_id} / {user.get('username')}"
    keyboard = [
        [{"text": "清零流量", "callback_data": f"a:reset:{vps_id}:{idx}"}, {"text": "修正流量", "callback_data": f"a:add_usage:{vps_id}:{idx}"}],
        [{"text": "到期日", "callback_data": f"a:expire_set:{vps_id}:{idx}"}, {"text": "重置日", "callback_data": f"a:reset_day_set:{vps_id}:{idx}"}],
        [{"text": "返回", "callback_data": f"a:user:{vps_id}:{idx}"}],
    ]
    render_page(chat_id, text, keyboard, message_id)


def parse_quota_input(text):
    raw = (text or "").strip()
    if not re.fullmatch(r"\d+", raw):
        return None
    return int(raw)


def parse_months_input(text):
    raw = (text or "").strip()
    if not re.fullmatch(r"\d+", raw):
        return None
    months = int(raw)
    return months if months >= 1 else None


def parse_traffic_input(text):
    raw = (text or "").strip().replace(" ", "")
    m = re.fullmatch(r"([+-]?\d+(?:\.\d)?)", raw)
    if not m:
        return None
    value = float(m.group(1))
    return int(value * (1024 ** 3))


def parse_expire_input(text):
    raw = (text or "").strip().replace("/", "-")
    if raw == "0":
        return "0"
    m = re.fullmatch(r"(\d{4})-(\d{1,2})-(\d{1,2})", raw)
    if not m:
        return None
    try:
        return datetime.date(int(m.group(1)), int(m.group(2)), int(m.group(3))).isoformat()
    except ValueError:
        return None


def parse_reset_day_input(text):
    raw = (text or "").strip()
    if raw in {"0", "32"}:
        return int(raw)
    if re.fullmatch(r"\d+", raw):
        value = int(raw)
        if 1 <= value <= 29:
            return value
    return None


def create_admin_confirmation(chat_id, tg_id, text, action, vps_id, username, params, back_data, message_id=None):
    token = secrets.token_urlsafe(6)
    with cfg_lock():
        cfg = load_config()
        pending = cfg.setdefault("pending_admin_actions", {})
        pending[token] = {
            "tg_user_id": str(tg_id),
            "chat_id": chat_id,
            "action": action,
            "vps_id": vps_id,
            "username": username,
            "params": params or {},
            "back_data": back_data,
            "expires_at": int(time.time()) + 300,
        }
        save_config_unlocked(cfg)
    keyboard = [[
        {"text": "确认执行", "callback_data": f"a:confirm:{token}"},
        {"text": "取消", "callback_data": back_data},
    ]]
    render_page(chat_id, text, keyboard, message_id)


def create_task_from_confirmation(chat_id, tg_id, token, message_id=None):
    with cfg_lock():
        cfg = load_config()
        pending = cfg.setdefault("pending_admin_actions", {})
        action = pending.pop(token, None)
        if not action or str(action.get("tg_user_id")) != str(tg_id) or int(action.get("expires_at") or 0) < int(time.time()):
            save_config_unlocked(cfg)
            render_page(chat_id, "确认已失效，请重新操作。", back_keyboard("a:home"), message_id)
            return
        task_id = secrets.token_urlsafe(8)
        tasks = cfg.setdefault("tasks", {})
        tasks[task_id] = {
            "id": task_id,
            "status": "pending",
            "created_at": int(time.time()),
            "created_by": str(tg_id),
            "created_chat_id": chat_id,
            "action": action.get("action"),
            "vps_id": action.get("vps_id"),
            "username": action.get("username"),
            "params": action.get("params") or {},
            "attempts": 0,
        }
        save_config_unlocked(cfg)
    notify_vps_task(action.get("vps_id"))
    render_page(chat_id, "指令已下发，正在执行…", None, message_id)


def start_waiting_input(chat_id, tg_id, action, vps_id, idx, username, prompt, message_id=None):
    with cfg_lock():
        cfg = load_config()
        waiting = cfg.setdefault("waiting_inputs", {})
        waiting[str(tg_id)] = {
            "action": action,
            "vps_id": vps_id,
            "idx": idx,
            "username": username,
            "expires_at": int(time.time()) + 300,
        }
        save_config_unlocked(cfg)
    render_page(chat_id, prompt, back_keyboard(f"a:user:{vps_id}:{idx}"), message_id)


def handle_waiting_input(chat_id, tg_id, text):
    cfg = load_config()
    waiting = (cfg.get("waiting_inputs") or {}).get(str(tg_id))
    if not waiting or not is_admin(cfg, tg_id):
        return False
    if int(waiting.get("expires_at") or 0) < int(time.time()):
        clear_waiting_input(tg_id)
        send_message(chat_id, "输入已超时，请重新操作。")
        return True
    action = waiting.get("action")
    vps_id = waiting.get("vps_id")
    uref = str(waiting.get("idx") if waiting.get("idx") is not None else (waiting.get("username") or "0"))
    username = waiting.get("username")
    back_data = f"a:user:{vps_id}:{uref}"
    report, user = find_report_user_by_index(cfg, vps_id, username or uref)
    title = f"{vps_id} / {username}" if not report or not user else report_user_title(report, vps_id, user)
    if action == "set_quota":
        quota = parse_quota_input(text)
        if quota is None:
            send_message(chat_id, "输入无效，请输入数字，例如 300；输入 0 表示不限。")
            return True
        clear_waiting_input(tg_id)
        create_admin_confirmation(chat_id, tg_id, "\n".join([
            f"确认将 {title}",
            f"流量上限改为 {quota_text(quota)}？",
        ]), "set_quota", vps_id, username, {"quota_gb": quota}, back_data)
        return True
    if action == "renew":
        months = parse_months_input(text)
        if months is None:
            send_message(chat_id, "输入无效，请输入需要续期的月数，例如 2。")
            return True
        if not user:
            send_message(chat_id, "用户状态已变化，请重新操作。")
            clear_waiting_input(tg_id)
            return True
        confirm_text = renew_confirm_text(report, vps_id, user, months)
        if confirm_text is None:
            send_message(chat_id, "永久用户无需续期。")
            clear_waiting_input(tg_id)
            return True
        clear_waiting_input(tg_id)
        create_admin_confirmation(chat_id, tg_id, confirm_text, "renew", vps_id, username, {"months": months}, back_data)
        return True
    if action == "add_usage":
        bytes_value = parse_traffic_input(text)
        if bytes_value is None:
            send_message(chat_id, "输入无效，请输入数字，单位G，最多1位小数。例如 +10.1 或 -5.5。")
            return True
        clear_waiting_input(tg_id)
        lines = []
        if user:
            lines += usage_summary(user) + [""]
        lines += [
            f"修正变化：{signed_gb_text(bytes_value)}",
            "",
            f"确认给 {title}",
            "修正流量？",
        ]
        create_admin_confirmation(chat_id, tg_id, "\n".join(lines), "add_usage", vps_id, username, {"bytes": bytes_value}, back_data)
        return True
    if action == "set_expire":
        expire_at = parse_expire_input(text)
        if expire_at is None:
            send_message(chat_id, "输入无效，请输入 YYYY-MM-DD，或输入 0 表示永久。")
            return True
        clear_waiting_input(tg_id)
        current = expire_display(user.get("expire_at") if user else "")
        new_value = expire_display(expire_at)
        create_admin_confirmation(chat_id, tg_id, "\n".join([
            f"当前到期日：{current}",
            f"修改后：{new_value}",
            "",
            f"确认修改 {title}",
            "的到期日？",
        ]), "set_expire", vps_id, username, {"expire_at": expire_at}, back_data)
        return True
    if action == "set_reset_day":
        reset_day = parse_reset_day_input(text)
        if reset_day is None:
            send_message(chat_id, "输入无效，请输入 0、1-29 或 32。")
            return True
        clear_waiting_input(tg_id)
        current = reset_day_text(user.get("reset_day") if user else 0)
        new_value = reset_day_text(reset_day)
        create_admin_confirmation(chat_id, tg_id, "\n".join([
            f"当前重置日：{current}",
            f"修改后：{new_value}",
            "",
            f"确认修改 {title}",
            "的重置日？",
        ]), "set_reset_day", vps_id, username, {"reset_day": reset_day}, back_data)
        return True
    clear_waiting_input(tg_id)
    return False


def extract_bind_token_from_text(text):
    raw = (text or "").strip()
    if not raw:
        return None
    if raw.startswith("/start"):
        parts = raw.split(maxsplit=1)
        if len(parts) == 2 and parts[1].startswith("bind_"):
            return parts[1][5:].strip()
        return None
    m = re.search(r"(?:[?&]start=|^)bind_([A-Za-z0-9_-]+)", raw)
    return m.group(1) if m else None


def handle_message(msg):
    text = msg.get("text") or ""
    chat = msg.get("chat") or {}
    user = msg.get("from") or {}
    chat_id = chat.get("id")
    tg_id = user.get("id")
    if not chat_id or not tg_id:
        return
    if handle_waiting_input(chat_id, tg_id, text):
        return
    token = extract_bind_token_from_text(text)
    if token:
        bind_token(chat_id, tg_id, token)
    else:
        send_home(chat_id, tg_id)


def handle_callback(cb):
    data = cb.get("data") or ""
    msg = cb.get("message") or {}
    chat_id = (msg.get("chat") or {}).get("id")
    message_id = msg.get("message_id")
    user = cb.get("from") or {}
    tg_id = user.get("id")
    if not chat_id or not tg_id:
        return
    if cb.get("id"):
        answer_callback(cb.get("id"))
    cfg = load_config()
    admin = is_admin(cfg, tg_id)
    if data == "u:home":
        clear_waiting_input(tg_id)
        send_home(chat_id, tg_id, message_id)
    elif data == "u:notify":
        clear_waiting_input(tg_id)
        notify_settings(chat_id, tg_id, message_id=message_id)
    elif data == "u:toggle_notify":
        clear_waiting_input(tg_id)
        toggle_notify(chat_id, tg_id, message_id=message_id)
    elif data == "u:bind":
        clear_waiting_input(tg_id)
        binding_list(chat_id, tg_id, message_id)
    elif data.startswith("u:detail:"):
        clear_waiting_input(tg_id)
        user_detail(chat_id, tg_id, int(data.rsplit(":", 1)[1]), message_id)
    elif data.startswith("u:ask_unbind:"):
        clear_waiting_input(tg_id)
        ask_unbind(chat_id, tg_id, int(data.rsplit(":", 1)[1]), message_id)
    elif data.startswith("u:do_unbind:"):
        clear_waiting_input(tg_id)
        do_unbind(chat_id, tg_id, int(data.rsplit(":", 1)[1]), message_id)
    elif admin and data == "a:home":
        clear_waiting_input(tg_id)
        send_home(chat_id, tg_id, message_id)
    elif admin and data == "a:notify":
        clear_waiting_input(tg_id)
        notify_settings(chat_id, tg_id, admin=True, message_id=message_id)
    elif admin and data == "a:toggle_notify":
        clear_waiting_input(tg_id)
        toggle_notify(chat_id, tg_id, admin=True, message_id=message_id)
    elif admin and data.startswith("a:toggle_vps_offline:"):
        clear_waiting_input(tg_id)
        toggle_vps_offline_notify(chat_id, data.split(":", 2)[2], message_id)
    elif admin and data.startswith("a:ask_remove_vps:"):
        clear_waiting_input(tg_id)
        ask_remove_vps(chat_id, data.split(":", 2)[2], message_id)
    elif admin and data.startswith("a:do_remove_vps:"):
        clear_waiting_input(tg_id)
        do_remove_vps(chat_id, data.split(":", 2)[2], message_id)
    elif admin and data.startswith("a:vps:"):
        clear_waiting_input(tg_id)
        admin_vps(chat_id, data.split(":", 2)[2], message_id)
    elif admin and data.startswith("a:user:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        admin_user_detail(chat_id, vps_id, uref, message_id)
    elif admin and data.startswith("a:toggle:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            target = not bool(user.get("enabled") is True)
            if target:
                exp = parse_date(user.get("expire_at") or "0")
                quota = int(user.get("quota_gb") or 0)
                if exp is not None and today() >= exp:
                    render_page(chat_id, f"无法启用：该用户已过期（{exp.isoformat()}），请先续期或修改到期日。", back_keyboard(f"a:user:{vps_id}:{uref}"), message_id)
                    return
                if quota > 0 and user_total(user) >= quota * (1024 ** 3):
                    render_page(chat_id, "无法启用：该用户已超流量，请先清零流量或调大流量上限。", back_keyboard(f"a:user:{vps_id}:{uref}"), message_id)
                    return
            word = "启用" if target else "停用"
            create_admin_confirmation(chat_id, tg_id, f"确认{word}用户 {report.get('vps_name') or vps_id} / {user.get('username')}？", "set_enabled", vps_id, user.get("username"), {"enabled": target}, f"a:user:{vps_id}:{uref}", message_id)
    elif admin and data.startswith("a:renew_menu:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        admin_renew_menu(chat_id, vps_id, uref, message_id)
    elif admin and data.startswith("a:renew:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref, months = data.split(":", 4)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            confirm_text = renew_confirm_text(report, vps_id, user, int(months))
            if confirm_text is None:
                render_page(chat_id, "永久用户无需续期。", back_keyboard(f"a:user:{vps_id}:{uref}"), message_id)
            else:
                create_admin_confirmation(chat_id, tg_id, confirm_text, "renew", vps_id, user.get("username"), {"months": int(months)}, f"a:user:{vps_id}:{uref}", message_id)
    elif admin and data.startswith("a:renew_custom:"):
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            start_waiting_input(chat_id, tg_id, "renew", vps_id, uref, user.get("username"), "请输入需要续期的月数，例如 2。", message_id)
    elif admin and data.startswith("a:quota_menu:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        admin_quota_menu(chat_id, vps_id, uref, message_id)
    elif admin and data.startswith("a:quota:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref, quota = data.split(":", 4)
        quota = int(quota)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            create_admin_confirmation(chat_id, tg_id, "\n".join([
                f"确认将 {report_user_title(report, vps_id, user)}",
                f"流量上限改为 {quota_text(quota)}？",
            ]), "set_quota", vps_id, user.get("username"), {"quota_gb": quota}, f"a:user:{vps_id}:{uref}", message_id)
    elif admin and data.startswith("a:quota_custom:"):
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            start_waiting_input(chat_id, tg_id, "set_quota", vps_id, uref, user.get("username"), "\n".join([
                "折算成单向流量填入。",
                "双向800G流量填写400。",
                "单向500G流量填写500。",
                "",
                "请输入新的流量上限（GB），0 表示不限。",
            ]), message_id)
    elif admin and data.startswith("a:more:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        admin_more_menu(chat_id, vps_id, uref, message_id)
    elif admin and data.startswith("a:reset:"):
        clear_waiting_input(tg_id)
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            create_admin_confirmation(chat_id, tg_id, "\n".join(
                usage_summary(user) + [
                    "",
                    f"确认清零 {report_user_title(report, vps_id, user)}",
                    "的已用流量？",
                ]
            ), "reset_usage", vps_id, user.get("username"), {}, f"a:user:{vps_id}:{uref}", message_id)
    elif admin and data.startswith("a:add_usage:"):
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            start_waiting_input(chat_id, tg_id, "add_usage", vps_id, uref, user.get("username"), "\n".join(
                usage_summary(user) + [
                    "",
                    "单位 G，精确到小数点后 1 位",
                    "例如 +10.1 或 -5.5",
                    "",
                    "请输入修正流量：",
                ]
            ), message_id)
    elif admin and data.startswith("a:expire_set:"):
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            start_waiting_input(chat_id, tg_id, "set_expire", vps_id, uref, user.get("username"), "\n".join([
                f"当前到期日：{expire_display(user.get('expire_at') or '0')}",
                "",
                "请输入新的到期日：",
                "YYYY-MM-DD（支持自动补零），输入 0 表示永久。",
            ]), message_id)
    elif admin and data.startswith("a:reset_day_set:"):
        _, _, vps_id, uref = data.split(":", 3)
        cfg = load_config()
        report, user = find_report_user_by_index(cfg, vps_id, uref)
        if user:
            start_waiting_input(chat_id, tg_id, "set_reset_day", vps_id, uref, user.get("username"), "\n".join([
                f"当前重置日：{reset_day_text(user.get('reset_day') or 0)}",
                "0. 不重置",
                "1-29. 指定日期",
                "32. 月底",
                "请输入重置日：",
            ]), message_id)
    elif admin and data.startswith("a:confirm:"):
        clear_waiting_input(tg_id)
        create_task_from_confirmation(chat_id, tg_id, data.rsplit(":", 1)[1], message_id)
    else:
        clear_waiting_input(tg_id)
        send_home(chat_id, tg_id, message_id)


def process_updates():
    offset = None
    while True:
        try:
            payload = {"timeout": 25}
            if offset is not None:
                payload["offset"] = offset
            resp = bot_api("getUpdates", payload)
            for upd in resp.get("result") or []:
                offset = max(offset or 0, int(upd.get("update_id", 0)) + 1)
                try:
                    if "message" in upd:
                        handle_message(upd["message"])
                    elif "callback_query" in upd:
                        handle_callback(upd["callback_query"])
                except Exception as exc:
                    logger.exception("Error handling update %s: %s", upd.get("update_id"), exc)
        except Exception as exc:
            logger.exception("Error polling Telegram updates: %s", exc)
        time.sleep(1)


def authorized(handler):
    secret = load_config().get("access_secret") or ""
    got = handler.headers.get("X-SB-TG-Secret", "")
    if not secret or not got:
        return False
    return hmac.compare_digest(str(got), str(secret))


class PayloadTooLargeError(ValueError):
    pass


def read_json(handler):
    raw_len = handler.headers.get("Content-Length") or "0"
    length = int(raw_len)
    if length < 0:
        raise ValueError("negative content-length")
    if length > MAX_REQUEST_BYTES:
        raise PayloadTooLargeError("payload too large")
    body = handler.rfile.read(length) if length > 0 else b"{}"
    data = json.loads(body.decode("utf-8") or "{}")
    if not isinstance(data, dict):
        raise ValueError("json payload must be an object")
    return data


def write_json(handler, code, payload):
    data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
    handler.send_response(code)
    handler.send_header("Content-Type", "application/json; charset=utf-8")
    handler.send_header("Content-Length", str(len(data)))
    handler.end_headers()
    handler.wfile.write(data)


def collect_reminders(cfg, report):
    """纯内存计算待发提醒与需清除标记（绝不在持锁时发网络请求）。"""
    threshold = int(cfg.get("notify_threshold") or 90)
    expire_days = int(cfg.get("expire_warn_days") or 3)
    notify_state = cfg.get("notify_state") or {}
    settings = cfg.get("user_settings") or {}
    vps_id = report.get("vps_id") or ""
    vps_name = report.get("vps_name") or vps_id or "节点"
    users_by_name = {u.get("username"): u for u in report.get("users") or []}
    pending = []   # [(chat_id, text, state_key_or_none)]
    clear_keys = []

    def _queue_admin(text, state_key=None):
        for admin_id in cfg.get("admin_chat_ids") or []:
            if admin_notify_enabled(cfg, admin_id):
                pending.append((admin_id, text, state_key))

    # 1. 机器从失联恢复上线提醒
    offline_key = f"admin:offline:{vps_id}"
    if vps_id and notify_state.get(offline_key):
        clear_keys.append(offline_key)
        if vps_offline_notify_enabled(cfg, vps_id):
            _queue_admin(f"✅ 机器恢复在线：{vps_name}", None)

    # 2. 绑定普通用户的提醒（90% 流量 / 3 天临期 / 到期）
    for b in cfg.get("bindings") or []:
        if b.get("active") is False or b.get("vps_id") != vps_id:
            continue
        tg_id = str(b.get("tg_user_id"))
        if not settings.get(tg_id, {"notify": True}).get("notify", True):
            continue
        user = users_by_name.get(b.get("username"))
        if not user:
            continue
        bound_uid = b.get("account_uid") or ""
        user_uid = user.get("uid") or ""
        if bound_uid and user_uid and bound_uid != user_uid:
            continue
        if user.get("disabled_reason") == "manual":
            continue
        title = f"{vps_name} / {b.get('username')}"
        total = user_total(user)
        quota = int(user.get("quota_gb") or 0)
        if quota > 0:
            ratio = int(total * 100 / (quota * 1024 ** 3))
            if ratio >= threshold:
                period = user.get("last_reset_period") or today().strftime("%Y-%m")
                key = f"{tg_id}:{vps_id}:{b.get('username')}:traffic:{threshold}:{period}"
                if not notify_state.get(key):
                    pending.append((b.get("chat_id"), f"{title}\n流量已使用 {ratio}%，请留意。", key))
        exp = parse_date(user.get("expire_at") or "0")
        if exp is not None:
            days = (exp - today()).days
            if 1 <= days <= expire_days:
                key = f"{tg_id}:{vps_id}:{b.get('username')}:expire:{exp.isoformat()}:{days}"
                if not notify_state.get(key):
                    pending.append((b.get("chat_id"), f"{title}\n距离到期还有 {days} 天。", key))
            elif days <= 0 and user.get("disabled_reason") == "expired":
                key = f"{tg_id}:{vps_id}:{b.get('username')}:expired:{exp.isoformat()}"
                if not notify_state.get(key):
                    pending.append((b.get("chat_id"), f"{title}\n用户已到期。", key))

    # 3. 管理员预警：用户超流量停用 / 临期（前3天、前1天）/ 已到期停用
    for uname, user in users_by_name.items():
        if not uname or uname == "admin":
            continue
        reason = user.get("disabled_reason") or ""
        if reason == "manual":
            continue
        title = f"{vps_name} / {uname}"
        if user.get("enabled") is not True and reason in {"quota_exceeded", "quota"}:
            period = user.get("last_reset_period") or today().strftime("%Y-%m")
            akey = f"admin:{vps_id}:{uname}:quota_stopped:{period}"
            if not notify_state.get(akey):
                _queue_admin(f"⚠️ 超流量停用：{title}\n已用流量达到流量上限，系统已自动停用。", akey)
        exp = parse_date(user.get("expire_at") or "0")
        if exp is not None:
            days = (exp - today()).days
            if days in {3, 1}:
                akey = f"admin:{vps_id}:{uname}:expire_warn:{exp.isoformat()}:{days}"
                if not notify_state.get(akey):
                    _queue_admin(f"⏰ 即将到期：{title}\n距离到期还有 {days} 天（到期日 {exp.isoformat()}）。", akey)
            elif days <= 0 and reason == "expired":
                akey = f"admin:{vps_id}:{uname}:expired:{exp.isoformat()}"
                if not notify_state.get(akey):
                    _queue_admin(f"🔴 已到期停用：{title}\n到期日 {exp.isoformat()}，系统已自动停用。", akey)

    return pending, clear_keys


def dispatch_pending_alerts(pending):
    """在锁外发送所有待发提醒，仅对实际发送成功的条目写入 notify_state。"""
    succeeded_keys = set()
    for chat_id, text, state_key in pending:
        resp = send_message(chat_id, text)
        if isinstance(resp, dict) and resp.get("ok") and state_key:
            succeeded_keys.add(state_key)
    if succeeded_keys:
        now = int(time.time())
        with cfg_lock():
            cfg = load_config()
            notify_state = cfg.setdefault("notify_state", {})
            for key in succeeded_keys:
                notify_state[key] = now
            save_config_unlocked(cfg)
    return len(succeeded_keys)


def evaluate_reminders(cfg, report):
    """兼容直接调用：计算并在锁外发送提醒，仅成功发送才记入 notify_state。"""
    pending, clear_keys = collect_reminders(cfg, report)
    notify_state = cfg.setdefault("notify_state", {})
    changed = False
    for k in clear_keys:
        if k in notify_state:
            notify_state.pop(k, None)
            changed = True
    for chat_id, text, state_key in pending:
        resp = send_message(chat_id, text)
        if isinstance(resp, dict) and resp.get("ok") and state_key:
            notify_state[state_key] = int(time.time())
            changed = True
    return changed


def check_offline_nodes_once(now=None):
    now = int(time.time()) if now is None else int(now)
    pending = []
    silent_keys = []
    with cfg_lock():
        cfg = load_config()
        reports = cfg.get("reports") or {}
        notify_state = cfg.setdefault("notify_state", {})
        for vps_id, report in reports.items():
            received_at = int(report.get("received_at") or 0)
            if received_at <= 0:
                continue
            if now - received_at > REPORT_ONLINE_SECONDS:
                offline_key = f"admin:offline:{vps_id}"
                if not notify_state.get(offline_key):
                    if vps_offline_notify_enabled(cfg, vps_id):
                        vps_name = report.get("vps_name") or vps_id
                        msg = f"🔴 机器失联：{vps_name}\n已超过 15 分钟未上报数据，请检查服务器或网络。"
                        admin_targets = [aid for aid in (cfg.get("admin_chat_ids") or []) if admin_notify_enabled(cfg, aid)]
                        if admin_targets:
                            for aid in admin_targets:
                                pending.append((aid, msg, offline_key))
                        else:
                            silent_keys.append(offline_key)
                    else:
                        silent_keys.append(offline_key)
        if silent_keys:
            for k in silent_keys:
                notify_state[k] = now
            save_config_unlocked(cfg)
    # 锁外发送，仅成功发送后才落盘标记（短时断网失败下次自动补发）
    return dispatch_pending_alerts(pending)


def monitor_offline_nodes():
    while True:
        try:
            check_offline_nodes_once()
        except Exception as exc:
            logger.warning("Offline monitor check failed: %s", exc)
        time.sleep(60)


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        return

    def do_POST(self):
        if not authorized(self):
            write_json(self, 403, {"ok": False, "error": "forbidden"})
            return
        try:
            payload = read_json(self)
        except PayloadTooLargeError:
            write_json(self, 413, {"ok": False, "error": "payload_too_large"})
            return
        except Exception:
            write_json(self, 400, {"ok": False, "error": "bad_json"})
            return

        if self.path == "/api/report":
            pending_alerts = []
            with cfg_lock():
                cfg = load_config()
                reports = cfg.setdefault("reports", {})
                now_utc8 = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(hours=8)
                payload["received_at"] = int(time.time())
                payload["received_at_text"] = now_utc8.strftime("%Y-%m-%d %H:%M:%S")
                payload["updated_at_text"] = payload.get("data_updated_at_text") or ""
                reports[payload.get("vps_id") or "unknown"] = payload
                pending_alerts, clear_keys = collect_reminders(cfg, payload)
                notify_state = cfg.setdefault("notify_state", {})
                for k in clear_keys:
                    notify_state.pop(k, None)
                save_config_unlocked(cfg)
            write_json(self, 200, {"ok": True})
            if pending_alerts:
                threading.Thread(target=dispatch_pending_alerts, args=(pending_alerts,), daemon=True).start()
            return

        if self.path == "/api/tasks/poll":
            vps_id = payload.get("vps_id") or ""
            if not vps_id:
                write_json(self, 400, {"ok": False, "error": "vps_id_missing"})
                return
            wait_seconds = 0
            try:
                wait_seconds = max(0, min(25, int(payload.get("wait_seconds") or 0)))
            except (TypeError, ValueError):
                wait_seconds = 0

            def _claim_tasks():
                now = int(time.time())
                available = []
                expired_notifications = []
                with cfg_lock():
                    cfg = load_config()
                    tasks = cfg.setdefault("tasks", {})
                    for task_id in list(tasks.keys()):
                        task = tasks[task_id]
                        if task.get("status") in {"success", "failed"} and now - int(task.get("completed_at") or now) > 86400:
                            tasks.pop(task_id, None)
                    for task_id, task in tasks.items():
                        if task.get("vps_id") != vps_id:
                            continue
                        status = task.get("status")
                        created_at = int(task.get("created_at") or now)
                        picked_at = int(task.get("picked_at") or 0)
                        attempts = int(task.get("attempts") or 0)
                        if status == "pending" and now - created_at > TASK_TTL_SECONDS:
                            message = "指令超过 10 分钟未执行已自动过期，请重新操作。"
                            task["status"] = "failed"
                            task["message"] = message
                            task["completed_at"] = now
                            expired_notifications.append((
                                task.get("created_chat_id"),
                                f"{vps_id} / {task.get('username') or ''}".strip(" /"),
                                message,
                            ))
                            continue
                        if status == "running" and picked_at and now - picked_at > 120 and attempts >= 3:
                            message = "节点超过重试次数仍未回传结果，任务已停止重试。"
                            task["status"] = "failed"
                            task["message"] = message
                            task["completed_at"] = now
                            expired_notifications.append((
                                task.get("created_chat_id"),
                                f"{vps_id} / {task.get('username') or ''}".strip(" /"),
                                message,
                            ))
                            continue
                        runnable = status == "pending" or (status == "running" and now - picked_at > 120 and attempts < 3)
                        if not runnable:
                            continue
                        task["status"] = "running"
                        task["picked_at"] = now
                        task["attempts"] = attempts + 1
                        available.append({
                            "id": task_id,
                            "action": task.get("action"),
                            "username": task.get("username"),
                            "params": task.get("params") or {},
                        })
                    save_config_unlocked(cfg)
                return available, expired_notifications

            ev = get_vps_event(vps_id)
            ev.clear()
            available, expired_notifications = _claim_tasks()
            if not available and wait_seconds > 0:
                ev.wait(timeout=wait_seconds)
                ev.clear()
                more_avail, more_expired = _claim_tasks()
                available.extend(more_avail)
                expired_notifications.extend(more_expired)

            for chat_id, title, message in expired_notifications:
                if chat_id:
                    send_message(chat_id, f"执行失败：{title}\n{message}")
            write_json(self, 200, {"ok": True, "tasks": available})
            return

        if self.path == "/api/tasks/result":
            task_id = payload.get("task_id") or ""
            vps_id = payload.get("vps_id") or ""
            ok_value = bool(payload.get("ok"))
            message = payload.get("message") or ("执行成功" if ok_value else "执行失败")
            with cfg_lock():
                cfg = load_config()
                task = (cfg.setdefault("tasks", {})).get(task_id)
                if not task or task.get("vps_id") != vps_id:
                    write_json(self, 404, {"ok": False, "error": "task_not_found"})
                    return
                task["status"] = "success" if ok_value else "failed"
                task["message"] = message
                task["completed_at"] = int(time.time())
                chat_id = task.get("created_chat_id")
                tg_id = task.get("created_by")
                username = task.get("username") or ""
                save_config_unlocked(cfg)
            if chat_id:
                title = f"{vps_id} / {username}".strip(" /")
                prefix = "执行成功" if ok_value else "执行失败"
                send_message(chat_id, f"{prefix}：{title}\n{message}")
                if ok_value and tg_id:
                    send_home(chat_id, tg_id)
            write_json(self, 200, {"ok": True})
            return

        if self.path == "/api/bind-token":
            with cfg_lock():
                cfg = load_config()
                token = secrets.token_urlsafe(8)
                pending = cfg.setdefault("pending_bind_tokens", {})
                pending[token] = {
                    "vps_id": payload.get("vps_id"),
                    "vps_name": payload.get("vps_name"),
                    "username": payload.get("username"),
                    "account_uid": payload.get("account_uid") or "",
                    "expires_at": int(time.time()) + 600,
                }
                username = get_bot_username(cfg)
                save_config_unlocked(cfg)
            if not username:
                write_json(self, 500, {"ok": False, "error": "bot_username_missing"})
            else:
                write_json(self, 200, {"ok": True, "link": f"https://t.me/{username}?start=bind_{token}"})
            return

        if self.path == "/api/test":
            cfg = load_config()
            errors = []
            admin_ids = cfg.get("admin_chat_ids") or []
            if not admin_ids:
                errors.append("管理员 TG ID 未配置")
            for chat_id in admin_ids:
                resp = send_message(chat_id, f"通知测试成功：{payload.get('vps_name') or payload.get('vps_id') or '主控机'}")
                if not resp.get("ok"):
                    errors.append(resp.get("description") or "sendMessage failed")
            write_json(self, 200, {"ok": len(errors) == 0, "errors": errors})
            return

        write_json(self, 404, {"ok": False, "error": "not_found"})


def run_http():
    cfg = load_config()
    host = cfg.get("listen_host") or "0.0.0.0"
    port = int(cfg.get("listen_port") or 25888)
    server = http.server.ThreadingHTTPServer((host, port), Handler)
    server.serve_forever()


if __name__ == "__main__":
    threading.Thread(target=process_updates, daemon=True).start()
    threading.Thread(target=monitor_offline_nodes, daemon=True).start()
    run_http()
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
      err "无法识别系统的服务管理方式，无法安装主控服务。"; tech_detail "需要 systemd 或 OpenRC"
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
      echo "无法启用：该用户已超流量，请先清零流量或调大流量上限。"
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
      msg="该任务上次执行未完成，为防止重复执行已拒绝，请手动确认用户状态。"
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
        warn "任务结果保存失败，将在下次同步时重试。"; tech_detail "$task_id"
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
      warn "TG Bot 主控服务刷新失败，请稍后进入「Telegram Bot」检查。"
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
    ok "TG Bot 已启动并完成首次上报，在 TG Bot 中点击「刷新」即可查看。"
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
    [ -n "$token" ] || return 1
  fi

  if [ -n "$cur_admin" ]; then
    read -r -p "  管理员 TG ID（回车保持当前值）: " admin_id
    [ -n "$admin_id" ] || admin_id="$cur_admin"
  else
    read -r -p "  管理员 TG ID（回车返回）: " admin_id
    [ -n "$admin_id" ] || return 1
  fi
  [[ "$admin_id" =~ ^[0-9]+$ ]] || { warn "管理员 TG ID 必须是数字。"; pause; return 1; }

  if [ -n "$cur_port" ]; then
    read -r -p "  主控监听端口（回车保持当前值: ${cur_port}）: " port
    port="${port:-$cur_port}"
  else
    read -r -p "  主控监听端口（回车默认 25888）: " port
    port="${port:-25888}"
  fi
  is_valid_port "$port" || { warn "端口无效。"; pause; return 1; }

  if [ -n "$cur_vps_name" ]; then
    read -r -p "  本机名称（支持中文，回车保持当前值: ${cur_vps_name}）: " vps_name
    [ -n "$vps_name" ] || vps_name="$cur_vps_name"
  else
    read -r -p "  本机名称（支持中文，如 香港CN2，回车返回）: " vps_name
    [ -n "$vps_name" ] || return 1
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
    ok "本机数据已上报，在 TG Bot 中发送 /start 或点击「刷新」即可查看。"
  else
    local _reason=""
    [ -n "$_err_file" ] && [ -s "$_err_file" ] && _reason="$(cat "$_err_file" 2>/dev/null || true)"
    rm -f "$_err_file" >/dev/null 2>&1 || true
    warn "主控机已启动，但首次上报失败${_reason:+（${_reason}）}，后台任务会继续自动重试。"
  fi
  join_uri="$(tg_build_join_uri "$public_url" "$secret" 2>/dev/null || true)"
  echo ""
  ok "主控机已就绪。"
  param_echo "Bot 用户名" "@${username}"
  [ -n "$join_uri" ] && param_echo "被控机接入串" "$join_uri"
  echo -e "  ${D}提示：复制上方接入串，到其他 VPS 的「把本机接入主控机」中粘贴即可接入。${NC}"
  echo ""
  pause
}

tg_setup_agent() {
  local cfg raw center_url secret vps_id vps_name
  local cur_url cur_secret cur_vps_name
  clear
  print_rect_title "把本机接入主控机" 56
  echo -e "  ${B}接入步骤：${NC}"
  echo -e "    ${D}1. 先在「主控机」的 Telegram Bot 页面复制以 sb-tg:// 开头的「接入串」${NC}"
  echo -e "    ${D}2. 在下方直接粘贴该接入串，并给当前这台 VPS 起一个好认的名字（如 日本东京）${NC}"
  echo -e "    ${D}3. 确保主控机已放行监听端口（默认 25888），接入后即可在 TG Bot 里统一管理${NC}"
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
    [ -n "$center_url" ] || return 1

    if [ -n "$cur_secret" ]; then
      read -r -p "  接入密钥（回车保持当前值）: " secret
      [ -n "$secret" ] || secret="$cur_secret"
    else
      read -r -p "  接入密钥（回车返回）: " secret
      [ -n "$secret" ] || return 1
    fi
  fi

  if [ -n "$cur_vps_name" ]; then
    read -r -p "  本机名称（支持中文，回车保持当前值: ${cur_vps_name}）: " vps_name
    [ -n "$vps_name" ] || vps_name="$cur_vps_name"
  else
    read -r -p "  本机名称（支持中文，如 日本东京，回车返回）: " vps_name
    [ -n "$vps_name" ] || return 1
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
    ok "已接入主控机，在 TG Bot 中点击「刷新」即可查看；若暂未显示，请稍候片刻再刷新。"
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
  echo -e "    ${D}2. 把链接发给对方，对方直接粘贴发送给 TG Bot（或在 Telegram 中点开）即可完成绑定${NC}"
  echo -e "    ${D}3. 绑定后对方只能查看自己的流量、流量上限与到期日，并接收 90% 流量与临期提醒，看不到其他用户${NC}"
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
      ask_confirm_yn "  确认停用 TG Bot 并保留配置？[y/N]: " || return 0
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
      echo -e "  ${UI_TXT}通过 TG Bot 集中管理多台 VPS 的用户流量（类似 VPS 探针）：${NC}"
      echo -e "    ${D}• 管理员：随时查所有机器流量、远程停用/续期/改套餐，接收失联与到期提醒${NC}"
      echo -e "    ${D}• 拼车用户：绑定后可自助查自己的流量，自动收到超额和到期提醒${NC}"
      echo ""
      echo -e "  ${B}快速上手（共 4 步）：${NC}"
      echo -e "    ${D}第 1 步：挑 1 台稳定的 VPS，选「1. 把本机设为主控机」（只需填一次 Bot 信息）${NC}"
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

# >>>>>>>>> END MODULE: 63_telegram_bot.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 64_warp.sh <<<<<<<<<<<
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
  split_rule_confirm_relay_to_warp "$files_json" || return 0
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
  read -r -p "  请输入规则名（回车返回）: " raw
  [ -n "${raw:-}" ] || return 0
  file="$(warp_normalize_rule_file "$raw")" || { pause; return 1; }
  if ! warp_validate_rule_file "$file"; then
    err "未在 SagerNet rule-set 中找到：$file"
    pause
    return 1
  fi
  name="自定义：${file%.srs}"
  files_json="$(split_rule_files_json_from_args "$file")" || return 1
  split_rule_confirm_relay_to_warp "$files_json" || return 0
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
  read -r -p "  请输入要删除的编号（回车返回）: " raw
  [ -n "${raw:-}" ] || return 0
  [ "$raw" = "0" ] && return 0

  mapfile -t idx < <(parse_plus_selections "$raw")
  [ "${#idx[@]}" -gt 0 ] || { warn "未选择任何分流。"; pause; return 0; }
  for n in "${idx[@]}"; do
    [ "$n" = "99" ] && has_delete_all=1
  done
  if [ "$has_delete_all" = "1" ]; then
    if [ "${#idx[@]}" -ne 1 ]; then
      err "删除全部分流不能和其他编号一起使用。"
      pause
      return 1
    fi
    ask_confirm_yn "确认删除全部 WARP 分流？[y/N]: " || return 0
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
  echo -e "  ${D}说明：让指定网站或全部出口流量改走 Cloudflare IP。${NC}"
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

# >>>>>>>>> END MODULE: 64_warp.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 65_subscription.sh <<<<<<<<<<<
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
#!/usr/bin/env python3
"""Sing-box 用户订阅服务（极简只读）。

GET /<32位随机码> → base64 通用链接 + subscription-userinfo 响应头（小火箭格式）。
节点内容由管理脚本预先写入 index.json；流量与到期每次请求实时读取用户数据库。
用法: sub_server.py <订阅数据目录> <用户数据库路径>
"""
import calendar
import datetime
import http.server
import json
import os
import re
import socket
import sys
import threading

TOKEN_RE = re.compile(r"^/([A-Za-z0-9]{32})$")
GIB = 1073741824
BUSINESS_UTC_OFFSET = 8 * 3600  # 与脚本 BUSINESS_TZ=CST-8 一致


class JsonCache:
    """按文件修改时间缓存 JSON，文件损坏时沿用上一份有效内容。"""

    def __init__(self, path):
        self.path = path
        self.mtime = None
        self.data = {}
        self.lock = threading.Lock()

    def get(self):
        with self.lock:
            try:
                mtime = os.stat(self.path).st_mtime_ns
            except OSError:
                return {}
            if mtime != self.mtime:
                try:
                    with open(self.path, encoding="utf-8") as f:
                        data = json.load(f)
                    if isinstance(data, dict):
                        self.data = data
                        self.mtime = mtime
                except (OSError, ValueError):
                    pass
            return self.data


def _int(value):
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return 0


def expire_epoch(expire_at):
    """到期日 YYYY-MM-DD 当天 00:00（东八区）即视为到期；0/空表示永久。"""
    text = str(expire_at or "0").strip()
    if text in ("", "0"):
        return None
    try:
        day = datetime.datetime.strptime(text, "%Y-%m-%d")
    except ValueError:
        return None
    return calendar.timegm(day.timetuple()) - BUSINESS_UTC_OFFSET


def userinfo_header(user):
    """subscription-userinfo: upload=; download=; total=; expire=（不限流量/永久则省略对应项）"""
    up = max(0, _int(user.get("used_up_bytes")))
    down = max(0, _int(user.get("used_down_bytes")))
    used = max(0, up + down + _int(user.get("manual_added_bytes")))
    upload = min(up, used)
    parts = ["upload=%d" % upload, "download=%d" % (used - upload)]
    quota_gb = _int(user.get("quota_gb"))
    if quota_gb > 0:
        parts.append("total=%d" % (quota_gb * GIB))
    expire = expire_epoch(user.get("expire_at"))
    if expire is not None:
        parts.append("expire=%d" % expire)
    return "; ".join(parts)


def lookup(index, users, token):
    """返回 (body, header)；随机码无效、用户已删除或同名新号（uid 不符）时返回 None。"""
    entry = (index.get("tokens") or {}).get(token)
    if not isinstance(entry, dict):
        return None
    name = entry.get("user") or ""
    user = (users.get("users") or {}).get(name)
    if not isinstance(user, dict):
        return None
    if str(user.get("uid") or "") != str(entry.get("uid") or ""):
        return None
    return str(entry.get("body") or ""), userinfo_header(user)


def make_handler(index_cache, db_cache):
    class Handler(http.server.BaseHTTPRequestHandler):
        server_version = "nginx"
        sys_version = ""

        def _serve(self, with_body):
            match = TOKEN_RE.match(self.path.split("?", 1)[0])
            found = lookup(index_cache.get(), db_cache.get(), match.group(1)) if match else None
            if found is None:
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            body, header = found
            payload = body.encode("ascii", "ignore")
            self.send_response(200)
            self.send_header("Content-Type", "text/plain; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("subscription-userinfo", header)
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            if with_body:
                self.wfile.write(payload)

        def do_GET(self):
            self._serve(True)

        def do_HEAD(self):
            self._serve(False)

        def log_message(self, *args):
            pass  # 不记访问日志，避免随机码落盘

    return Handler


class DualStackServer(http.server.ThreadingHTTPServer):
    daemon_threads = True
    address_family = socket.AF_INET6

    def server_bind(self):
        try:
            self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        except (AttributeError, OSError):
            pass
        super().server_bind()


def main():
    if len(sys.argv) != 3:
        print("usage: sub_server.py <subscription_dir> <user_db_file>", file=sys.stderr)
        return 2
    sub_dir, db_file = sys.argv[1], sys.argv[2]
    try:
        with open(os.path.join(sub_dir, "server.json"), encoding="utf-8") as f:
            port = int(json.load(f).get("port") or 25889)
    except (OSError, ValueError, TypeError):
        port = 25889
    handler = make_handler(JsonCache(os.path.join(sub_dir, "index.json")), JsonCache(db_file))
    try:
        server = DualStackServer(("::", port), handler)
    except OSError:
        server = http.server.ThreadingHTTPServer(("0.0.0.0", port), handler)
        server.daemon_threads = True
    server.serve_forever()
    return 0


if __name__ == "__main__":
    sys.exit(main())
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

# >>>>>>>>> END MODULE: 65_subscription.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 70_export.sh <<<<<<<<<<<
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

# >>>>>>>>> END MODULE: 70_export.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 80_installer.sh <<<<<<<<<<<
# ============================================================
# 模块: 80_installer.sh
# 职责: sing-box 安装/更新/卸载、systemd 服务、cron、系统工具
# 依赖: 00_base.sh, 01_utils.sh, 10_config.sh, 50_v2ray_api.sh
# ============================================================

# ---------- 依赖安装 ----------

_install_core_deps_quiet() {
  local _PKG_INSTALL_QUIET=1
  local -a pkgs=(curl jq openssl tar python3) missing=()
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
  # 首次安装 python3（订阅服务需要）在小内存机器上可能要 1～2 分钟，提前说明避免误以为卡死
  local _deps_label="正在检查并安装系统依赖..."
  pkg_installed python3 || _deps_label="正在安装 python3，首次需要 1～2 分钟..."
  run_with_spinner "$_deps_label" _install_core_deps_quiet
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
  # 订阅服务已开启时同步刷新订阅程序
  if sub_service_installed; then
    sub_install_service >/dev/null 2>&1 || true
  fi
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
  if sub_service_installed; then
    run_with_spinner "正在同步刷新订阅服务..." bash "$SB_TARGET_SCRIPT" --refresh-subscription \
      || warn "订阅服务自动刷新失败，进入「导出配置」时会自动重试。"
  fi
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
  sub_refresh_if_enabled >/dev/null 2>&1 || true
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
  run_with_spinner "正在开启订阅服务..." sub_install_service \
    || warn "订阅服务开启失败，进入「导出配置」时会自动重试。"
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
  sub_stop_service || true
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

# >>>>>>>>> END MODULE: 80_installer.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 90_protocol_menu.sh <<<<<<<<<<<
# ============================================================
# 模块: 90_protocol_menu.sh
# 职责: 协议管理菜单、安装/卸载协议、系统工具与状态概览
# 依赖: 00_base.sh, 10_config.sh, 20_protocol.sh, 30_route.sh
# ============================================================

# ---------- 协议状态摘要 ----------

protocol_status_summary() {
  local json="$1"
  local all_lines proto label ports is_installable p
  all_lines="$(protocol_entry_inventory "$json")"

  for proto in "${SUPPORTED_PROTOCOLS[@]}"; do
    label="$proto"
    ports="$(printf '%s\n' "$all_lines" | awk -F '\x01' -v p="$proto" 'NF >= 3 && $2 == p { print $3 }' | sort -n | uniq | paste -sd'|' -)"

    if [ -n "$ports" ]; then
      printf '%s\t%s\t%s\n' "$label" "已安装" "$ports"
    else
      is_installable=0
      for p in "${INSTALLABLE_PROTOCOLS[@]}"; do
        if [ "$p" = "$proto" ]; then
          is_installable=1
          break
        fi
      done
      if [ "$is_installable" -eq 1 ]; then
        printf '%s\t%s\t%s\n' "$label" "未安装" ""
      fi
    fi
  done
}

protocol_entry_table() {
  local json="$1"
  protocol_entry_inventory "$json" | sort_tsv_by_protocol 1
}

# ---------- 协议安装菜单 ----------

prompt_password_or_return() {
  local prompt="${1:-Password（回车随机生成）: }" outvar="$2" val
  [[ "$prompt" == "  "* ]] || prompt="  ${prompt}"
  read -r -p "$prompt" val
  printf -v "$outvar" '%s' "${val:-}"
  return 0
}

prompt_ss2022_password_or_return() {
  local outvar="$1" val
  read -r -p "  Password（回车随机生成）: " val
  if [ -n "${val:-}" ] && ! ss2022_prepare_password_pair "$val" >/dev/null 2>&1; then
    warn "密码格式不正确，建议直接回车自动生成。"
    return 1
  fi
  printf -v "$outvar" '%s' "${val:-}"
  return 0
}

# ---------- 安装菜单通用助手 ----------
# protocol_install_menu 的工作状态放在以下全局变量里，助手函数直接读写它们，
# 避免用命令替换调用导致子 shell 丢状态。每次进入安装菜单时重新初始化。
#   _INSTALL_JSON        当前待提交的配置 JSON
#   _INSTALL_ADDED_KEYS  本次新增的节点 key（数组）
#   _INSTALL_PORT        install_pick_port 选出的端口
#   _INSTALL_ENTRY_KEY   install_pick_port 算出的节点 key

# 检测某端口是否被系统其他进程占用，若被占返回占用进程名
system_port_owner() {
  local port="$1" layer="${2:-tcp}"
  has_cmd ss || return 1
  local flag="-nlpt"
  [ "$layer" = "udp" ] && flag="-nlpu"
  local line proc
  line="$(ss "$flag" 2>/dev/null | awk -v p=":${port}" '$4 ~ (p "$") {print; exit}')"
  [ -n "$line" ] || return 1
  proc="$(printf '%s' "$line" | sed -nE 's/.*users:\(\("([^"]+)".*/\1/p')"
  echo "${proc:-其他进程}"
}

# 判断某端口是否对指定协议完全空闲（既不在 sing-box 配置中冲突，也没被外部进程占用）
port_is_free_for_protocol() {
  local json="$1" proto="$2" port="$3" exclude_tag="${4:-}"
  if port_conflict_for_protocol "$json" "$proto" "$port" "$exclude_tag"; then
    return 1
  fi
  local layer t owner
  layer="$(protocol_transport_layer "$proto")"
  for t in $layer; do
    owner="$(system_port_owner "$port" "$t" 2>/dev/null || true)"
    if [ -n "$owner" ] && [ "$owner" != "sing-box" ]; then
      return 1
    fi
  done
  return 0
}

# 按协议类别返回优先尝试的常用端口顺位（全占满后才退回高位随机端口）
protocol_preferred_ports() {
  local proto="$1"
  case "$proto" in
    anytls|hysteria2|vless-reality|tuic|trojan)
      echo "443 8443 2053 2083 2087 2096"
      ;;
    shadowsocks|mieru)
      echo "80 8080 8880 2052 2082 2086 2095"
      ;;
    socks)
      echo "1080 8080 8880 2052 2082 2086 2095"
      ;;
    vmess-ws)
      echo "8001"
      ;;
    vless-ws)
      echo "8002"
      ;;
    *)
      echo ""
      ;;
  esac
}

# 自动挑选真正空闲的端口：优先默认端口与同类别常用端口池，全占满再在 10000-50000 之间随机挑空闲端口
# 不排除已有同协议节点，绝不静默占回旧端口；候选耗尽返回 1。
auto_pick_free_port() {
  local json="$1" proto="$2" preferred="${3:-}"
  local candidate tries=0
  if [ -n "$preferred" ] && port_is_free_for_protocol "$json" "$proto" "$preferred" ""; then
    echo "$preferred"
    return 0
  fi
  for candidate in $(protocol_preferred_ports "$proto"); do
    [ "$candidate" = "$preferred" ] && continue
    if port_is_free_for_protocol "$json" "$proto" "$candidate" ""; then
      echo "$candidate"
      return 0
    fi
  done
  while [ "$tries" -lt 40 ]; do
    candidate=$(( 10000 + (RANDOM * 32768 + RANDOM) % 40000 ))
    if port_is_free_for_protocol "$json" "$proto" "$candidate" ""; then
      echo "$candidate"
      return 0
    fi
    tries=$((tries + 1))
  done
  return 1
}

# 选端口并做冲突检查（含外部进程占用诊断与自动推荐端口）：
# 仅允许真正空闲的端口，避免意外覆盖已有节点；成功设置 _INSTALL_PORT/_INSTALL_ENTRY_KEY，返回 0。
install_pick_port() {
  local proto="$1" prompt="$2" default="$3" conflict_desc="${4:-已被其他节点占用}"
  local port entry_key suggested owner layer t cur_prompt="$prompt" cur_default="$default"
  while true; do
    ask_port_or_return "$cur_prompt" "$cur_default" port || return 1
    entry_key="$(entry_key_from_parts "$proto" "$port")" || return 1
    if port_conflict_for_protocol "$_INSTALL_JSON" "$proto" "$port" ""; then
      suggested="$(auto_pick_free_port "$_INSTALL_JSON" "$proto" "$port" 2>/dev/null || true)"
      if [ -n "$suggested" ]; then
        warn "端口 ${port} ${conflict_desc}，已为你推荐空闲端口 ${suggested}。"
        cur_default="$suggested"
        cur_prompt="请输入新端口（回车使用推荐端口 ${suggested}，输入 0 返回）: "
      else
        warn "端口 ${port} ${conflict_desc}，请手动输入其他空闲端口（输入 0 返回）。"
      fi
      continue
    fi
    owner=""
    layer="$(protocol_transport_layer "$proto")"
    for t in $layer; do
      owner="$(system_port_owner "$port" "$t" 2>/dev/null || true)"
      if [ -n "$owner" ] && [ "$owner" != "sing-box" ]; then
        break
      fi
      owner=""
    done
    if [ -n "$owner" ]; then
      suggested="$(auto_pick_free_port "$_INSTALL_JSON" "$proto" "$port" 2>/dev/null || true)"
      if [ -n "$suggested" ]; then
        warn "端口 ${port} 正被系统进程 ${owner} 占用，已为你推荐空闲端口 ${suggested}。"
        cur_default="$suggested"
        cur_prompt="请输入新端口（回车使用推荐端口 ${suggested}，输入 0 返回）: "
      else
        warn "端口 ${port} 正被系统进程 ${owner} 占用，请手动输入其他空闲端口（输入 0 返回）。"
      fi
      continue
    fi
    break
  done
  _INSTALL_PORT="$port"
  _INSTALL_ENTRY_KEY="$entry_key"
}

# 把一个已生成的 inbound 写入 _INSTALL_JSON（同 tag 覆盖），并记入新增节点。
install_append_inbound() {
  local entry_key="$1" inbound="$2"
  _INSTALL_JSON="$(echo "$_INSTALL_JSON" | jq --arg ek "$entry_key" --argjson inb "$inbound" \
    '.inbounds |= map(select(.tag != $ek)) | .inbounds += [$inb]')"
  _INSTALL_ADDED_KEYS+=("$entry_key")
}

# 按 meta 快照清理一批已删除的 hy2 节点的跳跃规则与记录（卸载/清空配置共用）。
# 参数：meta JSON，之后是 entry_key 列表。只删没有其它节点在用的范围。
# 回显更新后的 meta JSON；调用方在有变化时 meta_save。
hy2_hop_cleanup_removed() {
  local meta_json="${1:-}"; shift
  [ -n "$meta_json" ] || meta_json='{}'
  local _meta_out="$meta_json" _tag _range _port _after
  for _tag in "$@"; do
    _range="$(hy2_hop_range_from_meta "$_meta_out" "$_tag")"
    [ -n "$_range" ] || continue
    hy2_parse_hop_range "$_range" || continue
    _port="$(entry_key_to_port "$_tag")"
    _after="$(hy2_hop_range_del_from_meta "$_meta_out" "$_tag")"
    if hy2_hop_range_in_use_by_meta "$_after" "$_HOP_START" "$_HOP_END" "$_tag"; then
      _meta_out="$_after"
      continue
    fi
    hy2_hop_remove "$_HOP_START" "$_HOP_END" "$_port"
    _meta_out="$_after"
  done
  echo "$_meta_out"
}

protocol_install_menu() {
  local json="$1"
  local choice_arr sel
  local -a added_node_keys=()
  local -a reality_meta_tags=()
  local -a reality_meta_pubs=()
  local -a hy2_meta_tags=()
  local -a hy2_meta_ranges=()
  local -a hy2_old_ranges=()
  local i=1 proto desc
  echo -e "\n  ${W}可安装的协议${NC} ${D}（支持多选，用 + 连接，如 1+3）${NC}"
  ui_thin_hr 46
  for proto in "${INSTALLABLE_PROTOCOLS[@]}"; do
    desc="${PROTO_DESC[$proto]:-}"
    printf '  %b%d.%b %-15s %b%s%b\n' "$C" "$i" "$NC" "$proto" "$D" "$desc" "$NC"
    i=$((i+1))
  done
  ui_thin_hr 46
  read -r -p "  请输入协议编号（回车返回）: " sel
  [ -z "${sel:-}" ] && return 0
  mapfile -t choice_arr < <(parse_plus_selections "${sel:-}")
  [ ${#choice_arr[@]} -eq 0 ] && return 0

  local c port listen sni path priv sid entry_key inbound pub generated_pair uuid pass method server_pass user_pass username
  local obfs_type obfs_pass obfs_choice hop_answer hop_range hop_enabled hop_start hop_end
  for c in "${choice_arr[@]}"; do
    if ! [[ "$c" =~ ^[0-9]+$ ]] || [ "$c" -lt 1 ] || [ "$c" -gt "${#INSTALLABLE_PROTOCOLS[@]}" ]; then
      warn "输入无效：$c"
      sleep 1
      return 0
    fi
  done

  _INSTALL_JSON="$json"
  _INSTALL_ADDED_KEYS=()
  # Hysteria2 跳跃范围的旧值快照（用于重装换范围、关闭跳跃时清理旧规则）
  local _meta_snapshot
  _meta_snapshot="$(meta_load 2>/dev/null)" || _meta_snapshot='{}'
  [ -n "$_meta_snapshot" ] || _meta_snapshot='{}'

  local install_mode="fast" mode_ans
  echo ""
  read -r -p "  回车极速配置，输入 c 自定义参数: " mode_ans
  mode_ans="$(trim_ws "${mode_ans:-}")"
  if [[ "${mode_ans,,}" == "c" ]]; then
    install_mode="custom"
  fi

  for c in "${choice_arr[@]}"; do
    proto="${INSTALLABLE_PROTOCOLS[$((c-1))]}"
    case "$proto" in
      vless-reality)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" vless-reality 443)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts vless-reality "$port")"
          generated_pair="$(generate_reality_keypair_auto 2>/dev/null || true)"
          priv="${generated_pair%%$'\t'*}"
          pub="${generated_pair#*$'\t'}"
          if [ -z "$priv" ] || [ -z "$pub" ]; then
            warn "自动生成 Reality 密钥对失败。"
            pause
            return 0
          fi
          sid="$(openssl rand -hex 4 2>/dev/null || head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' | cut -c1-8)"
          local _r_tmp _r_picked
          _r_tmp="$(mktemp /tmp/sb-sni-fast.XXXXXX)" || { warn "创建临时文件失败。"; pause; return 0; }
          _pick_r_sni() { auto_pick_tls_domain > "$1"; }
          if [ -t 1 ] && [ -t 2 ]; then
            run_with_spinner "正在并行测速挑选 Reality 推荐域名..." _pick_r_sni "$_r_tmp" || true
          else
            _pick_r_sni "$_r_tmp" || true
          fi
          _r_picked="$(cat "$_r_tmp" 2>/dev/null || true)"
          rm -f "$_r_tmp" 2>/dev/null || true
          sni="${_r_picked%%$'\t'*}"
          [ -n "$sni" ] || sni="www.microsoft.com"
          say "极速配置 Reality：端口 ${port}，SNI ${sni}"
        else
          install_pick_port vless-reality "Reality 端口（回车默认 443）: " "443" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          read -r -p "  Private Key（回车自动生成）: " priv
          pub=""
          if [ -z "$priv" ]; then
            generated_pair="$(generate_reality_keypair_auto 2>/dev/null || true)"
            priv="${generated_pair%%$'\t'*}"
            pub="${generated_pair#*$'\t'}"
            if [ -z "$priv" ] || [ -z "$pub" ]; then
              warn "自动生成 Reality 密钥对失败。"
              pause
              return 0
            fi
            param_echo "Private Key" "$priv"
            param_echo "Public Key" "$pub"
          else
            read -r -p "  Public Key（必填，与 Private Key 配对，回车返回）: " pub
            [ -n "$pub" ] || return 0
          fi
          read -r -p "  Short ID（回车随机生成）: " sid
          if [ -z "$sid" ]; then
            sid="$(openssl rand -hex 4 2>/dev/null || true)"
            if [ -z "$sid" ]; then sid="$(head -c 16 /dev/urandom | od -An -tx1 | tr -d ' \n' | cut -c1-8)"; fi
            param_echo "Short ID" "$sid"
          fi
          sni="$(choose_tls_domain "Reality" "reality")" || return 0
        fi
        inbound="$(build_vless_reality_inbound "$port" "$sni" "$priv" "$sid")"
        uuid="$(echo "$inbound" | jq -r '.users[0].uuid // empty')"
        param_echo "UUID" "$uuid"
        install_append_inbound "$entry_key" "$inbound"
        if [ -n "$pub" ]; then
          reality_meta_tags+=("$entry_key")
          reality_meta_pubs+=("$pub")
        fi
        ;;
      anytls)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" anytls 443)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts anytls "$port")"
          sni="$(random_pick_tls_domain)"
          pass=""
          say "极速配置 AnyTLS：端口 ${port}，SNI ${sni}"
        else
          install_pick_port anytls "AnyTLS 端口（回车默认 443）: " "443" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          sni="$(choose_tls_domain "AnyTLS" "selfsigned")" || return 0
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
        fi
        if ! inbound="$(build_anytls_inbound "$port" "$sni" "$pass")"; then
          err "生成 AnyTLS 配置失败：证书文件未能生成。"
          pause
          return 0
        fi
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      hysteria2)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" hysteria2 443)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts hysteria2 "$port")"
          sni="$(random_pick_tls_domain)"
          pass=""
          obfs_type="gecko"
          obfs_pass="$(random_url_safe_password 16)"
          hop_enabled=1
          hop_start="$HY2_HOP_DEFAULT_START"; hop_end="$HY2_HOP_DEFAULT_END"
          if ! hy2_hop_range_valid "$hop_start" "$hop_end" "$port" || hy2_hop_range_in_use_by_meta "$_meta_snapshot" "$hop_start" "$hop_end" "$entry_key"; then
            hop_enabled=0
          fi
          say "极速配置 Hysteria2：端口 UDP ${port}，SNI ${sni}，混淆 gecko"
        else
          install_pick_port hysteria2 "Hysteria2 端口（回车默认 443，可与 TCP 协议的 443 端口并存）: " "443" "已被其他 Hysteria2 占用" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          sni="$(choose_tls_domain "Hysteria2" "selfsigned")" || return 0
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
          # 混淆：默认 gecko，可切 salamander 或不启用；混淆密码与认证密码分开两个。
          read -r -p "  混淆类型（1=gecko，2=salamander，3=不启用，回车默认 1）: " obfs_choice
          case "${obfs_choice:-1}" in
            2) obfs_type="salamander" ;;
            3) obfs_type="" ;;
            *) obfs_type="gecko" ;;
          esac
          obfs_pass=""
          if [ -n "$obfs_type" ]; then
            while true; do
              prompt_password_or_return "混淆密码（至少 4 位，回车随机生成）: " obfs_pass || { pause; return 0; }
              if [ -z "$obfs_pass" ]; then
                obfs_pass="$(random_url_safe_password 16)"
                break
              fi
              if [ "${#obfs_pass}" -lt 4 ]; then
                warn "混淆密码至少需要 4 个字符（兼容 Quantumult X 要求），请重新输入或回车随机生成。"
                continue
              fi
              break
            done
            param_echo "混淆类型" "$obfs_type"
            param_echo "混淆密码" "$obfs_pass"
          fi
          # 端口跳跃：默认开，范围默认 42310-45545；sing-box 只监听 UDP 443，跳跃靠防火墙重定向。
          hop_enabled=1
          hop_start="$HY2_HOP_DEFAULT_START"; hop_end="$HY2_HOP_DEFAULT_END"
          read -r -p "  启用端口跳跃（回车默认开启，输入 n 关闭）: " hop_answer
          if [[ "${hop_answer:-}" =~ ^[Nn]$ ]]; then
            hop_enabled=0
          else
            while true; do
              read -r -p "  端口跳跃范围（回车默认 ${hop_start}-${hop_end}）: " hop_range
              hop_range="${hop_range:-${hop_start}-${hop_end}}"
              if ! hy2_parse_hop_range "$hop_range"; then
                warn "范围格式不对，应为 起始-结束，如 42310-45545。"
                continue
              fi
              hop_start="$_HOP_START"; hop_end="$_HOP_END"
              if ! hy2_hop_range_valid "$hop_start" "$hop_end" "$port"; then
                warn "范围无效：起始 ≥1024、结束 ≤65535、结束大于起始，且不能包含监听端口 ${port}。"
                continue
              fi
              if hy2_hop_range_in_use_by_meta "$_meta_snapshot" "$hop_start" "$hop_end" "$entry_key"; then
                warn "范围 ${hop_start}-${hop_end} 已被其他 Hysteria2 节点占用，请换一个范围。"
                continue
              fi
              break
            done
          fi
        fi
        if ! inbound="$(build_hysteria2_inbound "$port" "$sni" "$pass" "$obfs_type" "$obfs_pass")"; then
          err "生成 Hysteria2 配置失败：证书文件未能生成。"
          pause
          return 0
        fi
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        hy2_meta_tags+=("$entry_key")
        if [ "$hop_enabled" -eq 1 ]; then
          hy2_meta_ranges+=("${hop_start}-${hop_end}")
        else
          hy2_meta_ranges+=("")
        fi
        hy2_old_ranges+=("$(hy2_hop_range_from_meta "$_meta_snapshot" "$entry_key")")
        ;;
      shadowsocks)
        # SS2022 对时间敏感，自动校准时间
        ensure_system_time_accurate_lightweight "Shadowsocks 2022" || true
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" shadowsocks 80)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts shadowsocks "$port")"
          pass=""
          say "极速配置 Shadowsocks 2022：端口 ${port}"
        else
          install_pick_port shadowsocks "Shadowsocks 端口（回车默认 80）: " "80" "已被同层协议占用" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          prompt_ss2022_password_or_return pass || { pause; return 0; }
        fi
        if ! inbound="$(build_ss_inbound "$port" "$pass")"; then
          err "生成 Shadowsocks 配置失败。"
          pause
          return 0
        fi
        method="$(echo "$inbound" | jq -r '.method // empty')"
        server_pass="$(echo "$inbound" | jq -r '.password // empty')"
        user_pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        if [ -n "$server_pass" ] && [ "$server_pass" != "$user_pass" ]; then
          pass="${server_pass}:${user_pass}"
        else
          pass="$user_pass"
        fi
        param_echo "Method" "$method"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      mieru)
        if ! singbox_supports_mieru; then
          err "当前 sing-box 版本还不支持 mieru，请先在「更新与卸载」中更新 sing-box。"
          pause; return 0
        fi
        # mieru 用系统时间生成密钥，对时间敏感，自动校准时间
        ensure_system_time_accurate_lightweight "mieru" || true
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" mieru 80)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts mieru "$port")"
          pass=""
          say "极速配置 mieru：端口 ${port}"
        else
          install_pick_port mieru "mieru 端口（回车默认 80）: " "80" "已被同层协议占用" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
        fi
        inbound="$(build_mieru_inbound "$port" "$pass")"
        username="$(echo "$inbound" | jq -r '.users[0].name // empty')"
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "Username" "$username"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      socks)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" socks 1080)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts socks "$port")"
          pass="$(random_url_safe_password 16)"
          say "极速配置 SOCKS5（落地机）：端口 ${port}"
        else
          install_pick_port socks "SOCKS 端口（回车默认 1080）: " "1080" "已被同层协议占用" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
          [ -n "$pass" ] || pass="$(random_url_safe_password 16)"
        fi
        if ! inbound="$(build_socks_inbound "$port" "$pass")"; then
          err "生成 SOCKS 配置失败。"
          pause
          return 0
        fi
        username="$(echo "$inbound" | jq -r '.users[0].username // empty')"
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "Username" "$username"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      trojan)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" trojan 443)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts trojan "$port")"
          sni="$(random_pick_tls_domain)"
          pass=""
          say "极速配置 Trojan：端口 ${port}，SNI ${sni}"
        else
          install_pick_port trojan "Trojan 端口（回车默认 443）: " "443" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          sni="$(choose_tls_domain "Trojan" "selfsigned")" || return 0
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
        fi
        if ! inbound="$(build_trojan_inbound "$port" "$sni" "$pass")"; then
          err "生成 Trojan 配置失败：证书文件未能生成。"
          pause
          return 0
        fi
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      vmess-ws)
        # VMess 对时间敏感，自动校准时间
        ensure_system_time_accurate_lightweight "VMess" || true
        if [ "$install_mode" = "fast" ]; then
          listen="127.0.0.1"
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" vmess-ws 8001)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts vmess-ws "$port")"
          path="$(normalize_ws_path "")"
          say "极速配置 vmess-ws：127.0.0.1:${port}，Path ${path}"
        else
          read -r -p "  vmess-ws 监听地址（回车默认 127.0.0.1）: " listen; listen="${listen:-127.0.0.1}"
          install_pick_port vmess-ws "vmess-ws 端口（回车默认 8001）: " "8001" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          read -r -p "  WS Path（回车随机生成）: " path; path="$(normalize_ws_path "${path:-}")"
          param_echo "WS Path" "$path"
        fi
        inbound="$(build_vmess_ws_inbound "$port" "$listen" "$path")"
        uuid="$(echo "$inbound" | jq -r '.users[0].uuid // empty')"
        param_echo "UUID" "$uuid"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      vless-ws)
        if [ "$install_mode" = "fast" ]; then
          listen="127.0.0.1"
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" vless-ws 8002)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts vless-ws "$port")"
          path="$(normalize_ws_path "")"
          say "极速配置 vless-ws：127.0.0.1:${port}，Path ${path}"
        else
          read -r -p "  vless-ws 监听地址（回车默认 127.0.0.1）: " listen; listen="${listen:-127.0.0.1}"
          install_pick_port vless-ws "vless-ws 端口（回车默认 8002）: " "8002" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          read -r -p "  WS Path（回车随机生成）: " path; path="$(normalize_ws_path "${path:-}")"
          param_echo "WS Path" "$path"
        fi
        inbound="$(build_vless_ws_inbound "$port" "$listen" "$path")"
        uuid="$(echo "$inbound" | jq -r '.users[0].uuid // empty')"
        param_echo "UUID" "$uuid"
        install_append_inbound "$entry_key" "$inbound"
        ;;
      tuic)
        if [ "$install_mode" = "fast" ]; then
          if ! port="$(auto_pick_free_port "$_INSTALL_JSON" tuic 443)"; then
            err "未能自动找到空闲端口，请稍后重试或改用自定义参数手动指定端口。"
            pause; return 0
          fi
          entry_key="$(entry_key_from_parts tuic "$port")"
          sni="$(random_pick_tls_domain)"
          pass=""
          say "极速配置 TUIC：端口 UDP ${port}，SNI ${sni}"
        else
          install_pick_port tuic "TUIC 端口（回车默认 443，可与 TCP 协议的 443 端口并存）: " "443" "已被其他 TUIC 占用" || return 0
          port="$_INSTALL_PORT"; entry_key="$_INSTALL_ENTRY_KEY"
          sni="$(choose_tls_domain "TUIC" "selfsigned")" || return 0
          prompt_password_or_return "Password（回车随机生成）: " pass || { pause; return 0; }
        fi
        if ! inbound="$(build_tuic_inbound "$port" "$sni" "$pass")"; then
          err "生成 TUIC 配置失败：证书文件未能生成。"
          pause
          return 0
        fi
        uuid="$(echo "$inbound" | jq -r '.users[0].uuid // empty')"
        pass="$(echo "$inbound" | jq -r '.users[0].password // empty')"
        param_echo "UUID" "$uuid"
        param_echo "Password" "$pass"
        install_append_inbound "$entry_key" "$inbound"
        ;;
    esac
  done

  updated_json="$_INSTALL_JSON"
  added_node_keys=("${_INSTALL_ADDED_KEYS[@]}")
  updated_json="$(route_rebuild "$updated_json")"
  # 构造候选 meta：把所有 reality 公钥和 Hysteria2 跳跃范围写进去，与 config 一起原子提交
  local candidate_meta i
  candidate_meta="$(meta_load 2>/dev/null)" || candidate_meta='{}'
  [ -n "$candidate_meta" ] || candidate_meta='{}'
  for i in "${!reality_meta_tags[@]}"; do
    candidate_meta="$(echo "$candidate_meta" | jq \
      --arg t "${reality_meta_tags[$i]}" --arg pk "${reality_meta_pubs[$i]}" \
      '.[$t] = ((.[$t] // {}) + {public_key:$pk, private_key_auto_generated:true})')" || {
      err "Reality 节点信息保存失败。"
      pause
      return 1
    }
  done
  for i in "${!hy2_meta_tags[@]}"; do
    if [ -n "${hy2_meta_ranges[$i]}" ]; then
      hy2_parse_hop_range "${hy2_meta_ranges[$i]}" || {
        err "端口跳跃范围格式无效。"
        pause
        return 1
      }
      candidate_meta="$(hy2_hop_range_set_in_meta "$candidate_meta" "${hy2_meta_tags[$i]}" "$_HOP_START" "$_HOP_END")" || {
        err "端口跳跃信息保存失败。"
        pause
        return 1
      }
    else
      candidate_meta="$(hy2_hop_range_del_from_meta "$candidate_meta" "${hy2_meta_tags[$i]}")" || {
        err "端口跳跃信息保存失败。"
        pause
        return 1
      }
    fi
  done
  local _install_ok=0
  if user_db_exists; then
    local db_json node_key
    sync_user_usage_counters || true
    db_json="$(user_db_load)"
    for node_key in "${added_node_keys[@]}"; do
      db_json="$(user_db_on_node_added "$db_json" "$node_key")"
    done
    _proto_apply_with_db() { _USER_KEEP_LATEST_DB=1 _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_apply_changes "$1" "$2" "$3"; }
    if run_with_spinner "正在应用节点配置..." _proto_apply_with_db "$db_json" "$updated_json" "$candidate_meta"; then
      _install_ok=1
    else
      warn "节点安装失败。"
    fi
  else
    _proto_apply_plain() { _CONFIG_APPLY_QUIET_OK=1 config_and_meta_apply "$1" "$2"; }
    if run_with_spinner "正在应用节点配置..." _proto_apply_plain "$updated_json" "$candidate_meta"; then
      _install_ok=1
    else
      warn "节点安装失败。"
    fi
  fi
  if [ "$_install_ok" -eq 1 ]; then
    ok "节点已安装。"
    # Hysteria2 端口跳跃同步：配置已成功应用后才动防火墙
    local _hy2_i _hy2_tag _hy2_new _hy2_old _hy2_port _hy2_meta_now
    for _hy2_i in "${!hy2_meta_tags[@]}"; do
      _hy2_tag="${hy2_meta_tags[$_hy2_i]}"
      _hy2_new="${hy2_meta_ranges[$_hy2_i]}"
      _hy2_old="${hy2_old_ranges[$_hy2_i]}"
      _hy2_port="$(entry_key_to_port "$_hy2_tag")"
      if [ -n "$_hy2_new" ]; then
        hy2_parse_hop_range "$_hy2_new" || continue
        if hy2_hop_apply "$_HOP_START" "$_HOP_END" "$_hy2_port"; then
          if hy2_hop_rule_verified "$_HOP_START" "$_HOP_END" "$_hy2_port"; then
            ok "端口跳跃已启用：UDP ${_HOP_START}-${_HOP_END} -> ${_hy2_port}（${_hy2_tag}）。"
          else
            warn "端口跳跃可能未生效，请检查防火墙后重试。"; tech_detail "防火墙中未找到 UDP ${_HOP_START}-${_HOP_END} -> ${_hy2_port} 的规则"
          fi
        else
          warn "${_hy2_tag} 节点已安装，但端口跳跃开启失败。"; tech_detail "可手动设置 iptables 重定向后重新安装"
          _hy2_meta_now="$(meta_load 2>/dev/null)" || _hy2_meta_now='{}'
          _hy2_meta_now="$(hy2_hop_range_del_from_meta "$_hy2_meta_now" "$_hy2_tag")" \
            && meta_save "$_hy2_meta_now" || { warn "端口跳跃记录清理失败。"; tech_detail "$META_FILE"; }
          continue
        fi
        # 换范围：旧范围没有其它节点用就删掉
        if [ -n "$_hy2_old" ] && [ "$_hy2_old" != "$_hy2_new" ]; then
          hy2_parse_hop_range "$_hy2_old" || continue
          _hy2_meta_now="$(meta_load 2>/dev/null)" || _hy2_meta_now='{}'
          if ! hy2_hop_range_in_use_by_meta "$_hy2_meta_now" "$_HOP_START" "$_HOP_END" "$_hy2_tag"; then
            hy2_hop_remove "$_HOP_START" "$_HOP_END" "$_hy2_port"
          fi
        fi
      else
        # 本次关闭跳跃：旧范围没有其它节点用就删掉
        if [ -n "$_hy2_old" ]; then
          hy2_parse_hop_range "$_hy2_old" || continue
          _hy2_meta_now="$(meta_load 2>/dev/null)" || _hy2_meta_now='{}'
          if ! hy2_hop_range_in_use_by_meta "$_hy2_meta_now" "$_HOP_START" "$_HOP_END" "$_hy2_tag"; then
            hy2_hop_remove "$_HOP_START" "$_HOP_END" "$_hy2_port"
          fi
        fi
      fi
    done
    # 同步开机自恢复服务：还有跳跃范围就确保装好，一个不剩就拆掉。
    if [ ${#hy2_meta_tags[@]} -gt 0 ]; then
      hy2_hop_restore_sync || warn "端口跳跃开机恢复设置失败，重启服务器后可能失效。"
    fi

    # 装完即用：展示本次新增节点的链接（默认不刷二维码，按 m 进入独立二维码页）
    local _fresh_json _fresh_meta
    _fresh_json="$(config_load 2>/dev/null || echo "$updated_json")"
    _fresh_meta="$(meta_load 2>/dev/null || echo "$candidate_meta")"
    export_nodes_after_install "$_fresh_json" "$_fresh_meta" "${added_node_keys[@]}" || true
    return 0
  fi
  pause
  return 0
}

# ---------- 协议卸载菜单 ----------

protocol_remove_menu() {
  local json="$1"
  local lines=() choice_arr updated_json="$json" c entry_key related sel _rtype
  # 卸载前快照 Hysteria2 跳跃范围（meta 中），成功后按此清理防火墙规则
  local _remove_meta
  _remove_meta="$(meta_load 2>/dev/null)" || _remove_meta='{}'
  [ -n "$_remove_meta" ] || _remove_meta='{}'
  local -a _removed_hy2_keys=()
  mapfile -t lines < <(protocol_entry_table "$json")
  if [ ${#lines[@]} -eq 0 ]; then
    warn "当前没有可卸载的节点。"
    pause
    return 0
  fi
  echo -e "\n  ${R}已安装节点（多个用 + 连接，如 1+2）${NC}"
  local i=1
  for line in "${lines[@]}"; do
    IFS=$'\x01' read -r entry_key type port <<< "$line"
    echo -e "  ${C}${i}.${NC} ${UI_TXT}${entry_key}${NC}"
    i=$((i+1))
  done
  echo ""
  read -r -p "  请输入要卸载的编号（回车返回）: " sel
  [ -n "${sel:-}" ] || return 0
  mapfile -t choice_arr < <(parse_plus_selections "${sel:-}")
  [ ${#choice_arr[@]} -eq 0 ] && { warn "未选择任何节点。"; pause; return 0; }

  for c in "${choice_arr[@]}"; do
    if ! [[ "$c" =~ ^[0-9]+$ ]] || [ "$c" -lt 1 ] || [ "$c" -gt "${#lines[@]}" ]; then
      warn "输入无效：$c"
      pause
      return 0
    fi
  done

  local _cert_files_to_clean=()
  for c in "${choice_arr[@]}"; do
    IFS=$'\x01' read -r entry_key _rtype _ <<< "${lines[$((c-1))]}"
    if [ "$_rtype" = "hysteria2" ]; then _removed_hy2_keys+=("$entry_key"); fi
    related="$(relay_list_table "$updated_json" | awk -F '\x01' -v ek="$entry_key" '{u=$2; sub(/@.*/, "", u)} $1 == ek {print u}' | awk 'NF' | sort -u)" || {
      err "读取关联中转失败，已中止卸载。"
      pause
      return 1
    }
    if [ -n "$related" ]; then
      warn "卸载 ${entry_key} 将同时删除以下关联中转："
      echo "$related" | sed 's/^/  - /'
    fi
    updated_json="$(remove_relays_for_entry_key "$updated_json" "$entry_key")" || {
      err "删除关联中转失败，未写入配置。"
      pause
      return 1
    }
    local _crt _key
    _crt="$(echo "$updated_json" | jq -r --arg ek "$entry_key" '.inbounds[]? | select((.tag // "") == $ek) | .tls.certificate_path // empty' | head -n1)"
    _key="$(echo "$updated_json" | jq -r --arg ek "$entry_key" '.inbounds[]? | select((.tag // "") == $ek) | .tls.key_path // empty' | head -n1)"
    [ -n "$_crt" ] && [[ "$_crt" == /etc/sing-box/* ]] && _cert_files_to_clean+=("$_crt")
    [ -n "$_key" ] && [[ "$_key" == /etc/sing-box/* ]] && _cert_files_to_clean+=("$_key")
    updated_json="$(remove_inbound_by_entry_key "$updated_json" "$entry_key")" || {
      err "删除节点失败，未写入配置。"
      pause
      return 1
    }
  done

  updated_json="$(route_rebuild "$updated_json")" || {
    err "路由更新失败，未写入配置。"
    pause
    return 1
  }
  local _apply_ok=0
  if user_db_exists; then
    local db_json
    sync_user_usage_counters || true
    db_json="$(user_db_load)"
    _proto_rm_with_db() { _USER_KEEP_LATEST_DB=1 _USER_MANAGER_APPLY_QUIET_OK=1 user_manager_apply_changes "$1" "$2"; }
    if run_with_spinner "正在卸载节点并应用配置..." _proto_rm_with_db "$db_json" "$updated_json"; then
      _apply_ok=1
    else
      warn "节点卸载失败。"
    fi
  else
    _proto_rm_plain() { _CONFIG_APPLY_QUIET_OK=1 config_apply "$1"; }
    if run_with_spinner "正在卸载节点并应用配置..." _proto_rm_plain "$updated_json"; then
      _apply_ok=1
    else
      warn "节点卸载失败。"
    fi
  fi
  if [ "$_apply_ok" -eq 1 ] && [ ${#_cert_files_to_clean[@]} -gt 0 ]; then
    for _f in "${_cert_files_to_clean[@]}"; do
      rm -f "$_f" >/dev/null 2>&1 || true
    done
  fi
  # 卸载成功的 hy2 节点：没有其它节点在用的跳跃范围就删规则、清记录
  if [ "$_apply_ok" -eq 1 ] && [ ${#_removed_hy2_keys[@]} -gt 0 ]; then
    local _hop_meta_new
    _hop_meta_new="$(hy2_hop_cleanup_removed "$_remove_meta" "${_removed_hy2_keys[@]}")"
    if [ "$_hop_meta_new" != "$_remove_meta" ]; then
      meta_save "$_hop_meta_new" || { warn "端口跳跃记录清理失败。"; tech_detail "$META_FILE"; }
    fi
    # 没有跳跃范围剩下时，顺带拆掉开机自恢复服务。
    hy2_hop_restore_sync || warn "端口跳跃开机恢复设置失败。"
  fi
  [ "$_apply_ok" -eq 1 ] && ok "节点已卸载。"
  pause
  return 0
}

# ---------- 协议管理主菜单 ----------

protocol_manager() {
  init_manager_env || { pause; return 0; }
  while true; do
    clear
    local json
    json="$(config_load)"
    print_rect_title "节点管理" 44
    local _proto_tmp
    _proto_tmp="$(mktemp)"
    if protocol_status_summary "$json" >"$_proto_tmp" && [ -s "$_proto_tmp" ]; then
      local c1 c2 c3 row_line row_w tbl_w=44
      local -a proto_rows=()
      while IFS=$'\t' read -r proto status ports; do
        if [ "$status" = "已安装" ]; then
          c1="$(pad_display_text "${W}${proto}${NC}" 18)"
          c2="$(pad_display_text "${G}● 已安装${NC}" 14)"
          c3="${C}${ports//|/, }${NC}"
        else
          c1="$(pad_display_text "${D}${proto}${NC}" 18)"
          c2="$(pad_display_text "${D}○ 未安装${NC}" 14)"
          c3="${D}—${NC}"
        fi
        row_line="$(printf '  %b%b%b' "$c1" "$c2" "$c3")"
        proto_rows+=("$row_line")
        row_w="$(text_display_width "$row_line")"
        row_w=$((row_w - 2))
        [ "$row_w" -gt "$tbl_w" ] && tbl_w="$row_w"
      done < "$_proto_tmp"
      c1="$(pad_display_text "${D}协议${NC}" 18)"
      c2="$(pad_display_text "${D}状态${NC}" 14)"
      printf '  %b%b%b\n' "$c1" "$c2" "${D}端口${NC}"
      ui_thin_hr "$tbl_w"
      for row_line in "${proto_rows[@]}"; do
        printf '%s\n' "$row_line"
      done
      ui_thin_hr "$tbl_w"
    else
      echo -e "  ${D}暂无节点${NC}"
    fi
    rm -f "$_proto_tmp" >/dev/null 2>&1 || true
    echo ""
    echo -e "  ${C}1.${NC} ${UI_TXT}安装节点${NC}"
    echo -e "  ${R}2.${NC} ${UI_TXT}卸载节点${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    read -r -p "  请选择操作（回车返回）: " act
    case "${act:-}" in
      1) protocol_install_menu "$json" || true ;;
      2) protocol_remove_menu "$json" || true ;;
      0|q|Q|"") return 0 ;;
      *) warn "无效输入：$act"; sleep 1 ;;
    esac
  done
}

# ---------- 其它工具入口 ----------

clear_config_json() {
  init_manager_env || { pause; return 0; }
  clear
  print_rect_title "重置全部节点配置" 48
  echo -e "  ${Y}注意：该操作将清空当前所有节点配置与分流状态。${NC}"
  echo ""
  ask_confirm_yes || return 0
  # 原子提交：config 重置 + meta 删 .warp/.relay 在同一把锁内一起做，避免分裂
  local empty_config empty_meta
  empty_config="$(config_min_template)"
  empty_meta="$(meta_load 2>/dev/null | jq 'del(.warp, .relay)' 2>/dev/null)"
  [ -n "$empty_meta" ] || empty_meta='{}'
  if config_and_meta_apply "$empty_config" "$empty_meta"; then
    ok "配置已清空，分流状态已重置。"
    # 清空配置会删掉所有 hy2 入站，顺带清理其跳跃规则，避免残留重定向
    local _clear_meta _clear_new_meta
    local -a _clear_keys=()
    _clear_meta="$(meta_load 2>/dev/null)" || _clear_meta='{}'
    mapfile -t _clear_keys < <(echo "$_clear_meta" | jq -r 'to_entries[] | select(.key | startswith("hy2-")) | select(.value.hop_start != null) | .key')
    if [ ${#_clear_keys[@]} -gt 0 ]; then
      _clear_new_meta="$(hy2_hop_cleanup_removed "$_clear_meta" "${_clear_keys[@]}")"
      if [ "$_clear_new_meta" != "$_clear_meta" ]; then
        meta_save "$_clear_new_meta" || { warn "端口跳跃记录清理失败。"; tech_detail "$META_FILE"; }
      fi
      # 所有 hy2 节点都清掉了，顺带拆掉开机自恢复服务。
      hy2_hop_restore_sync || warn "端口跳跃开机恢复设置失败。"
    fi
  else
    err "配置或分流状态清空失败。"
  fi
  pause
}

view_realtime_log() {
  clear
  print_rect_title "查看实时日志" 48
  if [ ! -f "$SCRIPT_LOG_FILE" ]; then
    warn "当前暂无日志文件：$SCRIPT_LOG_FILE"
    pause
    return 0
  fi

  echo -e "  ${Y}正在显示最近 10 行日志，并进入实时跟踪；按 Ctrl+C 返回菜单。${NC}"

  local old_trap
  old_trap="$(trap -p INT || true)"

  trap 'echo ""; trap - INT; return 0' INT
  tail -n 10 -f "$SCRIPT_LOG_FILE"
  trap - INT

  if [ -n "$old_trap" ]; then
    eval "$old_trap"
  fi

  echo ""
  return 0
}

view_config_formatted() {
  init_manager_env || { pause; return 0; }
  clear
  print_rect_title "当前配置文件" 48
  sing-box format -c "$CONFIG_FILE" || err "配置文件读取失败。"
  echo ""
  pause
  # 清空当前屏与历史滚动缓冲区，避免长配置返回后残留在终端上方
  printf '\033[2J\033[3J\033[H'
}

singbox_status_summary() {
  local _status _version _state _upstream _suffix
  case "$INIT_SYSTEM" in
    systemd)
      _state="$(systemctl is-active sing-box 2>/dev/null || true)"
      case "$_state" in
        active) _status="${G}● 运行中${NC}" ;;
        failed) _status="${Y}● 异常${NC}" ;;
        activating) _status="${Y}● 启动中${NC}" ;;
        *) _status="${R}○ 已停止${NC}" ;;
      esac
      ;;
    openrc)
      _state="$(rc-service sing-box status 2>&1 || true)"
      case "$_state" in
        *crashed*) _status="${Y}● 异常${NC}" ;;
        *started*|*running*) _status="${G}● 运行中${NC}" ;;
        *stopped*) _status="${R}○ 已停止${NC}" ;;
        *)
          if singbox_service_active; then
            _status="${G}● 运行中${NC}"
          else
            _status="${R}○ 已停止${NC}"
          fi
          ;;
      esac
      ;;
    *)
      if singbox_service_active; then
        _status="${G}● 运行中${NC}"
      else
        _status="${R}○ 已停止${NC}"
      fi
      ;;
  esac
  _version=""
  if [ -x "$SINGBOX_BIN" ]; then
    _version="$("$SINGBOX_BIN" version 2>/dev/null | awk '/^sing-box version / {print $3; exit}')"
  fi
  [ -n "$_version" ] || _version="未安装"

  _suffix=""
  _upstream="$(get_cached_upstream_version 2>/dev/null || true)"
  if [ "$_version" != "未安装" ] && [ -n "$_upstream" ]; then
    if [ "$_version" != "$_upstream" ] && version_ge "$_upstream" "$_version"; then
      _suffix="  ${Y}↑ 有新版 v${_upstream}${NC}"
    fi
  fi

  if [ "$_version" = "未安装" ]; then
    ui_kv_line "运行状态" "${_status}  ${Y}(未安装 sing-box)${NC}"
  else
    ui_kv_line "运行状态" "${_status}  ${C}v${_version}${NC}${_suffix}"
  fi
}

# 主界面轻量概览：零网络请求，4 行等宽状态圆点对齐摘要（严格贴合 56 列顶栏）
singbox_dashboard_summary() {
  local _status _version="" _state
  case "$INIT_SYSTEM" in
    systemd)
      _state="$(systemctl is-active sing-box 2>/dev/null || true)"
      case "$_state" in
        active) _status="${G}● 运行中${NC}" ;;
        failed) _status="${Y}● 异常${NC}" ;;
        activating) _status="${Y}● 启动中${NC}" ;;
        *) _status="${R}○ 已停止${NC}" ;;
      esac
      ;;
    openrc)
      _state="$(rc-service sing-box status 2>&1 || true)"
      case "$_state" in
        *crashed*) _status="${Y}● 异常${NC}" ;;
        *started*|*running*) _status="${G}● 运行中${NC}" ;;
        *stopped*) _status="${R}○ 已停止${NC}" ;;
        *) singbox_service_active && _status="${G}● 运行中${NC}" || _status="${R}○ 已停止${NC}" ;;
      esac
      ;;
    *)
      singbox_service_active && _status="${G}● 运行中${NC}" || _status="${R}○ 已停止${NC}"
      ;;
  esac

  if [ -x "$SINGBOX_BIN" ]; then
    _version="$("$SINGBOX_BIN" version 2>/dev/null | awk '/^sing-box version / {print $3; exit}')"
  fi

  local node_cnt=0 relay_cnt=0 user_cnt=0 disabled_cnt=0 w_mode="off" w_cnt=0 tg_en="" tg_role=""
  if [ -s "$CONFIG_FILE" ] && [ -s "$USER_DB_FILE" ] && has_cmd jq; then
    read -r node_cnt relay_cnt user_cnt disabled_cnt < <(
      jq -s -r '
        [
          ((.[0].inbounds // []) | length),
          ([.[0].outbounds[]? | select((.tag // "") | startswith("to-"))] | length),
          ((.[1].users // {}) | length),
          ([.[1].users // {} | .[] | select(.enabled != true)] | length)
        ] | @tsv
      ' "$CONFIG_FILE" "$USER_DB_FILE" 2>/dev/null || printf '0\t0\t0\t0\n'
    )
  elif [ -s "$CONFIG_FILE" ] && has_cmd jq; then
    read -r node_cnt relay_cnt < <(
      jq -r '[
        ((.inbounds // []) | length),
        ([.outbounds[]? | select((.tag // "") | startswith("to-"))] | length)
      ] | @tsv' "$CONFIG_FILE" 2>/dev/null || printf '0\t0\n'
    )
  fi

  local ver_txt res_dot warp_val tg_val
  if [ -z "$_version" ]; then
    ver_txt="${Y}(未安装 sing-box)${NC}"
  else
    ver_txt="${D}v${_version}${NC}"
  fi

  if [ "${node_cnt:-0}" -gt 0 ]; then
    res_dot="${G}●${NC}"
  else
    res_dot="${D}○${NC}"
  fi

  warp_val="${D}○ 未启用${NC}"
  if [ -s "$META_FILE" ] && has_cmd jq; then
    read -r w_mode w_cnt < <(
      jq -r '[(.warp.mode // "off"), ((.warp.rules // []) | length | tostring)] | @tsv' "$META_FILE" 2>/dev/null || printf 'off\t0\n'
    )
    if [ "$w_mode" = "all" ]; then
      warp_val="${G}● 已启用${NC}  ${C}全局${NC}"
    elif [ "$w_mode" = "rules" ] && [ "${w_cnt:-0}" -gt 0 ]; then
      warp_val="${G}● 已启用${NC}  ${C}${w_cnt}条${NC}"
    fi
  fi

  tg_val="${D}○ 未启用${NC}"
  if [ -s "$TG_CONFIG_FILE" ] && has_cmd jq; then
    read -r tg_en tg_role < <(jq -r '[(.enabled // false | tostring), (.role // "")] | @tsv' "$TG_CONFIG_FILE" 2>/dev/null || printf 'false\t\n')
    local _tg_role_txt=""
    case "$tg_role" in
      center) _tg_role_txt="主控机" ;;
      agent)  _tg_role_txt="被控机" ;;
    esac
    if [ "$tg_en" = "true" ]; then
      tg_val="${G}● 已启用${NC}${_tg_role_txt:+  ${W}${_tg_role_txt}${NC}}"
    elif [ -n "$_tg_role_txt" ]; then
      tg_val="${Y}○ 已停用${NC}  ${D}${_tg_role_txt}${NC}"
    fi
  fi

  ui_kv_line "运行状态" "${_status}  ${ver_txt}" 10
  ui_kv_line "资源概览" "${res_dot} ${D}节点${NC}${C}${node_cnt:-0}${NC} ${D}·${NC} ${D}中转${NC}${B}${relay_cnt:-0}${NC} ${D}·${NC} ${D}用户${NC}${W}${user_cnt:-0}${NC}" 10
  ui_kv_line "WARP分流" "$warp_val" 10
  ui_kv_line "TG Bot" "$tg_val" 10
}

singbox_restart() {
  clear
  print_rect_title "重启 sing-box"
  if singbox_service_active && declare -F user_db_exists >/dev/null 2>&1 && user_db_exists; then
    run_with_spinner "重启前结算当前流量..." sync_user_usage_counters || true
  fi
  if _CONFIG_FORCE_RESTART=1 run_with_spinner "正在重启 sing-box 并检查状态..." reload_or_restart_singbox_safe; then
    ui_flash_ok "sing-box 已重启并运行正常。"
  else
    err "重启失败，请查看实时日志排查原因。"
    echo ""
    pause
  fi
}

singbox_start() {
  clear
  print_rect_title "启动 sing-box"
  local rc=0
  case "$INIT_SYSTEM" in
    systemd) run_with_spinner "正在启动 sing-box..." systemctl start sing-box || rc=1 ;;
    openrc)  run_with_spinner "正在启动 sing-box..." openrc_start_service sing-box || rc=1 ;;
    *) err "无法识别系统的服务管理方式，无法启动 sing-box。"; pause; return 1 ;;
  esac
  sleep 1
  if [ "$rc" -eq 0 ] && singbox_service_active; then
    ui_flash_ok "sing-box 已启动并运行正常。"
  else
    err "启动失败，请检查配置或查看日志。"
    echo ""
    pause
  fi
}

singbox_stop() {
  clear
  print_rect_title "停止 sing-box"
  if singbox_service_active && declare -F user_db_exists >/dev/null 2>&1 && user_db_exists; then
    run_with_spinner "停止前结算当前流量..." sync_user_usage_counters || true
  fi
  local ok_stop=0
  case "$INIT_SYSTEM" in
    systemd) run_with_spinner "正在停止 sing-box..." systemctl stop sing-box && ok_stop=1 || ok_stop=0 ;;
    openrc)  run_with_spinner "正在停止 sing-box..." openrc_stop_service sing-box && ok_stop=1 || ok_stop=0 ;;
    *) err "无法识别系统的服务管理方式，无法停止 sing-box。"; pause; return 1 ;;
  esac
  if [ "$ok_stop" -eq 1 ]; then
    ui_flash_ok "sing-box 已停止。"
  else
    err "sing-box 停止失败。"
    echo ""
    pause
  fi
}

# 精简只读诊断页（零网络请求、天然脱敏：不含链接/密码/UUID/IP/密钥/私钥）
show_system_diagnostics() {
  clear
  print_rect_title "运行诊断与反馈摘要" 52

  local core_ver="未安装" svc_state="已停止" cfg_state="未找到"
  local node_cnt=0 relay_cnt=0 user_cnt=0 disabled_cnt=0
  local sync_ok_at="暂无记录" sync_err="无" warp_state="未开启" tg_state="未启用"
  local cron_bg="未安装"

  if [ -x "$SINGBOX_BIN" ]; then
    core_ver="$("$SINGBOX_BIN" version 2>/dev/null | awk '/^sing-box version / {print $3; exit}')"
    [ -n "$core_ver" ] || core_ver="未知"
  fi
  if singbox_service_active 2>/dev/null; then
    svc_state="运行中"
  fi
  if [ -s "$CONFIG_FILE" ] && has_cmd sing-box; then
    if sing-box check -c "$CONFIG_FILE" >/dev/null 2>&1; then
      cfg_state="校验通过"
    else
      cfg_state="校验失败"
    fi
  elif [ -e "$CONFIG_FILE" ]; then
    cfg_state="文件异常或为空"
  fi
  if [ -s "$CONFIG_FILE" ] && has_cmd jq; then
    read -r node_cnt relay_cnt < <(
      jq -r '[((.inbounds // []) | length), ([.outbounds[]? | select((.tag // "") | startswith("to-"))] | length)] | @tsv' \
        "$CONFIG_FILE" 2>/dev/null || printf '0\t0\n'
    )
  fi
  if [ -s "$USER_DB_FILE" ] && has_cmd jq; then
    if jq -e '.enabled == true and (.users.admin != null)' "$USER_DB_FILE" >/dev/null 2>&1; then
      IFS=$'\x01' read -r user_cnt disabled_cnt sync_ok_at sync_err < <(
        jq -r '[
          ((.users // {}) | length | tostring),
          ([.users // {} | .[] | select(.enabled != true)] | length | tostring),
          (.meta.last_sync_ok_at // .meta.data_updated_at_text // "暂无记录"),
          (.meta.last_sync_error // "")
        ] | join("\u0001")' "$USER_DB_FILE" 2>/dev/null || printf '0\x010\x01暂无记录\x01\n'
      )
      [ -n "$sync_ok_at" ] || sync_ok_at="暂无记录"
      [ -n "$sync_err" ] || sync_err="无"
    else
      sync_err="用户数据库格式异常（$USER_DB_FILE）"
    fi
  fi
  if [ -s "$META_FILE" ] && has_cmd jq; then
    local w_mode w_cnt
    read -r w_mode w_cnt < <(
      jq -r '[(.warp.mode // "off"), ((.warp.rules // []) | length | tostring)] | @tsv' "$META_FILE" 2>/dev/null || printf 'off\t0\n'
    )
    if [ "$w_mode" = "all" ]; then
      warp_state="全部出口流量走 WARP"
    elif [ "$w_mode" = "rules" ] && [ "${w_cnt:-0}" -gt 0 ]; then
      warp_state="已配置（${w_cnt} 条规则）"
    fi
  fi
  if [ -s "$TG_CONFIG_FILE" ] && has_cmd jq; then
    local tg_en tg_role
    read -r tg_en tg_role < <(jq -r '[(.enabled // false | tostring), (.role // "")] | @tsv' "$TG_CONFIG_FILE" 2>/dev/null || printf 'false\t\n')
    [ "$tg_en" = "true" ] && tg_state="已启用（${tg_role:-未知}）"
  fi
  _cron_job_installed "$PERIODIC_SYNC_CRON_MARK" 2>/dev/null && cron_bg="已安装"

  ui_kv_line "脚本版本" "v${SCRIPT_VERSION}"
  ui_kv_line "sing-box" "${core_ver}"
  ui_kv_line "系统环境" "$(uname -s)/$(uname -m) | init=${INIT_SYSTEM:-unknown} | pkg=${PKG_MANAGER:-unknown}"
  ui_kv_line "服务状态" "${svc_state} | 配置检查: ${cfg_state}"
  ui_kv_line "后台任务" "${cron_bg}"
  ui_kv_line "最近同步" "${sync_ok_at}"
  ui_kv_line "同步异常" "${sync_err}"
  ui_kv_line "节点概况" "节点=${node_cnt} | 中转=${relay_cnt} | 用户=${user_cnt}（停用 ${disabled_cnt}）"
  ui_kv_line "扩展功能" "WARP=${warp_state} | Telegram=${tg_state}"
  echo ""
  pause
}

system_tools_menu() {
  while true; do
    clear
    print_rect_title "系统工具" 46
    ui_thin_hr 46
    singbox_status_summary
    cron_job_status_line "后台任务" "$PERIODIC_SYNC_CRON_MARK"
    ui_thin_hr 46
    echo ""
    local toggle_label
    if singbox_service_active; then
      toggle_label="停止 sing-box 服务"
    else
      toggle_label="启动 sing-box 服务"
    fi
    echo -e "  ${C}1.${NC} ${UI_TXT}重启 sing-box 服务${NC}"
    echo -e "  ${C}2.${NC} ${UI_TXT}${toggle_label}${NC}"
    echo -e "  ${C}3.${NC} ${UI_TXT}查看实时运行日志${NC}"
    echo -e "  ${C}4.${NC} ${UI_TXT}查看当前配置文件${NC}"
    echo -e "  ${C}5.${NC} ${UI_TXT}运行诊断与反馈摘要${NC}"
    echo -e "  ${R}6.${NC} ${UI_TXT}重置全部节点配置${NC}"
    echo -e "  ${D}0. 返回${NC}"
    echo ""
    local act
    read -r -p "  请选择操作（回车返回）: " act
    case "${act:-}" in
      1) singbox_restart ;;
      2)
        if singbox_service_active; then
          singbox_stop
        else
          singbox_start
        fi
        ;;
      3) view_realtime_log ;;
      4) view_config_formatted ;;
      5) show_system_diagnostics ;;
      6) clear_config_json ;;
      0|q|Q|"") return 0 ;;
      *) warn "无效输入：$act"; sleep 1 ;;
    esac
  done
}

# >>>>>>>>> END MODULE: 90_protocol_menu.sh <<<<<<<<<<<

# >>>>>>>>> BEGIN MODULE: 99_main.sh <<<<<<<<<<<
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

# >>>>>>>>> END MODULE: 99_main.sh <<<<<<<<<<<
