# 🫵 Sentil

> Nyentil server lo sebelum dibobol.

**Sentil** adalah CLI audit keamanan server yang ringan, **read-only**, dan tanpa dependency.
Satu file POSIX shell yang jalan di Linux (Ubuntu, Debian, RHEL, Alpine, dll), macOS, dan BSD.
Untuk Windows / Windows Server tersedia `sentil.ps1`.

- 🔒 **Read-only**: tidak mengubah apa pun di server
- 🙈 **Tidak menampilkan secret**: hanya path dan permission, tidak pernah isi `.env`, key, atau password
- 📦 **Zero dependency**: cukup `sh`. Tidak perlu install Python, Go, atau Node
- 🤖 **Siap cron**: mode `--quiet`, exit code 0/1/2, notifikasi Telegram / WhatsApp / Email

## Install

Dari repo (disarankan untuk repo private):

```bash
git clone https://github.com/Sentuh-Console/sentil.git
cd sentil
sudo sh install.sh            # install CLI + config
sudo sh install.sh --cron     # + scan harian otomatis jam 07:17
sudo sh install.sh --cron-at=08:00   # scan harian di jam pilihan (waktu server)
```

Dari GitHub langsung (kalau repo public):

```bash
curl -fsSL https://raw.githubusercontent.com/Sentuh-Console/sentil/main/install.sh | sudo sh
```

Tanpa install, cukup copy satu file:

```bash
scp sentil user@server:~ && ssh user@server 'sudo sh ~/sentil scan'
```

## Pemakaian

```bash
sudo sentil scan                          # audit lengkap
sudo sentil scan ssh ports firewall       # modul tertentu saja
sudo sentil scan -p 22,80,443,6001        # port publik yang memang diizinkan
sudo sentil scan -o audit-$(hostname).txt # simpan laporan
sudo sentil scan --quick --quiet --notify # mode cron: hanya WARN/FAIL + kirim notifikasi
sudo sentil scan --json                   # output JSON (dashboard / CI)
sentil list                               # daftar modul
sentil version
```

Contoh output:

```
== Listening ports ==
[WARN] TCP 6001 (php) public on all interfaces: not in allowed list
       -> If intended add it with -p; otherwise bind to 127.0.0.1 or firewall it
[PASS] TCP 443 (nginx) public on all interfaces: in allowed list

== Summary ==
PASS 24   WARN 6   FAIL 1   Score: 87/100
```

> Jalankan dengan `sudo`. Tanpa root, beberapa cek (sshd, ufw, Docker, sertifikat) dilewati.

## Modul

| Modul | Yang dicek |
|---|---|
| `system` | Info host, akses root, reboot tertunda |
| `updates` | Update (security) yang tertunda, auto-update |
| `users` | UID 0 selain root, password kosong, sudo NOPASSWD, grup docker |
| `ssh` | PermitRootLogin, PasswordAuthentication, MaxAuthTries, permission `authorized_keys`, admin tanpa SSH key (risiko kekunci) |
| `firewall` | ufw / firewalld / iptables / nftables / pf |
| `ports` | Service yang listen di interface publik (DB/Redis/dll = FAIL) |
| `containers` | Port Docker/Podman di `0.0.0.0`, `--privileged`, mount `docker.sock` |
| `bruteforce` | fail2ban / CrowdSec / sshguard, jumlah login SSH gagal 24 jam + IP teratas |
| `files` | Permission `/etc/shadow`, `/etc/sudoers`, file world-writable |
| `secrets` | `.env` & private key yang bisa dibaca semua user, `.git`/backup di web root |
| `web` | nginx/apache (server_tokens, TLS lama, autoindex), expiry sertifikat & auto-renew |
| `kernel` | sysctl hardening, sinkronisasi NTP, auditd |
| `macos` | SIP, Gatekeeper, FileVault |

## Konfigurasi

