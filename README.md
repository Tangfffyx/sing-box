# Sing-box 多用户管理脚本

基于 sing-box 的一键管理脚本，专为多用户场景设计，支持流量统计、套餐计费、节点中转与 Telegram 通知。

## 快速开始

```bash
wget -O sb.sh https://raw.githubusercontent.com/Tangfffyx/sing-box/main/sb.sh && bash sb.sh
```

**非 root 用户**：`sudo bash sb.sh`

安装完成后，输入 `s` 即可打开管理面板。

## 核心功能

- **9 种协议节点**：AnyTLS / Hysteria2 / Reality / Shadowsocks / TUIC / Trojan / SOCKS / VMess-WS / VLESS-WS
- **多用户计费**：流量套餐、自动停用超额/过期用户、按月重置、精确统计（v2ray_api）
- **节点中转**：全流量转发或按网站分流（AI / Google / Netflix / YouTube / TikTok / 自定义规则）
- **原生 WARP 分流**：内置 Cloudflare WireGuard 出站，无需第三方脚本
- **Telegram Bot**：远程查流量、到期提醒、多机汇总管理
- **一键对接**：中转机粘贴落地机 SOCKS5 对接串，2 步完成配置

## 系统要求

- **支持系统**：Ubuntu 20.04+ / Debian 11+ / Alpine 3.18+
- **内核版本**：sing-box 1.14.0+（脚本自动安装最新编译版）
- **必备工具**：自动安装 `curl`、`jq`、`openssl`

## 测试与验证

```bash
bash tests/check.sh
```

CI 在 Ubuntu / Alpine 运行回归测试，验证 9 种协议、用户计费、中转、WARP 分流及服务升级回滚。详见 [验证结果](docs/VALIDATION-6.1.9.md)。

## 卸载

菜单中的「卸载 sing-box」会停止服务并保留数据，方便后续恢复。

如需彻底清理：
```bash
rm -f /root/sb.sh /usr/local/bin/s
rm -rf /etc/sing-box /etc/sing-box-manager /var/log/sing-box
```

## 交流与反馈

Telegram 群组：https://t.me/sb_gogogo
