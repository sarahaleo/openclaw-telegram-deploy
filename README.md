# OpenClaw Telegram-Only VPS 部署脚本

![Version](https://img.shields.io/badge/version-4.0-green)
![Ubuntu](https://img.shields.io/badge/Ubuntu-22.04-orange)
![Debian](https://img.shields.io/badge/Debian-12-blue)

一行命令在全新 VPS 上部署加固的、Telegram 仅限的 OpenClaw Agent。支持 MiniMax (Coding Plan) 和 DeepSeek 作为 LLM 后端。

## 功能特性

- **系统加固** — UFW 防火墙、SSH 密钥登录、fail2ban
- **专用用户** — openclaw-agent (nologin, 非 root)
- **安全模型** — 三阶段渐进式信任 (Phase 1-3)
- **LLM 后端** — MiniMax (默认) 或 DeepSeek
- **出站过滤** — 按用户 ID 限制，仅 DNS + HTTPS
- **systemd 沙箱** — 资源限制、安全加固
- **自动化验收** — 28 项自动检测

## 快速开始

```bash
# 1. 克隆仓库
git clone https://github.com/YOUR_USERNAME/openclaw-telegram-deploy.git
cd openclaw-telegram-deploy

# 2. 运行部署脚本 (需要 root 权限)
sudo bash deploy-openclaw.sh
```

脚本会交互式询问所有必要参数。

## 部署参数

| 参数 | 说明 |
|------|------|
| Telegram Bot Token | 从 @BotFather 获取 |
| Telegram User ID | 从 @userinfobot 获取 (纯数字) |
| LLM 后端 | 1) MiniMax (推荐) 2) DeepSeek |
| API Key | 从对应平台获取 |
| 权限级别 | 1) Phase 1 (纯消息) 2) Phase 2 (只读) 3) Phase 3 (有限写入) |

## 安全模型

| 阶段 | 允许的工具 | 描述 |
|------|-----------|------|
| Phase 1 | telegram | 纯聊天 — Telegram 消息 + LLM |
| Phase 2 | + read, web_search, web_fetch | 只读观测 — + 文件读取, 网页搜索 |
| Phase 3 | + write, edit, apply_patch | 有限写入 — + workspace 内文件写入/编辑 |

**注意**: exec / shell / cron / browser / plugins 始终禁用

## 部署后命令

```bash
# 查看状态
systemctl status openclaw-agent

# 实时日志
journalctl -u openclaw-agent -f

# 重启服务
systemctl restart openclaw-agent

# 停止服务
systemctl stop openclaw-agent
```

## 紧急回滚

```bash
# 1. 停止并禁用服务
systemctl stop openclaw-agent
systemctl disable openclaw-agent

# 2. 轮换 API Keys (安全考虑)

# 3. 清理 iptables 规则
OC_UID=$(id -u openclaw-agent)
iptables -D OUTPUT -m owner --uid-owner $OC_UID -j OPENCLAW_EGRESS
iptables -F OPENCLAW_EGRESS
iptables -X OPENCLAW_EGRESS
netfilter-persistent save

# 4. 删除用户
userdel -r openclaw-agent

# 5. 恢复 SSH 配置
rm /etc/ssh/sshd_config.d/99-openclaw-*.conf
systemctl reload ssh
```

## 验收测试 (28 项)

部署脚本自动执行以下检查:

- **进程身份**: 服务运行中, 非 root 用户
- **端口暴露**: Gateway 仅监听 127.0.0.1:18789
- **文件权限**: .openclaw 目录 700, 配置文件 600
- **配置验证**: bash/config/restart 命令已禁用
- **Telegram**: configWrites=false, dmPolicy=allowlist
- **LLM 配置**: API 类型、默认模型正确
- **工具限制**: exec/cron/gateway 已禁用
- **SSH 加固**: 密码登录已禁用
- **出站规则**: iptables 过滤已挂载
- **systemd**: MemoryDenyWriteExecute=false (V8 JIT)

## 环境要求

- Ubuntu 22.04 LTS 或 Debian 12 (全新安装)
- Root 访问权限
- **已配置 SSH 密钥** (脚本会禁用密码登录)

## 目录结构

```
openclaw-telegram-deploy/
├── deploy-openclaw.sh          # 主部署脚本
├── README.md                    # 中文说明
├── README-en.md                  # English README
├── references/
│   ├── config-example.json      # 配置示例
│   └── security-checklist.md    # 安全检查清单
└── LICENSE                      # MIT License
```

## License

MIT License - See [LICENSE](LICENSE) 文件
