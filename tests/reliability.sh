#!/usr/bin/env bash
# Safe fixtures: no real service, network, /etc writes or root requirement.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"
TEST_TMP="$(mktemp -d)"
trap 'rm -rf "$TEST_TMP"' EXIT
if [ "${BASH_VERSINFO[0]}" -ge 4 ]; then
  source lib/00_base.sh
else
  # macOS ships bash 3; pure-function fixtures do not need associative arrays.
  sed -n '/^JQ_DETECT_PROTOCOL=/,/^JQ_SHARED=/p' lib/00_base.sh > "$TEST_TMP/jq-defs.sh"
  source "$TEST_TMP/jq-defs.sh"
fi
source lib/01_utils.sh
source lib/10_config.sh
source lib/30_route.sh
source lib/50_v2ray_api.sh
source lib/60_user_db.sh
source lib/61_user_manager.sh
source lib/80_installer.sh
err() { printf '%s\n' "$*" >&2; }
warn() { printf '%s\n' "$*" >&2; }
ok() { :; }
assert_json() { printf '%s' "$1" | jq -e "$2" >/dev/null || { echo "FAIL: $2" >&2; return 1; }; }
run() { ( "$@" ); printf 'PASS %s\n' "$1"; }

test_routes() {
  meta_load() { echo '{}'; }
  relay_list_table() { :; }
  local config result again
  config='{"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"rules":[{"domain_suffix":["a.example"],"outbound":"direct"},{"domain_suffix":["b.example"],"outbound":"direct"},{"ip_cidr":["192.0.2.0/24"],"action":"reject"},{"port":25,"action":"reject"}]}}'
  result="$(route_rebuild "$config" '{}')"
  assert_json "$result" '.route.rules|length == 6'
  assert_json "$result" '.route.rules[0] == {"action":"sniff"}'
  assert_json "$result" '.route.rules[2].domain_suffix == ["b.example"]'
  again="$(route_rebuild "$result" '{}')"
  [ "$(echo "$again"|jq -Sc .)" = "$(echo "$result"|jq -Sc .)" ]
}

test_accounting() {
  local db snap
  db='{"users":{"alice":{"used_up_bytes":100,"last_live_up_bytes":100}}}'
  snap='{"process":"p1","start":10,"stats":[{"name":"user>>>node@alice>>>traffic>>>uplink","value":"120"}]}'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 120'
  snap='{"process":"p2","start":20,"stats":[{"name":"user>>>node@alice>>>traffic>>>uplink","value":"150"}]}'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 270'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 270'
  snap="$(echo "$snap"|jq '.start=30')"
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 420'
  snap="$(echo "$snap"|jq '.stats=[]')"
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 420'
  snap='{"process":"p2","start":30,"stats":[{"name":"user>>>node@alice>>>traffic>>>uplink","value":"170"}]}'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 440'
  # 缺失 value 字段（sing-box 对 0 流量省略 value）不报错且按 0 处理
  snap='{"process":"p2","start":30,"stats":[{"name":"user>>>node@alice>>>traffic>>>uplink"},{"name":"user>>>node@alice>>>traffic>>>downlink","value":"50"}]}'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_down_bytes == 50'
  # Removing a node must not subtract the aggregate baseline from surviving nodes.
  db='{"meta":{"usage":{"process":"p1","start":10,"counters":{"a@alice":{"uplink":100},"b@alice":{"uplink":100}}}},"users":{"alice":{"used_up_bytes":200}}}'
  snap='{"process":"p1","start":10,"stats":[{"name":"user>>>b@alice>>>traffic>>>uplink","value":"150"}]}'
  db="$(account_usage_snapshot "$db" "$snap")"
  assert_json "$db" '.users.alice.used_up_bytes == 250'
}

