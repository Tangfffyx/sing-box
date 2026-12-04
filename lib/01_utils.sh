#!/usr/bin/env bash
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
  local prompt="${1:-确认继续吗？[y/N]: }"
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
