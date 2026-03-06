#!/usr/bin/env bash
# ============================================================================
# OpenClaw Telegram-Only VPS Deployment Script  v3
# Based on: 部署决策文档（受限权限版）+ 审查报告修复
# LLM Backend: MiniMax Coding Plan (Anthropic-compatible API)
# Target OS: Debian 12 / Ubuntu 22.04+
# Run as: root
# ============================================================================

set -euo pipefail

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'
CYAN='\033[0;36m'; BOLD='\033[1m'; NC='\033[0m'

info()    { echo -e "${CYAN}[INFO]${NC}  $*"; }
ok()      { echo -e "${GREEN}[ OK ]${NC}  $*"; }
warn()    { echo -e "${YELLOW}[WARN]${NC}  $*"; }
die()     { echo -e "${RED}[FAIL]${NC}  $*"; exit 1; }
section() { echo -e "\n${BOLD}━━━ $* ━━━${NC}"; }

[[ $EUID -ne 0 ]] && die "请以 root 身份运行: sudo bash deploy-openclaw.sh"

# ── SSH 锁死预检 ───────────────────────────────────────────────────────────
section "预检"
if [[ -z "${SSH_AUTH_SOCK:-}" ]] && [[ ! -f ~/.ssh/authorized_keys || ! -s ~/.ssh/authorized_keys ]]; then
    warn "未检测到 SSH key 登录痕迹"
    warn "本脚本会禁用 SSH 密码登录，如果你没有配置 SSH key，将被锁在外面！"
    read -rp "$(echo -e "${RED}确认你已配置 SSH key 并能用 key 登录？ [y/N]${NC} ")" SSH_OK
    [[ "$SSH_OK" != "y" && "$SSH_OK" != "Y" ]] && die "请先配置 SSH key 再运行此脚本"
fi

# ── 收集参数 ───────────────────────────────────────────────────────────────
section "0/8  收集部署参数"

read -rp "$(echo -e "${CYAN}Telegram Bot Token${NC} (from @BotFather): ")" TELEGRAM_BOT_TOKEN
[[ -z "$TELEGRAM_BOT_TOKEN" ]] && die "Telegram Bot Token 不能为空"

read -rp "$(echo -e "${CYAN}你的 Telegram 数字 User ID${NC} (纯数字): ")" TELEGRAM_USER_ID
[[ ! "$TELEGRAM_USER_ID" =~ ^[0-9]+$ ]] && die "Telegram User ID 必须是纯数字"

read -rp "$(echo -e "${CYAN}MiniMax API Key${NC} (from platform.minimaxi.com): ")" MINIMAX_API_KEY
[[ -z "$MINIMAX_API_KEY" ]] && die "MiniMax API Key 不能为空"

echo ""
info "选择 MiniMax API 区域:"
info "  1) 中国区 api.minimaxi.com (默认)"
info "  2) 国际区 api.minimax.io"
read -rp "$(echo -e "${CYAN}输入 1 或 2${NC} [1]: ")" REGION_CHOICE
REGION_CHOICE="${REGION_CHOICE:-1}"
if [[ "$REGION_CHOICE" == "2" ]]; then
    MINIMAX_BASE_URL="https://api.minimax.io/anthropic"
    MINIMAX_REGION="国际区"
else
    MINIMAX_BASE_URL="https://api.minimaxi.com/anthropic"
    MINIMAX_REGION="中国区"
fi

OC_USER="openclaw-agent"
OC_HOME="/home/${OC_USER}"
OC_DATA="${OC_HOME}/.openclaw"
OC_WORKSPACE="${OC_DATA}/workspace"
OC_CONFIG="${OC_DATA}/openclaw.json"
OC_TOKEN_FILE="${OC_DATA}/telegram.token"
OC_ENV="/etc/openclaw-agent.env"
OC_SERVICE="/etc/systemd/system/openclaw-agent.service"

echo ""
info "Telegram Bot Token : ${TELEGRAM_BOT_TOKEN:0:8}...******"
info "Telegram User ID   : ${TELEGRAM_USER_ID}"
info "MiniMax API Key    : ${MINIMAX_API_KEY:0:6}...******"
info "MiniMax API 区域    : ${MINIMAX_REGION} (${MINIMAX_BASE_URL})"
info "运行用户            : ${OC_USER}"
info "数据目录            : ${OC_DATA}"
echo ""
read -rp "$(echo -e "${YELLOW}确认参数正确？ [y/N]${NC} ")" CONFIRM
[[ "$CONFIRM" != "y" && "$CONFIRM" != "Y" ]] && die "已取消"