test_user_edits() {
  local before after current result
  before='{"users":{"alice":{"enabled":true,"quota_gb":10,"expire_at":"0","used_up_bytes":0,"manual_added_bytes":0}}}'
  after="$(echo "$before"|jq '.users.alice.quota_gb=20')"
  current="$(echo "$before"|jq '.users.alice.used_up_bytes=123 | .users.alice.expire_at="2027-01-01" | .meta.usage.process="new"')"
  result="$(merge_user_edit "$current" "$before" "$after")"
  assert_json "$result" '.users.alice.quota_gb == 20 and .users.alice.used_up_bytes == 123 and .users.alice.expire_at == "2027-01-01" and .meta.usage.process == "new"'
  current="$(echo "$current"|jq '.users.alice.quota_gb=30')"
  if merge_user_edit "$current" "$before" "$after" >/dev/null 2>&1; then return 1; fi
  result="$(merge_user_edit "$current" "$before" "$before" reset alice)"
  assert_json "$result" '.users.alice.used_up_bytes == 0 and .users.alice.quota_gb == 30'
  after="$(echo "$before"|jq '.users.alice.manual_added_bytes=50')"
  current="$(echo "$current"|jq '.users.alice.manual_added_bytes=70')"
  result="$(merge_user_edit "$current" "$before" "$after" add alice)"
  assert_json "$result" '.users.alice.manual_added_bytes == 120'
  current="$(echo "$current"|jq 'del(.users.alice)')"
  if merge_user_edit "$current" "$before" "$after" >/dev/null 2>&1; then return 1; fi
}

test_billing_periods() {
  init_manager_env() { :; }; user_db_exists() { return 0; }; sync_user_usage_counters() { :; }
  config_load() { echo '{}'; }
  user_today_date() { echo "$fixture_today"; }
  user_db_load() { cat "$TEST_TMP/db.json"; }
  user_manager_apply_changes() { echo "$1" > "$TEST_TMP/db.json"; }
  local fixture_today result
  fixture_today=2026-09-16
  echo '{"users":{"alice":{"enabled":false,"disabled_reason":"quota_exceeded","quota_gb":10,"used_up_bytes":100,"reset_day":15,"last_reset_period":"2026-08","expire_at":"0"}}}' > "$TEST_TMP/db.json"
  _user_manager_reconcile_user_state_body
  assert_json "$(user_db_load)" '.users.alice.used_up_bytes == 0 and .users.alice.enabled and .users.alice.last_reset_period == "2026-09"'
  result="$(user_db_load|jq '.users.alice.used_up_bytes=50')"; echo "$result" > "$TEST_TMP/db.json"
  _user_manager_reconcile_user_state_body
  assert_json "$(user_db_load)" '.users.alice.used_up_bytes == 50'
  fixture_today=2027-01-02
  _user_manager_reconcile_user_state_body
  assert_json "$(user_db_load)" '.users.alice.last_reset_period == "2026-12"'
  # New users establish a period instead of losing already accrued usage.
  result="$(user_db_load|jq '.users.alice.last_reset_period="" | .users.alice.used_up_bytes=75')"; echo "$result" > "$TEST_TMP/db.json"
  _user_manager_reconcile_user_state_body
  assert_json "$(user_db_load)" '.users.alice.used_up_bytes == 75'
  fixture_today=2028-03-01
  result="$(user_db_load|jq '.users.alice.reset_day=32 | .users.alice.last_reset_period="2028-01" | .users.alice.disabled_reason="manual" | .users.alice.enabled=false')"; echo "$result" > "$TEST_TMP/db.json"
  _user_manager_reconcile_user_state_body
  assert_json "$(user_db_load)" '.users.alice.last_reset_period == "2028-02" and .users.alice.used_up_bytes == 0 and (.users.alice.enabled|not)'
}

test_lock_failure() {
  has_cmd() { return 1; }
  _CONFIG_LOCK_HELD=0
  if with_manager_lock touch "$TEST_TMP/unsafe" 2>/dev/null; then return 1; fi
  [ ! -e "$TEST_TMP/unsafe" ]
}

test_ready_and_restart() {
  INIT_SYSTEM=systemd
  CONFIG_FILE="$TEST_TMP/health.json"
  echo '{"experimental":{"v2ray_api":{"stats":{"enabled":true}}}}' > "$CONFIG_FILE"
  echo old > "$TEST_TMP/process"
  singbox_process_token() { cat "$TEST_TMP/process"; }
  singbox_service_active() { return 0; }
  query_v2ray_api_uptime() { echo 10; }
  check_config_or_print() { :; }
  sleep() { :; }
  systemctl() { [ "$1" = restart ] || return 1; echo new > "$TEST_TMP/process"; }
  reload_or_restart_singbox_safe
  # 验证常规配置变更优先走热重载（reload），且 _CONFIG_FORCE_RESTART=1 时强制走 restart
  echo same > "$TEST_TMP/process"
  local _sc_log="$TEST_TMP/sc.log"
  : > "$_sc_log"
  systemctl() { echo "$1" >> "$_sc_log"; [ "$1" = restart ] && echo restarted > "$TEST_TMP/process"; return 0; }
  query_v2ray_api_uptime() { echo 0; }
  reload_or_restart_singbox_safe
  grep -qx "reload" "$_sc_log"
  ! grep -qx "restart" "$_sc_log"
  : > "$_sc_log"
  _CONFIG_FORCE_RESTART=1 reload_or_restart_singbox_safe
  grep -qx "restart" "$_sc_log"
  ! grep -qx "reload" "$_sc_log"
  query_v2ray_api_uptime() { return 1; }
  if wait_singbox_ready old 2>/dev/null; then return 1; fi
}

