#!/usr/bin/env bash
#
# linux-ops-runbook/bootstrap.sh
#
# Takes a fresh Ubuntu host to a small, sensible baseline:
#   - the base packages I expect on any host I look after
#   - a non-login service user, a health endpoint and a daily timer
#   - a firewall that denies inbound by default
#   - unattended security upgrades
#
# Safe to re-run: every step checks the current state first, so a second run
# reports "unchanged" and changes nothing.
#
# Usage: sudo ./bootstrap.sh [--harden-ssh]
#
# Tested on Ubuntu 24.04 LTS in a disposable VirtualBox guest.

set -euo pipefail

SERVICE_USER="opslab"
SERVICE_NAME="opslab-health"
SERVICE_PORT="8080"
APP_DIR="/opt/opslab"
LOG_DIR="/var/log/opslab"
HOSTNAME_TARGET="${HOSTNAME_TARGET:-opslab-01}"
HARDEN_SSH=0

for arg in "$@"; do
  case "$arg" in
    --harden-ssh) HARDEN_SSH=1 ;;
    -h|--help) sed -n '3,16p' "$0"; exit 0 ;;
    *) echo "unknown option: $arg" >&2; exit 2 ;;
  esac
done

log() { printf '\n== %s\n' "$*"; }
info() { printf '   %s\n' "$*"; }

if [[ $EUID -ne 0 ]]; then
  exec sudo -E bash "$0" "$@"
fi

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Write a file only when its content differs, so re-runs stay quiet.
put_file() {
  local src="$1" dest="$2" mode="${3:-0644}"
  if [[ -f "$dest" ]] && cmp -s "$src" "$dest"; then
    info "unchanged: $dest"
  else
    install -m "$mode" "$src" "$dest"
    info "wrote: $dest"
  fi
}

log "Hostname"
current="$(hostnamectl --static 2>/dev/null || hostname)"
if [[ "$current" == "$HOSTNAME_TARGET" ]]; then
  info "already $HOSTNAME_TARGET"
else
  hostnamectl set-hostname "$HOSTNAME_TARGET"
  info "set to $HOSTNAME_TARGET (was $current)"
fi

log "Base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
missing=()
for pkg in curl ca-certificates ufw unattended-upgrades openssh-server \
           logrotate python3 tcpdump dnsutils git jq; do
  if ! dpkg-query -W -f='${Status}' "$pkg" 2>/dev/null | grep -q 'install ok installed'; then
    missing+=("$pkg")
  fi
