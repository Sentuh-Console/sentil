# Changelog

## 0.1.1 - 2026-12-30

Added
- Notification channels: `NOTIFY_CHANNEL=telegram,whatsapp,email`
  - WhatsApp via Fonnte gateway (`FONNTE_TOKEN`, `WHATSAPP_TARGET`)
  - Email via SMTP using curl (`SMTP_URL`, ...), full report attached; works on
    DigitalOcean through port 2525
- Report files (`-o`) are written with mode 600

Fixed
- Same TLS certificate listed twice (cert.pem + fullchain.pem): deduplicated by serial
- Apache warning shown when Apache is not installed (only config folder left)
- `.git`/backups flagged outside the served root (e.g. Laravel project root when
  nginx serves `public/`): now only checks the roots nginx/apache actually serve

## 0.1.0 - 2026-12-30

First release.

- `sentil scan` with 13 modules: system, updates, users, ssh, firewall, ports,
  containers, bruteforce, files, secrets, web, kernel, macos
- Run selected modules: `sentil scan ssh ports`
- `--quick`, `--quiet` (cron friendly), `-o` report file, `-p` allowed ports
- Config file `/etc/sentil/sentil.conf` (parsed, never executed)
- Telegram notification (`--notify`, `NOTIFY_ON=fail|warn|always`)
- Exit codes 0/1/2 for PASS/WARN/FAIL
- `install.sh` with optional daily cron job
- `sentil.ps1` for Windows / Windows Server