test_install_transaction() {
  local dir="$TEST_TMP/install"
  mkdir -p "$dir"
  SINGBOX_INSTALL_DIR="$dir"
  SINGBOX_BIN="$dir/sing-box"
  SINGBOX_VERSION_STAMP="$dir/stamp"
  CONFIG_FILE="$dir/config.json"
  INIT_SYSTEM=systemd
  printf '#!/bin/sh\n# OLD\nexit 0\n' > "$SINGBOX_BIN"; chmod +x "$SINGBOX_BIN"
  printf '#!/bin/sh\n# NEW\nexit 0\n' > "$dir/candidate"; chmod +x "$dir/candidate"
  echo '{"old":true}' > "$CONFIG_FILE"
  echo v1.13.0 > "$SINGBOX_VERSION_STAMP"
  sync_user_usage_counters() { :; }
  prepare_script_runtime() { :; }
  systemctl() { :; }
  reload_or_restart_singbox_safe() { ! grep -q NEW "$SINGBOX_BIN"; }
  if install_candidate_singbox "$dir/candidate" v1.14.2 2>/dev/null; then return 1; fi
  grep -q OLD "$SINGBOX_BIN"
  [ "$(cat "$SINGBOX_VERSION_STAMP")" = v1.13.0 ]
  assert_json "$(cat "$CONFIG_FILE")" '.old == true'
  reload_or_restart_singbox_safe() { return 0; }
  printf '#!/bin/sh\n# NEW\nexit 0\n' > "$dir/candidate"; chmod +x "$dir/candidate"
  install_candidate_singbox "$dir/candidate" v1.14.2
  grep -q NEW "$SINGBOX_BIN"
  [ ! -e "${SINGBOX_BIN}.bak" ]
  [ "$(cat "$SINGBOX_VERSION_STAMP")" = v1.14.2 ]
  printf '#!/bin/sh\nexit 1\n' > "$dir/bad"; chmod +x "$dir/bad"
  if install_candidate_singbox "$dir/bad" v2 2>/dev/null; then return 1; fi
  grep -q NEW "$SINGBOX_BIN"
  [ "$(cat "$SINGBOX_VERSION_STAMP")" = v1.14.2 ]
}

test_linux_lock_and_process() {
  if [ "${BASH_VERSINFO[0]}" -lt 4 ] || ! command -v flock >/dev/null; then
    echo 'SKIP real flock/process fixtures (Linux CI runs these)'
    return 0
  fi
  SB_LOCK_FILE="$TEST_TMP/manager.lock"
  _CONFIG_LOCK_HELD=0
  echo 0 > "$TEST_TMP/count"
  increment() {
    local n
    n="$(cat "$TEST_TMP/count")"
    sleep 0.01
    echo "$((n + 1))" > "$TEST_TMP/count"
  }
  local i pids=() pid
  for ((i=0;i<12;i++)); do
    with_manager_lock increment &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do wait "$pid"; done
  [ "$(cat "$TEST_TMP/count")" = 12 ]
  INIT_SYSTEM=systemd
  systemctl() { echo "$$"; }
  local token
  token="$(singbox_process_token)"
  [[ "$token" == *":$$:"* ]]
  nested() { with_manager_lock increment; }
  with_manager_lock nested
  [ "$(cat "$TEST_TMP/count")" = 13 ]
}

test_openrc_restart() {
  INIT_SYSTEM=openrc
  CONFIG_FILE="$TEST_TMP/openrc-health.json"
  echo '{}' > "$CONFIG_FILE"
  echo old > "$TEST_TMP/openrc-process"
  singbox_process_token() { cat "$TEST_TMP/openrc-process"; }
  singbox_service_active() { return 0; }
  check_config_or_print() { :; }
  sleep() { :; }
  rc-service() { [ "$1" = sing-box ] && [ "$2" = restart ] || return 1; echo new > "$TEST_TMP/openrc-process"; }
  reload_or_restart_singbox_safe
}

