# Sing-box 多用户拼车管理脚本

轻量好用的 sing-box 一键管理面板，专为**多用户拼车**设计：支持按人分配独立节点、**精准计算流量**、超额/到期自动停用，到期可随时**续期与重置流量**。

**Telegram 交流群**：https://t.me/sb_gogogo

## 快速开始

```bash
curl -fsSL https://raw.githubusercontent.com/Tangfffyx/sing-box/main/sb.sh -o /tmp/sb.sh && bash /tmp/sb.sh
```

- 非 root 用户：`sudo bash /tmp/sb.sh`
- 全新 Alpine 系统请先执行：`apk add bash curl`
- 安装完成后，在终端输入 `s` 即可打开管理面板；卸载请直接在面板的「安装与卸载」中操作。
