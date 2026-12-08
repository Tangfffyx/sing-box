#!/usr/bin/env bash
# 订阅链接：随机码校正、订阅内容生成（不含 SOCKS、停用用户沿用旧内容、同名新号换码）
set -euo pipefail
[ "${BASH_VERSINFO[0]}" -ge 4 ] || { echo 'SKIP subscription fixtures (Bash 4+ in Linux CI)'; exit 0; }
cd "$(dirname "$0")/.."
for module in 00_base 01_utils 10_config 20_protocol 30_route 40_relay 50_v2ray_api 60_user_db 65_subscription 70_export; do source "lib/$module.sh"; done
set +E; trap - ERR
work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
SUB_DIR="$work/sub"; SUB_TOKENS_FILE="$SUB_DIR/tokens.json"; SUB_INDEX_FILE="$SUB_DIR/index.json"; SUB_SERVER_FILE="$SUB_DIR/server.json"
_CACHED_PUBLIC_IP="1.2.3.4"
meta_load() { echo '{}'; }
user_db_exists() { return 0; }
DB='{"users":{"admin":{"enabled":true},"hann":{"enabled":true,"uid":"u1"},"bob":{"enabled":true,"uid":"u2"}}}'
user_db_load() { printf '%s\n' "$DB"; }
CFG='{"inbounds":[
  {"type":"anytls","tag":"anytls-443","listen_port":443,"users":[{"name":"anytls-443","password":"pa"},{"name":"anytls-443@hann","password":"ph"},{"name":"anytls-443@bob","password":"pb"}],"tls":{"server_name":"www.bing.com"}},
  {"type":"mieru","tag":"mieru-80","listen_port":80,"transport":"TCP","users":[{"name":"mieru-80@hann","password":"mh"}]},
  {"type":"socks","tag":"socks-1080","listen_port":1080,"users":[{"username":"socks-1080","password":"ps"}]}
],"route":{"rules":[]},"outbounds":[]}'
config_load() { printf '%s\n' "$CFG"; }
body_of() { jq -r --arg u "$1" '[.tokens[] | select(.user == $u) | .body][0] // ""' "$SUB_INDEX_FILE" | openssl base64 -d -A; }
token_of() { jq -r --arg u "$1" '.[$u].token' "$SUB_TOKENS_FILE"; }

# 1. 每个用户一条 32 位随机码，重复校正不变
t1="$(sub_tokens_reconcile "$DB")"
for u in admin hann bob; do [[ "$(jq -r --arg u "$u" '.[$u].token' <<<"$t1")" =~ ^[A-Za-z0-9]{32}$ ]]; done
[ "$(jq -r '[.[].token] | unique | length' <<<"$t1")" = 3 ]
[ "$(sub_tokens_reconcile "$DB" | jq -Sc .)" = "$(jq -Sc . <<<"$t1")" ]

# 2. 订阅内容：只含本人节点，管理员不含 SOCKS 对接串，用户名含 @ 已编码
sub_refresh_index
admin_body="$(body_of admin)"
[ "$(printf '%s\n' "$admin_body" | wc -l | tr -d ' ')" = 1 ]
printf '%s' "$admin_body" | grep -q '^anytls://pa@1.2.3.4:443'
! printf '%s' "$admin_body" | grep -q 'socks5://'
hann_body="$(body_of hann)"
printf '%s\n' "$hann_body" | grep -q '^anytls://ph@1.2.3.4:443'
printf '%s\n' "$hann_body" | grep -q '^mierus://mieru-80%40hann:mh@1.2.3.4?'
! printf '%s\n' "$hann_body" | grep -q 'pb@'
[ "$(jq -r --arg t "$(token_of hann)" '.tokens[$t].user + "/" + .tokens[$t].uid' "$SUB_INDEX_FILE")" = "hann/u1" ]

# 3. 停用用户（节点已从配置移除）沿用上一份内容；启用但未分配节点则为空
old_bob="$(body_of bob)"
DB="$(jq -c '.users.bob.enabled = false' <<<"$DB")"
CFG="$(jq -c '.inbounds[0].users |= map(select(.name != "anytls-443@bob"))' <<<"$CFG")"
sub_refresh_index
[ "$(body_of bob)" = "$old_bob" ]
DB="$(jq -c '.users.bob.enabled = true' <<<"$DB")"
sub_refresh_index
[ -z "$(body_of bob)" ]

# 4. 重置：换新码，旧码作废
old_hann="$(token_of hann)"
sub_reset_token hann
new_hann="$(token_of hann)"
[ "$new_hann" != "$old_hann" ]
jq -e --arg o "$old_hann" '.tokens[$o] == null' "$SUB_INDEX_FILE" >/dev/null
jq -e --arg n "$new_hann" '.tokens[$n].user == "hann"' "$SUB_INDEX_FILE" >/dev/null

# 5. 删号后建同名新号（uid 变化）必须换码，旧链接不能看到新人的节点；删除的用户码作废
DB="$(jq -c '.users.hann.uid = "u9" | del(.users.bob)' <<<"$DB")"
sub_refresh_index
[ "$(token_of hann)" != "$new_hann" ]
jq -e --arg n "$new_hann" '.tokens[$n] == null' "$SUB_INDEX_FILE" >/dev/null
jq -e '.bob == null' "$SUB_TOKENS_FILE" >/dev/null

# 6. 端口：默认 25889；被节点占用时换空闲高位端口；定下后不变
system_port_owner() { return 1; }
sub_ensure_port
[ "$(sub_server_port)" = 25889 ]
rm -f "$SUB_SERVER_FILE"
CFG="$(jq -c '.inbounds += [{"type":"trojan","tag":"trojan-25889","listen_port":25889}]' <<<"$CFG")"
sub_ensure_port
p="$(sub_server_port)"; [ "$p" != 25889 ] && [ "$p" -ge 10000 ] && [ "$p" -le 50000 ]
sub_ensure_port; [ "$(sub_server_port)" = "$p" ]

echo 'PASS subscription tokens, per-user content, disabled keep, reset, uid change and port'
