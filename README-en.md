# OpenClaw Telegram-Only VPS Deployment Script

![Version](https://img.shields.io/badge/version-4.0-green)
![Ubuntu](https://img.shields.io/badge/Ubuntu-22.04-orange)
![Debian](https://img.shields.io/badge/Debian-12-blue)

One-command deploy a hardened, Telegram-only OpenClaw agent on a fresh VPS. Supports MiniMax (Coding Plan) and DeepSeek as LLM backends.

## Features

- **System Hardening** — UFW firewall, SSH key-only, fail2ban
- **Dedicated User** — openclaw-agent (nologin, non-root)
- **Security Model** — 3-phase progressive trust (Phase 1-3)
- **LLM Backend** — MiniMax (default) or DeepSeek
- **Egress Filtering** — Per-UID restriction, DNS + HTTPS only
- **systemd Sandbox** — Resource limits, security hardening
- **Automated Validation** — 28-point acceptance test

## Quick Start

```bash
# 1. Clone the repository
git clone https://github.com/YOUR_USERNAME/openclaw-telegram-deploy.git
cd openclaw-telegram-deploy

# 2. Run the deployment script (requires root)
sudo bash deploy-openclaw.sh
```

The script will interactively prompt for all required parameters.

## Deployment Parameters

| Parameter | Description |
|-----------|-------------|
| Telegram Bot Token | Get from @BotFather |
| Telegram User ID | Get from @userinfobot (numeric only) |
| LLM Backend | 1) MiniMax (recommended) 2) DeepSeek |
| API Key | From respective provider platform |
| Permission Phase | 1) Phase 1 (chat-only) 2) Phase 2 (read-only) 3) Phase 3 (limited write) |

## Security Model

| Phase | Tools Allowed | Description |
|-------|---------------|-------------|
| Phase 1 | telegram | Chat-only — Telegram messaging + LLM |
| Phase 2 | + read, web_search, web_fetch | Read-only — + file read, web search |
| Phase 3 | + write, edit, apply_patch | Limited write — + workspace file write/edit |

**Note**: exec / shell / cron / browser / plugins are always denied

## Post-Deploy Commands

```bash
# Check status
systemctl status openclaw-agent

# View live logs
journalctl -u openclaw-agent -f

# Restart service
systemctl restart openclaw-agent

# Stop service
systemctl stop openclaw-agent
```

## Emergency Rollback

```bash
# 1. Stop and disable service
systemctl stop openclaw-agent
systemctl disable openclaw-agent

# 2. Rotate API Keys (security best practice)

# 3. Clean up iptables rules
OC_UID=$(id -u openclaw-agent)
iptables -D OUTPUT -m owner --uid-owner $OC_UID -j OPENCLAW_EGRESS
iptables -F OPENCLAW_EGRESS
iptables -X OPENCLAW_EGRESS
netfilter-persistent save

# 4. Delete user
userdel -r openclaw-agent

# 5. Restore SSH config
rm /etc/ssh/sshd_config.d/99-openclaw-*.conf
systemctl reload ssh
```

## Acceptance Tests (28 Points)

The deployment script automatically runs these checks:

- **Process Identity**: Service running, non-root user
- **Port Exposure**: Gateway listens on 127.0.0.1:18789 only
- **File Permissions**: .openclaw dir 700, config files 600
- **Config Validation**: bash/config/restart commands disabled
- **Telegram**: configWrites=false, dmPolicy=allowlist
- **LLM Config**: API type, default model correct
- **Tool Restrictions**: exec/cron/gateway denied
- **SSH Hardening**: Password authentication disabled
- **Egress Rules**: iptables filter mounted
- **systemd**: MemoryDenyWriteExecute=false (V8 JIT)

## Requirements

- Ubuntu 22.04 LTS or Debian 12 (fresh install)
- Root access
- **SSH key already configured** (script will disable password login)

## Directory Structure

```
openclaw-telegram-deploy/
├── deploy-openclaw.sh          # Main deployment script
├── README.md                    # Chinese README
├── README-en.md                  # English README
├── references/
│   ├── config-example.json      # Sample configuration
│   └── security-checklist.md    # Post-deploy security checklist
└── LICENSE                      # MIT License
```

## License

MIT License - See [LICENSE](LICENSE) file
