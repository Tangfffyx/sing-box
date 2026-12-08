#!/usr/bin/env bash
set -euo pipefail
[ "${BASH_VERSINFO[0]}" -ge 4 ] || { echo 'SKIP export fixtures (Bash 4+ in Linux CI)'; exit 0; }
cd "$(dirname "$0")/.."
for module in 00_base 01_utils 10_config 20_protocol 30_route 40_relay 50_v2ray_api 65_subscription 70_export; do source "lib/$module.sh"; done
init_manager_env() { :; }; pause() { :; }; clear() { :; }
export_collect_context() { echo '{"ip":"127.0.0.1","ws_domain":"example.com","vm_domain":"example.com"}'; }
key=MDEyMzQ1Njc4OWFiY2RlZg==
config_load() {
  jq -nc --arg key "$key" '{inbounds:[{type:"shadowsocks",tag:"ss-443",listen_port:443,method:"2022-blake3-aes-128-gcm",password:$key,users:[{name:"ss-443",password:$key}]}],route:{rules:[]},outbounds:[]}'
}
result=$(export_configs)
link=$(printf '%s\n' "$result"|sed -n 's/.*ss:\/\/\([^@]*\)@.*/\1/p')
[ "$(printf '%s' "$link"|openssl base64 -d -A)" = "2022-blake3-aes-128-gcm:$key:$key" ]
! printf '%s\n' "$result" | grep -q 'Surge:'
echo 'PASS SS2022 equal server/user keys export both password components (no Surge)'

# Hysteria2 自签链接包含 insecure=1、端口跳跃走 mport，且保留字符按规范编码
hy2_link="$(build_v2rayn_hysteria2_link "127.0.0.1" "443" "ab/cd+ef" "www.bing.com" "gecko" "obfs123" "hy2-443" "42310-45545")"
printf '%s\n' "$hy2_link" | grep -q 'insecure=1'
printf '%s\n' "$hy2_link" | grep -q 'hysteria2://ab%2Fcd%2Bef@127.0.0.1:443/'
printf '%s\n' "$hy2_link" | grep -q 'mport=42310-45545'

# AnyTLS / Trojan / TUIC 通用链接规范检查
anytls_link="$(build_v2rayn_anytls_link "127.0.0.1" "443" "pass123" "www.bing.com" "anytls-443")"
printf '%s\n' "$anytls_link" | grep -q 'insecure=1'
! printf '%s\n' "$anytls_link" | grep -q 'alpn='
trojan_link="$(build_v2rayn_trojan_link "127.0.0.1" "443" "pass123" "www.bing.com" "trojan-443")"
! printf '%s\n' "$trojan_link" | grep -q 'alpn='
tuic_link="$(build_v2rayn_tuic_link "127.0.0.1" "443" "11111111-1111-1111-1111-111111111111" "pass123" "www.bing.com" "tuic-443")"
printf '%s\n' "$tuic_link" | grep -q 'udp_relay_mode=native'

# mieru：简单分享链接对含 @ 的用户名编码；Clash 走 TCP+UDP；QX 关 TFO、UDP 走 TCP
mieru_link="$(build_mierus_link "[2001:db8::1]" "80" "hann@mieru-80" "pass123" "hann@mieru-80")"
[ "$mieru_link" = 'mierus://hann%40mieru-80:pass123@[2001:db8::1]?profile=hann%40mieru-80&port=80&protocol=TCP' ]
_export_build_node_lines "mieru-80" "mieru" "80" "" "" "" "" "" "" "" "hann@mieru-80" "" "pass123" "" \
  "1.2.3.4" "1.2.3.4" "example.com" "example.com" '{}'
[ "$_EXP_LINK" = 'mierus://hann%40mieru-80:pass123@1.2.3.4?profile=hann%40mieru-80&port=80&protocol=TCP' ]
[ "$_EXP_CLASH" = '- {name: "hann@mieru-80", type: mieru, server: "1.2.3.4", port: 80, transport: TCP, udp: true, username: "hann@mieru-80", password: "pass123"}' ]
[ "$_EXP_QX" = 'mieru=1.2.3.4:80, username=hann@mieru-80, password=pass123, fast-open=false, udp-relay=true, udp-over-tcp=true, tag=hann@mieru-80' ]
[ "$(build_mieru_inbound 80 pw | jq -c '{type,tag,transport,users}')" = '{"type":"mieru","tag":"mieru-80","transport":"TCP","users":[{"name":"mieru-80","password":"pw"}]}' ]
[ "$(build_user_object_from_inbound '{"type":"mieru"}' 'hann@mieru-80' | jq -r 'keys|join(",")')" = "name,password" ]

# SOCKS5 对接串对含 / 的存量密码进行 URL 编码，且解码还原一致
socks_uri="$(build_socks_pairing_uri "127.0.0.1" "1080" "socks-1080" "p/w+1=2")"
printf '%s\n' "$socks_uri" | grep -q '^socks5://socks-1080:p%2Fw%2B1%3D2@127.0.0.1:1080$'
[ "$(url_decode 'p%2Fw%2B1%3D2')" = "p/w+1=2" ]

# 管理员传 admin 能正常导出（与首页一致），且缺失 Reality 公钥不输出 PUBLIC_KEY_MISSING
config_load() {
  jq -nc --arg key "$key" '{
    inbounds:[
      {type:"shadowsocks",tag:"ss-443",listen_port:443,method:"2022-blake3-aes-128-gcm",password:$key,users:[{name:"ss-443",password:$key}]},
      {type:"vless",tag:"reality-8443",listen_port:8443,users:[{name:"reality-8443",uuid:"11111111-1111-1111-1111-111111111111",flow:"xtls-rprx-vision"}],tls:{enabled:true,server_name:"www.microsoft.com",reality:{enabled:true,short_id:["abcd1234"]}}}
    ],
    route:{rules:[]},
    outbounds:[]
  }'
}
meta_load() { echo '{}'; }
user_db_exists() { return 1; }
admin_out="$(export_configs admin)"
printf '%s\n' "$admin_out" | grep -q 'ss://'
! printf '%s\n' "$admin_out" | grep -q 'PUBLIC_KEY_MISSING'
printf '%s\n' "$admin_out" | grep -q '缺少 Reality 公钥'

# mieru 的 transport 是字符串 "TCP"：导出页、装完节点页都不能因读取 WS 路径而报错
config_load() {
  jq -nc '{inbounds:[{type:"mieru",tag:"mieru-80",listen_port:80,transport:"TCP",users:[{name:"mieru-80",password:"pw"}]}],route:{rules:[]},outbounds:[]}'
}
mieru_out="$(export_configs admin 2>&1)"
printf '%s\n' "$mieru_out" | grep -q 'mierus://mieru-80:pw@127.0.0.1?profile=mieru-80&port=80&protocol=TCP'
! printf '%s\n' "$mieru_out" | grep -q 'Cannot index'
_CACHED_PUBLIC_IP=127.0.0.1
sub_url_for_user() { return 1; }
after_out="$(export_nodes_after_install "$(config_load)" '{}' mieru-80 2>&1 </dev/null)"
printf '%s\n' "$after_out" | grep -q 'mierus://mieru-80:pw@127.0.0.1'
echo 'PASS HY2 insecure=1, mieru export, SOCKS5 URI encoding, admin export & missing Reality pubkey guard'