File: `/etc/sentil/sentil.conf` (dibuat oleh `install.sh` dengan mode 600).
File ini di-*parse*, tidak pernah dieksekusi. Lihat `sentil.conf.example`.
Flag CLI selalu menimpa nilai di config. Pakai `-c FILE` atau env `SENTIL_CONFIG` untuk lokasi lain.

## Notifikasi (`--notify`)

```ini
NOTIFY_CHANNEL=telegram,email   # telegram | whatsapp | email (boleh lebih dari satu)
NOTIFY_ON=fail                  # fail | warn | always
```

| Channel | Config | Catatan |
|---|---|---|
| Telegram | `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` | Bot dari @BotFather |
| WhatsApp | `FONNTE_TOKEN`, `WHATSAPP_TARGET` | Gateway [Fonnte](https://fonnte.com) (tidak resmi), pakai nomor khusus |
| Email | `SMTP_URL`, `SMTP_USER`, `SMTP_PASS`, `MAIL_FROM`, `MAIL_TO` | SMTP lewat curl, laporan lengkap sebagai lampiran |

> **DigitalOcean memblokir port SMTP 25/465/587.** Pakai provider yang mendukung port 2525
> (Mailgun, SendGrid, Brevo): `SMTP_URL=smtp://smtp.mailgun.org:2525`. STARTTLS selalu diwajibkan.

Semua token dan password dikirim ke curl lewat stdin, jadi tidak muncul di `ps` atau log proses.
Kalau config berisi secret tapi bisa dibaca semua user, Sentil memberi FAIL.

Tes notifikasi:

```bash
sudo sentil scan --quick --quiet --notify
```

## Output JSON

```bash
sudo sentil scan --json                          # ke stdout
sudo sentil scan --json -o /var/log/sentil/latest.json
```

```json
{
  "tool": "sentil", "version": "0.2.0", "host": "poc-sentuh-qms",
  "os": "Ubuntu 24.04.4 LTS", "timestamp": "2026-12-30T09:00:00Z", "root": true,
  "allowed_ports": "22,80,443",
  "summary": {"pass": 44, "warn": 9, "fail": 4, "score": 84},
  "findings": [
    {"level": "FAIL", "module": "ssh", "section": "SSH server",
     "message": "Password login is enabled (PasswordAuthentication yes)",
     "hint": "Set 'PasswordAuthentication no' AFTER confirming key login works"}
  ]
}
```

`level`: `PASS` | `WARN` | `FAIL` | `INFO`. Di mode `--json`, stdout hanya berisi JSON;
pesan lain (notifikasi, path report) ke stderr.

## Exit code

| Code | Arti |
|---|---|
| `0` | Semua PASS |
| `1` | Ada WARN |
| `2` | Ada FAIL |
| `3` | Salah pemakaian / OS tidak didukung |

## Windows

```powershell
powershell -ExecutionPolicy Bypass -File .\sentil.ps1 -AllowPorts 80,443 -Output report.txt
```

Cek: Windows Update, Defender, firewall profile, akun (Guest, Administrator, password policy),
RDP/NLA, OpenSSH, SMBv1/signing, port publik, UAC, WDigest, LSA protection, BitLocker, sertifikat.

## Development

```bash
make lint   # shellcheck + syntax check
make test   # quick scan lokal
```

Setiap cek memakai helper `ok`, `warn`, `bad`, dan `info`. Untuk menambah modul:
1. Buat fungsi `check_<nama>()` di `sentil`
2. Tambahkan namanya ke `ALL_MODULES`, `module_desc()`, dan `run_module()`

## Roadmap

- [x] Output JSON (`--json`)
- [ ] Integrasi dashboard S2H (kirim JSON ke API)
- [x] Notifikasi Telegram, WhatsApp (Fonnte), Email (SMTP)
- [ ] Notifikasi Slack / Discord / webhook
- [ ] `sentil fix`: perbaikan otomatis dengan konfirmasi per langkah
- [ ] Cek dari luar (port scan eksternal)