# ════════════════════════════════════════════════════════════════════════════
section "1/8  系统基础加固"
# ════════════════════════════════════════════════════════════════════════════

info "更新系统包..."
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get upgrade -y -qq

info "安装依赖..."
apt-get install -y -qq \
    curl wget git unzip jq ufw fail2ban ca-certificates \
    gnupg lsb-release apt-transport-https \
    openssl iptables iptables-persistent >/dev/null 2>&1
ok "系统依赖已安装 (含 iptables-persistent)"

# Node.js 20 LTS
if ! command -v node &>/dev/null || [[ "$(node -v | tr -d 'v' | cut -d. -f1)" -lt 18 ]]; then
    info "安装 Node.js 20 LTS..."
    curl -fsSL https://deb.nodesource.com/setup_20.x | bash - >/dev/null 2>&1
    apt-get install -y -qq nodejs >/dev/null 2>&1
fi
ok "Node.js $(node -v)"

# SSH 加固 (drop-in)
info "加固 SSH (drop-in)..."
mkdir -p /etc/ssh/sshd_config.d
cat > /etc/ssh/sshd_config.d/99-openclaw-hardening.conf <<'SSHEOF'
PasswordAuthentication no
PermitRootLogin prohibit-password
X11Forwarding no
SSHEOF
chmod 644 /etc/ssh/sshd_config.d/99-openclaw-hardening.conf
systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
ok "SSH: drop-in 99-openclaw-hardening.conf 已生效"

# UFW
info "配置 UFW..."
ufw --force reset >/dev/null 2>&1
ufw default deny incoming >/dev/null 2>&1
ufw default allow outgoing >/dev/null 2>&1
ufw allow ssh >/dev/null 2>&1
ufw --force enable >/dev/null 2>&1
ok "UFW: 仅 SSH 入站, 18789 不开放"

systemctl enable --now fail2ban >/dev/null 2>&1
ok "fail2ban 已启用"


# ════════════════════════════════════════════════════════════════════════════
section "2/8  创建专用系统用户"
# ════════════════════════════════════════════════════════════════════════════

if id "$OC_USER" &>/dev/null; then
    warn "用户 ${OC_USER} 已存在, 跳过创建"
else
    useradd -r -m -d "$OC_HOME" -s /usr/sbin/nologin "$OC_USER"
    ok "已创建: ${OC_USER} (nologin)"
fi

install -d -m 700 -o "$OC_USER" -g "$OC_USER" "$OC_DATA"
install -d -m 700 -o "$OC_USER" -g "$OC_USER" "$OC_WORKSPACE"
install -d -m 700 -o "$OC_USER" -g "$OC_USER" "${OC_HOME}/.config/openclaw"
install -d -m 700 -o "$OC_USER" -g "$OC_USER" "${OC_DATA}/extensions"
ok "目录结构已创建 (全部 700)"


# ════════════════════════════════════════════════════════════════════════════
section "3/8  安装 OpenClaw"
# ════════════════════════════════════════════════════════════════════════════

if command -v openclaw &>/dev/null; then
    ok "OpenClaw 已存在: $(openclaw --version 2>/dev/null || echo 'installed')"
    read -rp "$(echo -e "${YELLOW}重新安装？ [y/N]${NC} ")" REINSTALL
    if [[ "$REINSTALL" == "y" || "$REINSTALL" == "Y" ]]; then
        curl -fsSL https://openclaw.ai/install.sh | bash
    fi
else
    info "正在安装 OpenClaw..."
    curl -fsSL https://openclaw.ai/install.sh | bash
fi
command -v openclaw &>/dev/null || die "OpenClaw 安装失败"