test_corrupt_json_backup() {
  local dir="$TEST_TMP/corrupt"
  mkdir -p "$dir"
  CONFIG_FILE="$dir/config.json"
  META_FILE="$dir/meta.json"
  USER_DB_FILE="$dir/users.json"
  SB_LOCK_FILE="$dir/manager.lock"
  printf '{broken' > "$CONFIG_FILE"
  printf '{broken' > "$META_FILE"
  printf '{broken' > "$USER_DB_FILE"
  config_load >/dev/null 2>&1
  meta_load >/dev/null 2>&1
  user_db_load >/dev/null 2>&1
  [ "$(find "$dir" -maxdepth 1 -name 'config.json.corrupt.*' | wc -l)" -eq 1 ]
  [ "$(find "$dir" -maxdepth 1 -name 'meta.json.corrupt.*' | wc -l)" -eq 1 ]
  [ "$(find "$dir" -maxdepth 1 -name 'users.json.corrupt.*' | wc -l)" -eq 1 ]
  atomic_write_json_file "$META_FILE" '{"ok":true}' "test"
  assert_json "$(cat "$META_FILE")" '.ok == true'
  if atomic_write_json_file "$META_FILE" '{invalid' "test" 2>/dev/null; then return 1; fi
  assert_json "$(cat "$META_FILE")" '.ok == true'
}

test_ui_helpers_and_split_rules() {
  if [ "${BASH_VERSINFO[0]}" -ge 4 ]; then
    local out
    out="$(run_with_spinner "test task" echo "hello-spinner" 2>&1)"
    [ "$out" = "hello-spinner" ]
    if run_with_spinner "fail task" false >/dev/null 2>&1; then return 1; fi
    [ "$(ui_mini_bar 0 8)" = "░░░░░░░░" ]
    [ "$(ui_mini_bar 50 8)" = "████░░░░" ]
    [ "$(ui_mini_bar 120 8)" = "████████" ]
    [ "$(text_display_width "abc")" = "3" ]
    [ "$(text_display_width $'\033[1;32m正常\033[0m')" = "4" ]
  fi
  source "$ROOT/lib/35_split_rule_conflict.sh"
  [ "$(split_rule_normalize_file "openai")" = "geosite-openai.srs" ]
  [ "$(split_rule_normalize_file "geosite-google.srs")" = "geosite-google.srs" ]
  if split_rule_normalize_file "https://example.com/a.srs" >/dev/null 2>&1; then return 1; fi
  if split_rule_normalize_file "bad;name" >/dev/null 2>&1; then return 1; fi
}

test_v71_fixes() {
  # 1. HTTP Date 解析器（兼容 Alpine BusyBox，不依赖 GNU date -d）
  local parsed
  parsed="$(_http_date_to_ymd_and_epoch "Mon, 30 Nov 2026 09:10:11 GMT")"
  [ "$parsed" = "$(printf '2026-11-30 09:10:11\t1796029811')" ]

  # 2. 原生 WARP 配置投影：写入 endpoints 且与 route_rebuild 兼容
  source "$ROOT/lib/64_warp.sh"
  relay_list_table() { :; }
  local base rules acc projected rebuilt
  base='{"inbounds":[{"type":"socks","tag":"socks-1080","listen":"::","listen_port":1080,"users":[{"username":"socks-1080","password":"p"}]}],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"rules":[]}}'
  rules='[{"tag":"relay-geosite-google","file":"geosite-google.srs","url":"https://example.com/geosite-google.srs"}]'
  acc='{"private_key":"priv==","peer_public_key":"pub==","address":["172.16.0.2/32","2606:4700::2/128"],"reserved":[1,2,3],"endpoint_host":"engage.cloudflareclient.com","endpoint_port":2408}'
  projected="$(warp_config_project_json "$base" "$rules" true 0 "$acc")"
  assert_json "$projected" '.endpoints | length == 1 and .[0].type == "wireguard" and .[0].tag == "warp" and .[0].peers[0].reserved == [1,2,3] and .[0].peers[0].persistent_keepalive_interval == 25'
  assert_json "$projected" '([.outbounds[] | select(.tag == "warp")] | length) == 0'
  rebuilt="$(route_rebuild "$projected" '{"warp":{"mode":"rules","rules":[{"file":"geosite-google.srs"}]}}')"
  assert_json "$rebuilt" '[.route.rules[] | select(.outbound == "warp")] | length == 1'

  # WARP 全局模式（mode=all）：默认直连出口改为 warp，添加网站规则时自动切回 rules
  local projected_all rebuilt_all switched_warp
  projected_all="$(warp_config_project_json "$base" '[]' true 0 "$acc")"
  rebuilt_all="$(route_rebuild "$projected_all" '{"warp":{"mode":"all","rules":[]}}')"
  assert_json "$rebuilt_all" '[.route.rules[] | select(.outbound == "warp" and (.rule_set? == null))] | length == 1'
  assert_json "$rebuilt_all" '[.route.rules[] | select(.outbound == "direct")] | length == 0'
  switched_warp="$(warp_rule_add_meta_to_json '{"mode":"all","rules":[]}' "Google" "geosite-google.srs")"
  assert_json "$switched_warp" '.mode == "rules" and (.rules | length == 1)'

  # 3. IPv6 host 格式化 & 冷启动目标函数存在
  [ "$(format_host_for_uri "2001:db8::1")" = "[2001:db8::1]" ]
  [ "$(format_host_for_uri "1.2.3.4")" = "1.2.3.4" ]
  declare -F install_or_update_singbox >/dev/null
}