done
if (( ${#missing[@]} > 0 )); then
  info "installing: ${missing[*]}"
  apt-get install -y -qq "${missing[@]}"
else
  info "all present"
fi

log "Service user and directories"
if id -u "$SERVICE_USER" >/dev/null 2>&1; then
  info "exists: $SERVICE_USER"
else
  useradd --system --shell /usr/sbin/nologin --home-dir "$APP_DIR" \
          --no-create-home "$SERVICE_USER"
  info "created: $SERVICE_USER"
fi
install -d -o root -g root -m 0755 "$APP_DIR"
install -d -o "$SERVICE_USER" -g "$SERVICE_USER" -m 0755 "$LOG_DIR"

log "Health endpoint"
cat > "$tmp/health.py" <<'PY'
#!/usr/bin/env python3
"""Minimal health endpoint, used by the systemd, firewall and log tasks."""
import json
import os
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

HOST = os.environ.get("HOST", "127.0.0.1")
PORT = int(os.environ.get("PORT", "8080"))


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path != "/health":
            self.send_error(404, "not found")
            return
        body = json.dumps({
            "status": "ok",
            "host": socket.gethostname(),
            "pid": os.getpid(),
        }).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        print("%s - %s" % (self.address_string(), fmt % args), flush=True)


if __name__ == "__main__":
    ThreadingHTTPServer((HOST, PORT), Handler).serve_forever()
PY
put_file "$tmp/health.py" "$APP_DIR/health.py" 0644

cat > "$tmp/disk-report.sh" <<'SH'
#!/usr/bin/env bash
# One-screen disk report, appended to the log that logrotate rotates.
set -u
printf '\n### %s\n' "$(date -Is)"
df -h /
df -i /
du -xhd1 / 2>/dev/null | sort -h | tail -n 8
SH
put_file "$tmp/disk-report.sh" "$APP_DIR/disk-report.sh" 0755

log "systemd units"
cat > "$tmp/$SERVICE_NAME.service" <<UNIT
[Unit]
Description=opslab health endpoint
Documentation=file://$APP_DIR/health.py
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=$SERVICE_USER
Group=$SERVICE_USER
Environment=HOST=127.0.0.1
Environment=PORT=$SERVICE_PORT
ExecStart=/usr/bin/python3 $APP_DIR/health.py
Restart=on-failure
RestartSec=2
NoNewPrivileges=yes
PrivateTmp=yes
ProtectSystem=strict
ProtectHome=yes
ReadWritePaths=$LOG_DIR

[Install]
WantedBy=multi-user.target
UNIT
put_file "$tmp/$SERVICE_NAME.service" "/etc/systemd/system/$SERVICE_NAME.service" 0644

cat > "$tmp/opslab-disk-report.service" <<UNIT
[Unit]
Description=opslab daily disk report

[Service]
Type=oneshot
ExecStart=$APP_DIR/disk-report.sh
StandardOutput=append:$LOG_DIR/disk.log
UNIT
put_file "$tmp/opslab-disk-report.service" \
         /etc/systemd/system/opslab-disk-report.service 0644

cat > "$tmp/opslab-disk-report.timer" <<'UNIT'
[Unit]
Description=Run the opslab disk report once a day

[Timer]
OnCalendar=daily
Persistent=true
RandomizedDelaySec=300

[Install]
WantedBy=timers.target
UNIT
put_file "$tmp/opslab-disk-report.timer" \
         /etc/systemd/system/opslab-disk-report.timer 0644

systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME.service" >/dev/null
systemctl enable --now opslab-disk-report.timer >/dev/null
info "enabled: $SERVICE_NAME.service, opslab-disk-report.timer"

log "Health check"
healthy=0
for _ in $(seq 1 15); do
  if curl -fsS --max-time 2 "http://127.0.0.1:$SERVICE_PORT/health" >/dev/null 2>&1; then
    healthy=1
    break
  fi
  sleep 1
done
if (( healthy )); then
  info "$(curl -fsS "http://127.0.0.1:$SERVICE_PORT/health")"
else
  info "FAILED: no answer on 127.0.0.1:$SERVICE_PORT"
  systemctl status "$SERVICE_NAME" --no-pager -l | tail -n 20
  exit 1
fi

log "Log rotation"
cat > "$tmp/opslab" <<'ROT'
/var/log/opslab/*.log {
    weekly
    rotate 4
    compress
    delaycompress
    missingok
    notifempty
    copytruncate
}
ROT
put_file "$tmp/opslab" /etc/logrotate.d/opslab 0644

log "Firewall"
ufw --force default deny incoming >/dev/null
ufw --force default allow outgoing >/dev/null
if dpkg-query -W -f='${Status}' openssh-server 2>/dev/null | grep -q 'install ok installed'; then
  ufw status | grep -q '^OpenSSH' || ufw allow OpenSSH >/dev/null
fi
ufw --force enable >/dev/null
info "$(ufw status | head -n 1)"

log "Unattended security upgrades"
cat > "$tmp/20auto-upgrades" <<'UU'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
UU
put_file "$tmp/20auto-upgrades" /etc/apt/apt.conf.d/20auto-upgrades 0644
if systemctl list-unit-files | grep -q '^unattended-upgrades.service'; then
  systemctl enable --now unattended-upgrades.service >/dev/null 2>&1 || true
  info "unattended-upgrades enabled"
fi

if (( HARDEN_SSH )); then
  log "SSH hardening (--harden-ssh)"
  cat > "$tmp/99-opslab.conf" <<'SSH'
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
X11Forwarding no
MaxAuthTries 4
SSH
  put_file "$tmp/99-opslab.conf" /etc/ssh/sshd_config.d/99-opslab.conf 0644
  if sshd -t; then
    systemctl reload ssh 2>/dev/null || systemctl reload sshd 2>/dev/null || true
    info "sshd config valid, reloaded"
  else
    info "sshd config INVALID - not reloading"
    exit 1
  fi
else
  info "SSH hardening skipped: add --harden-ssh once key login works"
fi

log "Done"
cat <<'SUMMARY'
Baseline in place. Worth checking by hand:
  systemctl status opslab-health.service
  curl -s http://127.0.0.1:8080/health
  systemctl list-timers --all | grep opslab
  sudo ufw status verbose
Re-running this script is safe.
SUMMARY