OC_BIN="$(command -v openclaw)"
if [[ "$OC_BIN" == /root/* ]]; then
    die "OpenClaw 安装到了 ${OC_BIN}，服务用户无法访问。请确保安装到 /usr/local/bin/"
fi
ok "OpenClaw binary: ${OC_BIN} ($(stat -c '%a' "$OC_BIN"))"


# ════════════════════════════════════════════════════════════════════════════
section "4/8  生成 Gateway Token"
# ════════════════════════════════════════════════════════════════════════════

GATEWAY_TOKEN=$(openssl rand -hex 32)
ok "Gateway Token: ${GATEWAY_TOKEN:0:8}...******"


# ════════════════════════════════════════════════════════════════════════════
section "5/8  写入配置文件"
# ════════════════════════════════════════════════════════════════════════════

# 5a. 环境文件 (root 属主)
cat > "$OC_ENV" <<EOF
OPENCLAW_HOME=${OC_DATA}
OPENCLAW_CONFIG_PATH=${OC_CONFIG}
MINIMAX_API_KEY=${MINIMAX_API_KEY}
OPENCLAW_GATEWAY_TOKEN=${GATEWAY_TOKEN}
OPENCLAW_DISABLE_BONJOUR=1
NODE_ENV=production
EOF
chmod 600 "$OC_ENV"; chown root:root "$OC_ENV"
ok "${OC_ENV} (600 root:root)"

# 5b. Telegram token
echo -n "$TELEGRAM_BOT_TOKEN" > "$OC_TOKEN_FILE"
chmod 600 "$OC_TOKEN_FILE"; chown "$OC_USER":"$OC_USER" "$OC_TOKEN_FILE"
ok "${OC_TOKEN_FILE} (600 ${OC_USER})"

# 5c. openclaw.json
# MiniMax M2.5 使用 anthropic-messages API (ref: openclaw/openclaw#15275)
cat > "$OC_CONFIG" <<EOF
{
  "gateway": {
    "bind": "loopback",
    "port": 18789,
    "auth": {
      "mode": "token",
      "token": "\${OPENCLAW_GATEWAY_TOKEN}"
    }
  },
  "discovery": {
    "mdns": { "mode": "off" }
  },
  "channels": {
    "telegram": {
      "enabled": true,
      "tokenFile": "${OC_TOKEN_FILE}",
      "dmPolicy": "allowlist",
      "allowFrom": ["tg:${TELEGRAM_USER_ID}"],
      "configWrites": false,
      "groups": {
        "*": { "requireMention": true }
      }
    }
  },
  "commands": {
    "native": "auto",
    "text": true,
    "bash": false,
    "config": false,
    "debug": false,
    "restart": false
  },
  "plugins": {
    "enabled": false,
    "allow": [],
    "deny": [],
    "load": { "paths": [] },
    "slots": { "memory": "none" }
  },
  "agents": {
    "defaults": {
      "workspace": "${OC_WORKSPACE}"
    },
    "list": [
      {
        "id": "main",
        "workspace": "${OC_WORKSPACE}",
        "tools": {
          "allow": ["telegram"],
          "deny": [
            "read", "write", "edit", "apply_patch",
            "exec", "process", "browser", "canvas",
            "nodes", "cron", "gateway", "image"
          ]
        }
      }
    ]
  },
  "models": {
    "providers": {
      "minimax": {
        "baseUrl": "${MINIMAX_BASE_URL}",
        "apiKey": "\${MINIMAX_API_KEY}",
        "api": "anthropic-messages",
        "models": [
          {
            "id": "MiniMax-M2.5",
            "name": "MiniMax M2.5",
            "reasoning": true,
            "contextWindow": 204800,
            "maxTokens": 8192
          },
          {
            "id": "MiniMax-M2.5-highspeed",
            "name": "MiniMax M2.5 Highspeed",
            "reasoning": true,
            "contextWindow": 204800,
            "maxTokens": 8192
          },
          {
            "id": "MiniMax-M2.1",
            "name": "MiniMax M2.1",
            "reasoning": true,
            "contextWindow": 204800,
            "maxTokens": 8192
          }
        ]
      }
    },
    "default": "minimax/MiniMax-M2.5"
  }
}
EOF

chmod 600 "$OC_CONFIG"; chown "$OC_USER":"$OC_USER" "$OC_CONFIG"
jq empty "$OC_CONFIG" 2>/dev/null && ok "openclaw.json 语法校验通过" || die "openclaw.json JSON 错误!"


# ════════════════════════════════════════════════════════════════════════════
section "6/8  配置 systemd 服务"
# ════════════════════════════════════════════════════════════════════════════

cat > "$OC_SERVICE" <<EOF
[Unit]
Description=OpenClaw Gateway (restricted Telegram-only, MiniMax backend)
Documentation=https://docs.openclaw.ai
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=${OC_USER}
Group=${OC_USER}
EnvironmentFile=${OC_ENV}
WorkingDirectory=${OC_HOME}
ExecStart=${OC_BIN} gateway --bind loopback --port 18789
Restart=always
RestartSec=3
TimeoutStopSec=10

# Systemd hardening
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=read-only
ReadWritePaths=${OC_DATA}
RestrictSUIDSGID=true
LockPersonality=true
MemoryDenyWriteExecute=true

# Resource limits (cgroup)
CPUQuota=80%
MemoryMax=2G
MemoryHigh=1536M
TasksMax=100

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
ok "systemd unit 已创建"


# ════════════════════════════════════════════════════════════════════════════
section "7/8  出站网络过滤"
# ════════════════════════════════════════════════════════════════════════════

OC_UID=$(id -u "$OC_USER")

iptables -N OPENCLAW_EGRESS 2>/dev/null || iptables -F OPENCLAW_EGRESS

iptables -A OPENCLAW_EGRESS -o lo -j ACCEPT
iptables -A OPENCLAW_EGRESS -p udp --dport 53 -j ACCEPT
iptables -A OPENCLAW_EGRESS -p tcp --dport 53 -j ACCEPT
iptables -A OPENCLAW_EGRESS -p tcp --dport 443 -j ACCEPT
iptables -A OPENCLAW_EGRESS -m state --state ESTABLISHED,RELATED -j ACCEPT
iptables -A OPENCLAW_EGRESS -j LOG --log-prefix "OC_BLOCKED: " --log-level 4
iptables -A OPENCLAW_EGRESS -j DROP

iptables -D OUTPUT -m owner --uid-owner "$OC_UID" -j OPENCLAW_EGRESS 2>/dev/null || true
iptables -I OUTPUT 1 -m owner --uid-owner "$OC_UID" -j OPENCLAW_EGRESS

netfilter-persistent save >/dev/null 2>&1
systemctl enable --now netfilter-persistent >/dev/null 2>&1
ok "出站过滤: ${OC_USER} 仅 DNS + HTTPS (已持久化)"


# ════════════════════════════════════════════════════════════════════════════
section "8/8  启动服务 & 验收"
# ════════════════════════════════════════════════════════════════════════════

systemctl enable openclaw-agent.service >/dev/null 2>&1
systemctl start openclaw-agent.service
sleep 3

echo ""
section "验收检查"

PASS=0; TOTAL=0

check() {
    TOTAL=$((TOTAL + 1))
    if eval "$1" >/dev/null 2>&1; then
        ok "[$TOTAL] $2"; PASS=$((PASS + 1))
    else
        echo -e "${RED}[FAIL]${NC}  [$TOTAL] $2"
    fi
}

# 7.1 进程身份
check 'systemctl is-active openclaw-agent | grep -q "^active$"' \
    "服务: active (running)"
check '! pgrep -u root -f "openclaw.*gateway" >/dev/null 2>&1' \
    "进程用户: 非 root"

# 7.2 端口
check 'ss -ltnp | grep 18789 | grep -q "127.0.0.1"' \
    "Gateway 仅监听 127.0.0.1:18789"
check '! ss -ltnp | grep 18789 | grep -q "0.0.0.0"' \
    "未暴露到 0.0.0.0"
check 'ufw status | grep -q "Status: active"' \
    "UFW 已启用"
check '! ufw status | grep -q "18789.*ALLOW"' \
    "18789 未在 UFW 开放"

# 7.3 权限
check '[[ "$(stat -c %a "${OC_DATA}")" == "700" ]]' \
    ".openclaw 目录 = 700"
check '[[ "$(stat -c %a "${OC_CONFIG}")" == "600" ]]' \
    "openclaw.json = 600"
check '[[ "$(stat -c %a "${OC_TOKEN_FILE}")" == "600" ]]' \
    "telegram.token = 600"
check '[[ "$(stat -c %a "${OC_ENV}")" == "600" ]]' \
    "环境文件 = 600"
check '[[ "$(stat -c %U "${OC_ENV}")" == "root" ]]' \
    "环境文件属主 = root"

# 7.5 配置
check 'jq -e ".commands.bash == false" "${OC_CONFIG}"' \
    "bash 命令已禁用"
check 'jq -e ".commands.config == false" "${OC_CONFIG}"' \
    "config 命令已禁用"
check 'jq -e ".commands.restart == false" "${OC_CONFIG}"' \
    "restart 命令已禁用"
check 'jq -e ".channels.telegram.configWrites == false" "${OC_CONFIG}"' \
    "Telegram configWrites = false"
check 'jq -e ".channels.telegram.dmPolicy == \"allowlist\"" "${OC_CONFIG}"' \
    "dmPolicy = allowlist"
check 'jq -e ".plugins.enabled == false" "${OC_CONFIG}"' \
    "plugins.enabled = false"
check 'jq -e ".plugins.slots.memory == \"none\"" "${OC_CONFIG}"' \
    "memory plugin 已禁用"
check 'jq -e ".gateway.bind == \"loopback\"" "${OC_CONFIG}"' \
    "gateway.bind = loopback"
check 'jq -e ".agents.list[0].tools.deny | length > 10" "${OC_CONFIG}"' \
    "高危工具已 deny (12项)"

# MiniMax 配置验证
check 'jq -e ".models.providers.minimax.api == \"anthropic-messages\"" "${OC_CONFIG}"' \
    "MiniMax API 类型 = anthropic-messages"
check 'jq -e ".models.default == \"minimax/MiniMax-M2.5\"" "${OC_CONFIG}"' \
    "默认模型 = minimax/MiniMax-M2.5"

# 7.6 插件
check '[[ -z "$(find "${OC_DATA}/extensions" -maxdepth 2 -type f 2>/dev/null)" ]]' \
    "extensions 目录为空"

# SSH
check '[[ -f /etc/ssh/sshd_config.d/99-openclaw-hardening.conf ]]' \
    "SSH hardening drop-in 已存在"
check 'grep -q "^PasswordAuthentication no" /etc/ssh/sshd_config.d/99-openclaw-hardening.conf' \
    "SSH 密码登录已禁用 (drop-in)"

# 出站规则
check 'iptables -S OUTPUT | grep -q "owner.*uid-owner.*OPENCLAW_EGRESS"' \
    "iptables 出站过滤已挂载"
check 'systemctl is-enabled netfilter-persistent | grep -q "enabled"' \
    "netfilter-persistent 开机自启"

# ExecStart
check 'grep -q "\-\-bind loopback" "${OC_SERVICE}"' \
    "ExecStart 显式 --bind loopback"

echo ""
echo -e "${BOLD}━━━ 验收结果: ${PASS}/${TOTAL} 通过 ━━━${NC}"
if [[ $PASS -eq $TOTAL ]]; then
    echo -e "${GREEN}${BOLD}  全部通过!${NC}"
else
    echo -e "${YELLOW}${BOLD}  $((TOTAL - PASS)) 项未通过, 请检查 FAIL 项${NC}"
fi


# ── 摘要 ───────────────────────────────────────────────────────────────────
echo ""
section "部署完成"
cat <<'BANNER'

  ╭─────────────────────────────────────────────────────╮
  │            OpenClaw  Telegram-Only  VPS              │
  │          MiniMax Coding Plan  ·  Phase 1             │
  ╰─────────────────────────────────────────────────────╯

BANNER

cat <<EOF
  运行用户:     ${OC_USER}
  数据目录:     ${OC_DATA}
  Gateway:     127.0.0.1:18789 (loopback, CLI+配置双重绑定)
  Telegram:    allowlist → tg:${TELEGRAM_USER_ID}
  Model:       minimax/MiniMax-M2.5 (${MINIMAX_REGION})
  API:         anthropic-messages → ${MINIMAX_BASE_URL}
  Plugins:     已关闭 (enabled=false)
  高危工具:     全部 deny (12项)
  出站过滤:     仅 DNS + HTTPS (已持久化)
  SSH:         密码登录已禁用 (drop-in)

  ┌─ 常用命令 ──────────────────────────────────────────┐
  │  systemctl status openclaw-agent   # 查看状态        │
  │  journalctl -u openclaw-agent -f   # 实时日志        │
  │  systemctl restart openclaw-agent  # 重启            │
  │  systemctl stop openclaw-agent     # 停止            │
  └─────────────────────────────────────────────────────┘

  ┌─ 紧急回滚 ──────────────────────────────────────────┐
  │  1. systemctl stop openclaw-agent                   │
  │  2. systemctl disable openclaw-agent                │
  │  3. 轮换 Telegram Bot Token + MiniMax API Key       │
  │  4. 清理 iptables:                                  │
  │     OC_UID=\$(id -u openclaw-agent)                  │
  │     iptables -D OUTPUT -m owner \\                   │
  │       --uid-owner \$OC_UID -j OPENCLAW_EGRESS        │
  │     iptables -F OPENCLAW_EGRESS                     │
  │     iptables -X OPENCLAW_EGRESS                     │
  │     netfilter-persistent save                       │
  │  5. userdel -r openclaw-agent                       │
  │  6. SSH 回滚:                                       │
  │     rm /etc/ssh/sshd_config.d/99-openclaw-*.conf    │
  │     systemctl reload ssh                            │
  └─────────────────────────────────────────────────────┘

  现在打开 Telegram 给 Bot 发消息测试吧!

EOF