test_v72_fixes() {
  # 1. atomic_write_json_file 拒绝空字符串与非对象，绝不写 0 字节覆盖
  local dir="$TEST_TMP/v72"
  mkdir -p "$dir"
  local f="$dir/sample.json"
  echo '{"keep":true}' > "$f"
  if atomic_write_json_file "$f" "" "empty" 2>/dev/null; then return 1; fi
  if atomic_write_json_file "$f" '[]' "arr" 2>/dev/null; then return 1; fi
  assert_json "$(cat "$f")" '.keep == true'

  # 2. 已有用户库缺 admin 或为空时，ensure_user_manager_ready 绝不覆盖原文件
  USER_DB_FILE="$dir/users.json"
  CONFIG_FILE="$dir/config.json"
  echo '{"inbounds":[],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"rules":[]}}' > "$CONFIG_FILE"
  echo '{"enabled":true,"users":{"alice":{"enabled":true,"used_up_bytes":999}}}' > "$USER_DB_FILE"
  init_manager_env() { :; }
  if ensure_user_manager_ready 2>/dev/null; then return 1; fi
  assert_json "$(cat "$USER_DB_FILE")" '.users.alice.used_up_bytes == 999'

  # 已有 config.json 损坏时，config_ensure_exists 保留原字节不覆盖
  printf '{broken-cfg' > "$CONFIG_FILE"
  if config_ensure_exists 2>/dev/null; then return 1; fi
  [ "$(cat "$CONFIG_FILE")" = '{broken-cfg' ]

  # 3. URL 安全随机密码与 URL 解码 + 日期规范化自动补零
  local pw
  pw="$(random_url_safe_password 20)"
  [ "${#pw}" -eq 20 ]
  [[ "$pw" =~ ^[A-Za-z0-9]+$ ]]
  [ "$(url_decode 'a%2Fb%2Bc%3Dd%40e')" = 'a/b+c=d@e' ]
  [ "$(url_decode 'legacy/pass+123')" = 'legacy/pass+123' ]
  [ "$(normalize_ymd_date '2026-12-5')" = '2026-12-05' ]
  [ "$(normalize_ymd_date '2026/6/5')" = '2026-06-05' ]
  [ "$(normalize_ymd_date '2024-2-29')" = '2024-02-29' ]
  if normalize_ymd_date '2026-2-29' >/dev/null 2>&1; then return 1; fi
  if normalize_ymd_date '2026-13-1' >/dev/null 2>&1; then return 1; fi

  # 3.5 user_db_cleanup_missing_nodes 含非空 credentials 回归验证（修复 jq .key 索引数组报错）
  declare -F sort_node_keys_by_protocol >/dev/null || sort_node_keys_by_protocol() { cat; }
  local db_cred cfg_cred cleaned_cred
  cfg_cred='{"inbounds":[{"type":"anytls","tag":"anytls-443","listen_port":443,"users":[{"name":"anytls-443","password":"p"}]}],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"rules":[]}}'
  db_cred='{"enabled":true,"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[],"credentials":{"anytls-443":{"name":"anytls-443","password":"p"},"trojan-8443":{"name":"trojan-8443","password":"old"}}},"bob":{"enabled":true,"allow_all_nodes":false,"nodes":["anytls-443","trojan-8443"],"credentials":{"anytls-443@bob":{"name":"anytls-443@bob","password":"p2"},"trojan-8443@bob":{"name":"trojan-8443@bob","password":"old2"}}}}}'
  cleaned_cred="$(user_db_cleanup_missing_nodes "$db_cred" "$cfg_cred")"
  assert_json "$cleaned_cred" '(.users.admin.credentials | keys) == ["anytls-443"]'
  assert_json "$cleaned_cred" '(.users.bob.credentials | keys) == ["anytls-443@bob"] and .users.bob.nodes == ["anytls-443"]'

  # 3.6 user_db_reconcile_user_status 状态机（清零解封 / 尊重手动停用 / 双条件叠加 / 改严立即停用）
  local st_db st_out
  st_db='{"enabled":true,"users":{"alice":{"enabled":false,"disabled_reason":"quota_exceeded","quota_gb":10,"used_up_bytes":0,"used_down_bytes":0,"manual_added_bytes":0,"expire_at":"2099-01-01"}}}'
  st_out="$(user_db_reconcile_user_status "$st_db" alice "2026-12-04")"
  assert_json "$st_out" '.users.alice.enabled == true and .users.alice.disabled_reason == null'
  # 手动停用清零后仍保持手动停用
  st_db='{"enabled":true,"users":{"alice":{"enabled":false,"disabled_reason":"manual","quota_gb":10,"used_up_bytes":0,"used_down_bytes":0,"manual_added_bytes":0,"expire_at":"2099-01-01"}}}'
  st_out="$(user_db_reconcile_user_status "$st_db" alice "2026-12-04")"
  assert_json "$st_out" '.users.alice.enabled == false and .users.alice.disabled_reason == "manual"'
  # 同时已过期则清零流量后仍因 expired 保持停用
  st_db='{"enabled":true,"users":{"alice":{"enabled":false,"disabled_reason":"quota_exceeded","quota_gb":10,"used_up_bytes":0,"used_down_bytes":0,"manual_added_bytes":0,"expire_at":"2026-12-04"}}}'
  st_out="$(user_db_reconcile_user_status "$st_db" alice "2026-12-04")"
  assert_json "$st_out" '.users.alice.enabled == false and .users.alice.disabled_reason == "expired"'
  # 正常用户补正超额或调小套餐后立刻停用
  st_db='{"enabled":true,"users":{"alice":{"enabled":true,"disabled_reason":null,"quota_gb":1,"used_up_bytes":1073741824,"used_down_bytes":0,"manual_added_bytes":0,"expire_at":"0"}}}'
  st_out="$(user_db_reconcile_user_status "$st_db" alice "2026-12-04")"
  assert_json "$st_out" '.users.alice.enabled == false and .users.alice.disabled_reason == "quota_exceeded"'

  # 3.7 统一后台任务 24h 版本检测节流验证
  UPSTREAM_TAG_CACHE_FILE="$dir/upstream-cache.json"
  UPSTREAM_TAG_REFRESH_INTERVAL_SECS=86400
  local _fetch_log="$dir/fetch.log"
  : > "$_fetch_log"
  get_release_latest_tag() { echo hit >> "$_fetch_log"; echo "v1.14.9"; }
  refresh_upstream_tag_cache "v1.14.8"
  refresh_upstream_tag_cache_if_stale
  [ "$(wc -l < "$_fetch_log" | tr -d ' ')" -eq 0 ]
  jq -nc '{tag:"v1.14.0", fetched_at: 1000}' > "$UPSTREAM_TAG_CACHE_FILE"
  refresh_upstream_tag_cache_if_stale
  [ "$(wc -l < "$_fetch_log" | tr -d ' ')" -eq 1 ]
  assert_json "$(cat "$UPSTREAM_TAG_CACHE_FILE")" '.tag == "v1.14.9"'

  # 3.8 纯资料变更快速通道 & 系统快速 UUID 验证
  local fast_uuid
  fast_uuid="$(generate_uuid_fast)"
  [[ "$fast_uuid" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]]
  local rt_a rt_b rt_c rt_d
  rt_a='{"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[]},"bob":{"enabled":true,"allow_all_nodes":false,"nodes":["anytls-443"],"quota_gb":10,"expire_at":"2026-12-31"}}}'
  rt_b='{"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[]},"bob":{"enabled":true,"allow_all_nodes":false,"nodes":["anytls-443"],"quota_gb":50,"expire_at":"2027-12-31"},"empty_u":{"enabled":true,"allow_all_nodes":false,"nodes":[]}}}'
  rt_c='{"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[]},"bob":{"enabled":false,"allow_all_nodes":false,"nodes":["anytls-443"],"quota_gb":10,"expire_at":"2026-12-31"}}}'
  rt_d='{"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[]},"bob":{"enabled":true,"allow_all_nodes":false,"nodes":["anytls-443","hy2-443"],"quota_gb":10,"expire_at":"2026-12-31"}}}'
  user_db_runtime_projection_unchanged "$rt_a" "$rt_b"
  if user_db_runtime_projection_unchanged "$rt_a" "$rt_c"; then return 1; fi
  if user_db_runtime_projection_unchanged "$rt_a" "$rt_d"; then return 1; fi

  # 3.9 TG 探针接入串双向生成与解析验证
  source "$ROOT/lib/63_telegram_bot.sh"
  local juri
  juri="$(tg_build_join_uri "http://1.2.3.4:25888" "sec123")"
  [ "$juri" = "sb-tg://sec123@1.2.3.4:25888" ]
  tg_parse_join_uri "$juri"
  [ "$_TG_PARSED_URL" = "http://1.2.3.4:25888" ]
  [ "$_TG_PARSED_SECRET" = "sec123" ]
  tg_parse_join_uri "sb-tgs://key99@bot.example.com:443"
  [ "$_TG_PARSED_URL" = "https://bot.example.com:443" ]
  [ "$_TG_PARSED_SECRET" = "key99" ]

  # 3.10 落地标识支持中文，拒绝空格/保留字符/-to-
  source "$ROOT/lib/40_relay.sh"
  is_valid_landing_id "阿里香港1"
  is_valid_landing_id "sg01-hk_2.a"
  if is_valid_landing_id "bad space"; then return 1; fi
  if is_valid_landing_id "bad@name"; then return 1; fi
  if is_valid_landing_id "a-to-b"; then return 1; fi

  # 3.11 并发扣减流量不低于 0（H09）& 固定东八区不依赖 tzdata（C01）
  local add_cur add_bef add_aft add_merged
  add_cur='{"users":{"alice":{"used_up_bytes":100,"used_down_bytes":0,"manual_added_bytes":-80}}}'
  add_bef='{"users":{"alice":{"used_up_bytes":100,"used_down_bytes":0,"manual_added_bytes":0}}}'
  add_aft='{"users":{"alice":{"used_up_bytes":100,"used_down_bytes":0,"manual_added_bytes":-80}}}'
  add_merged="$(merge_user_edit "$add_cur" "$add_bef" "$add_aft" add alice)"
  assert_json "$add_merged" '(.users.alice.used_up_bytes + .users.alice.used_down_bytes + .users.alice.manual_added_bytes) == 0'
  [[ "$(user_today_date)" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]]

  # 4. SOCKS5 停用再恢复保留原密码（凭据持久化在 user_db）
  if [ "${BASH_VERSINFO[0]}" -ge 4 ]; then
    source "$ROOT/lib/20_protocol.sh"
    meta_load() { echo '{}'; }
    relay_list_table() { :; }
    local cfg db1 db2 cfg_on cfg_off cfg_back p1 p2
    cfg='{"inbounds":[{"type":"socks","tag":"socks-1080","listen":"::","listen_port":1080,"users":[{"username":"socks-1080","password":"AdminPass1"},{"username":"socks-1080@bob","password":"BobOriginal99"}]}],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"rules":[]}}'
    db1='{"enabled":true,"users":{"admin":{"enabled":true,"allow_all_nodes":true,"nodes":[]},"bob":{"enabled":true,"allow_all_nodes":true,"nodes":[]}}}'
    cfg_on="$(user_manager_apply_to_json "$cfg" "$db1" '{}')"
    db1="$(user_db_capture_credentials_from_config "$db1" "$cfg_on")"
    p1="$(printf '%s' "$cfg_on" | jq -r '.inbounds[0].users[] | select(.username=="socks-1080@bob") | .password')"
    [ "$p1" = "BobOriginal99" ]
    db2="$(printf '%s' "$db1" | jq '.users.bob.enabled=false')"
    cfg_off="$(user_manager_apply_to_json "$cfg_on" "$db2" '{}')"
    assert_json "$cfg_off" '[.inbounds[0].users[] | select(.username=="socks-1080@bob")] | length == 0'
    cfg_back="$(user_manager_apply_to_json "$cfg_off" "$db1" '{}')"
    p2="$(printf '%s' "$cfg_back" | jq -r '.inbounds[0].users[] | select(.username=="socks-1080@bob") | .password')"
    [ "$p2" = "BobOriginal99" ]

    # 5. auto_pick_free_port 按协议顺位选端口（TLS 443系 / SS2022 80系 / SOCKS 1080->80系）且不占回已有端口
    source "$ROOT/lib/90_protocol_menu.sh"
    system_port_owner() { return 1; }
    local picked cfg_ports
    picked="$(auto_pick_free_port "$cfg" socks 1080)"
    [ "$picked" = "8080" ]
    cfg_ports='{"inbounds":[{"type":"anytls","tag":"anytls-443","listen_port":443},{"type":"hysteria2","tag":"hy2-443","listen_port":443}],"outbounds":[],"route":{"rules":[]}}'
    [ "$(auto_pick_free_port "$cfg_ports" vless-reality 443)" = "8443" ]
    [ "$(auto_pick_free_port "$cfg_ports" tuic 443)" = "8443" ]
    [ "$(auto_pick_free_port "$cfg_ports" shadowsocks 80)" = "80" ]
    cfg_ports='{"inbounds":[{"type":"anytls","tag":"anytls-443","listen_port":443},{"type":"vless","tag":"reality-8443","listen_port":8443,"tls":{"reality":{"enabled":true}}},{"type":"shadowsocks","tag":"ss-80","listen_port":80}],"outbounds":[],"route":{"rules":[]}}'
    [ "$(auto_pick_free_port "$cfg_ports" trojan 443)" = "2053" ]
    [ "$(auto_pick_free_port "$cfg_ports" shadowsocks 80)" = "8080" ]
    # mieru 与 SS2022 共用 80 系：80 被 SS2022 占用时顺延到 8080
    [ "$(auto_pick_free_port "$cfg_ports" mieru 80)" = "8080" ]
    cfg_ports='{"inbounds":[{"type":"mieru","tag":"mieru-80","listen_port":80,"transport":"TCP"}],"outbounds":[],"route":{"rules":[]}}'
    [ "$(auto_pick_free_port "$cfg_ports" shadowsocks 80)" = "8080" ]
    [ "$(auto_pick_free_port "$cfg_ports" anytls 443)" = "443" ]

    # 5.5 INSTALLABLE_PROTOCOLS 隐藏 vmess-ws/vless-ws，SUPPORTED_PROTOCOLS 保留兼容
    [ "${#INSTALLABLE_PROTOCOLS[@]}" -eq 8 ]
    [ "${INSTALLABLE_PROTOCOLS[3]}" = "mieru" ]
    [ "$(entry_key_from_parts mieru 80)" = "mieru-80" ]
    [ "$(entry_key_to_protocol_label mieru-80)" = "mieru" ]
    ! printf '%s\n' "${INSTALLABLE_PROTOCOLS[@]}" | grep -Eq '^(vmess-ws|vless-ws)$'
    printf '%s\n' "${SUPPORTED_PROTOCOLS[@]}" | grep -qx 'vmess-ws'
    printf '%s\n' "${SUPPORTED_PROTOCOLS[@]}" | grep -qx 'vless-ws'

    # 6. 用户表窄屏/宽屏与分页渲染
    source "$ROOT/lib/62_user_menu.sh"
    local narrow_out wide_out
    narrow_out="$(COLUMNS=40 show_user_status_table "$db1" 1 20)"
    printf '%s\n' "$narrow_out" | grep -q '已用/上限'
    ! printf '%s\n' "$narrow_out" | grep -q '重置日'
    wide_out="$(COLUMNS=120 show_user_status_table "$db1" 1 20)"
    printf '%s\n' "$wide_out" | grep -q '重置日'
  fi
}

run test_routes
run test_accounting
run test_user_edits
run test_billing_periods
run test_lock_failure
run test_ready_and_restart
run test_install_transaction
run test_linux_lock_and_process
run test_openrc_restart
run test_corrupt_json_backup
run test_ui_helpers_and_split_rules
run test_v71_fixes
run test_v72_fixes
