#!/bin/sh
# Sentil installer
#
#   From a clone:   sudo sh install.sh [--cron] [--cron-at=HH:MM] [--uninstall]
#   From GitHub:    curl -fsSL https://raw.githubusercontent.com/Sentuh-Console/sentil/main/install.sh | sudo sh
#
# Installs:
#   /usr/local/bin/sentil            (the CLI)
#   /etc/sentil/sentil.conf          (config, mode 600, only created if missing)
#   /etc/cron.d/sentil               (only with --cron: daily quick scan + notify,
#                                     default 07:17 server time, change with --cron-at=08:00)
set -eu

PREFIX="${PREFIX:-/usr/local}"
BIN="$PREFIX/bin/sentil"
CONF_DIR="/etc/sentil"
CONF="$CONF_DIR/sentil.conf"
CRON="/etc/cron.d/sentil"
RAW_URL="${SENTIL_RAW_URL:-https://raw.githubusercontent.com/Sentuh-Console/sentil/main}"

WITH_CRON=0
CRON_AT="07:17"
UNINSTALL=0
for a in "$@"; do
  case "$a" in
    --cron) WITH_CRON=1 ;;
    --cron-at=*) WITH_CRON=1; CRON_AT=${a#--cron-at=} ;;
    --uninstall) UNINSTALL=1 ;;
    -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
    *) echo "Unknown option: $a" >&2; exit 2 ;;
  esac
done

if [ "$WITH_CRON" = 1 ]; then
  CH=${CRON_AT%%:*}; CM=${CRON_AT#*:}
  case "$CH:$CM" in
    [0-9]:[0-5][0-9]|[01][0-9]:[0-5][0-9]|2[0-3]:[0-5][0-9]) ;;
    *) echo "Invalid --cron-at '$CRON_AT' (use HH:MM, e.g. 08:00)" >&2; exit 2 ;;
  esac
  CH=$(echo "$CH" | sed 's/^0\([0-9]\)$/\1/'); CM=$(echo "$CM" | sed 's/^0\([0-9]\)$/\1/')
fi

[ "$(id -u)" -eq 0 ] || { echo "Run as root: sudo sh install.sh" >&2; exit 1; }

if [ "$UNINSTALL" = 1 ]; then
  rm -f "$BIN" "$CRON"
  echo "Removed $BIN and $CRON (config kept in $CONF_DIR)."
  exit 0
fi

# Use local files only when run as a file from a clone (not via `curl | sh`)
SRC_DIR=""
case "$0" in
  *install.sh) SRC_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd || echo "") ;;
esac
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

fetch() { # $1 file name -> $TMP/$1
  if [ -n "$SRC_DIR" ] && [ -f "$SRC_DIR/$1" ]; then
    cp "$SRC_DIR/$1" "$TMP/$1"
  elif command -v curl >/dev/null 2>&1; then
    curl -fsSL "$RAW_URL/$1" -o "$TMP/$1"
  elif command -v wget >/dev/null 2>&1; then
    wget -qO "$TMP/$1" "$RAW_URL/$1"
  else
    echo "Need curl or wget to download $1" >&2; exit 1
  fi
}

fetch sentil
head -1 "$TMP/sentil" | grep -q '^#!/bin/sh' || { echo "Downloaded file is not the sentil script" >&2; exit 1; }
sh -n "$TMP/sentil" || { echo "sentil failed syntax check" >&2; exit 1; }

mkdir -p "$PREFIX/bin"
install -m 0755 "$TMP/sentil" "$BIN" 2>/dev/null || { cp "$TMP/sentil" "$BIN"; chmod 0755 "$BIN"; }
echo "Installed $BIN ($("$BIN" version))"

if [ ! -f "$CONF" ]; then
  fetch sentil.conf.example
  mkdir -p "$CONF_DIR"
  cp "$TMP/sentil.conf.example" "$CONF"
  chmod 600 "$CONF"
  echo "Created $CONF (mode 600). Edit it to set ALLOWED_PORTS and Telegram."
else
  echo "Kept existing $CONF"
fi

if [ "$WITH_CRON" = 1 ]; then
  if [ -d /etc/cron.d ]; then
    cat > "$CRON" <<EOF
# Sentil daily security scan (installed by install.sh)
SHELL=/bin/sh
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
$CM $CH * * * root $BIN scan --quick --quiet --notify >> /var/log/sentil.log 2>&1
EOF
    chmod 644 "$CRON"
    echo "Installed daily cron job: $CRON ($CRON_AT server time, log: /var/log/sentil.log)"
  else
    echo "No /etc/cron.d on this system: add the cron job manually:"
    echo "  $CM $CH * * * $BIN scan --quick --quiet --notify >> /var/log/sentil.log 2>&1"
  fi
fi

echo
echo "Next: sudo sentil scan"
