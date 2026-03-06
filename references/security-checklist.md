# Security Checklist - Post-Deployment

## Immediate Actions (First 24 Hours)

- [ ] Test Telegram bot responds correctly
- [ ] Verify only your Telegram ID can DM the bot
- [ ] Check logs for any unauthorized access attempts: `journalctl -u openclaw-agent`
- [ ] Confirm fail2ban is running: `systemctl status fail2ban`
- [ ] Test SSH key login works (password should be disabled)

## Weekly Checks

- [ ] Review fail2ban logs: `journalctl -u fail2ban`
- [ ] Check disk usage: `df -h`
- [ ] Check memory usage: `systemctl status openclaw-agent`
- [ ] Review OpenClaw logs for errors: `journalctl -u openclaw-agent --since "7 days ago"`

## Monthly Tasks

- [ ] Update system packages: `apt update && apt upgrade`
- [ ] Review and rotate API keys if needed
- [ ] Check SSH authorized_keys for unknown entries
- [ ] Review iptables rules: `iptables -L -n`
- [ ] Backup configuration: `cp /home/openclaw-agent/.openclaw/openclaw.json ~/backup/`

## Alert Signs

Watch for these warning signs:
- Unexpected process restarts
- Large unexpected log volumes
- Failed authentication attempts
- Unusual network connections
- High CPU/memory usage

## Emergency Contacts

- OpenClaw Docs: https://docs.openclaw.ai
- OpenClaw Discord: https://discord.com/invite/clawd
- GitHub Issues: https://github.com/openclaw/openclaw/issues
