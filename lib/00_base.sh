#!/usr/bin/env bash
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
