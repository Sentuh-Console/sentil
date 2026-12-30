# Changelog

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
