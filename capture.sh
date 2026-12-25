#!/usr/bin/env bash
#
# capture.sh - run the fifteen runbook tasks on this host and save the output.
#
#   bash capture.sh
#
# Writes capture/NN-name.txt for each task, then copies those files into the
# marked blocks of RUNBOOK.md. Read-only: nothing here changes the host.
# Some tasks read system state, so you will be asked for sudo once.

set -uo pipefail

cd "$(dirname "$0")" || exit 1
OUT="capture"
mkdir -p "$OUT"

if [[ $EUID -ne 0 ]]; then
  echo "== sudo is needed for the firewall, journald and capture tasks"
  sudo -v || { echo "sudo is required; re-run from an account that has it" >&2; exit 1; }
fi

cap() {
  local number="$1" name="$2" description="$3" fn="$4"
  printf '  %-46s' "$description"
  {
    "$fn"
  } > "$OUT/$number-$name.txt" 2>&1
  printf 'saved %s (%s lines)\n' "$OUT/$number-$name.txt" \
         "$(wc -l < "$OUT/$number-$name.txt")"
}

t00() {
  date -Is
  hostnamectl --static
  lsb_release -ds
  uname -r
  nproc
  free -h | head -n 2
  uptime
}

t01() {
  id opslab
  getent passwd | awk -F: '$3 >= 1000 { print }'
  getent group sudo
  sudo -l -U opslab
}

t02() {
  ls -ld /opt/opslab /var/log/opslab
  stat -c '%A %U:%G %n' /opt/opslab/health.py /opt/opslab/disk-report.sh
  umask
  getent group opslab
}

t03() {
  ls -l "$HOME/.ssh" 2>&1
  ssh-keygen -lf "$HOME/.ssh/id_ed25519.pub" 2>&1
  sudo sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|maxauthtries) '
  ls -l /etc/ssh/sshd_config.d/
}

t04() {
  sudo ufw status verbose
  sudo ufw status numbered
}

t05() {
  systemctl status opslab-health.service --no-pager -l
  systemctl cat opslab-health.service
  systemctl show -p ActiveState -p SubState -p MainPID opslab-health.service
  ps -o pid,user,stat,cmd -p "$(systemctl show -p MainPID --value opslab-health.service)"
}

t06() {
  systemctl list-timers --all --no-pager | head -n 12
  systemctl status opslab-disk-report.timer --no-pager -l
  cat /opt/opslab/disk-report.sh
  systemctl cat opslab-disk-report.service
}

t07() {
  sudo journalctl --disk-usage
  sudo journalctl -u opslab-health.service --no-pager -n 15
  sudo journalctl -p err -b --no-pager | tail -n 15
}

t08() {
  cat /etc/logrotate.d/opslab
  sudo logrotate --debug /etc/logrotate.d/opslab 2>&1 | head -n 25
  ls -l /var/log/opslab/
}

t09() {
  df -h
  df -i /
  du -xhd1 / 2>/dev/null | sort -h | tail -n 10
  sudo find /var/log -type f -size +5M -exec ls -lh {} + 2>/dev/null | head -n 10
}

t10() {
  uptime
  ps -eo pid,ppid,pcpu,pmem,stat,comm --sort=-pcpu | head -n 12
  free -h
  sudo dmesg -T 2>/dev/null | grep -i -E 'oom|out of memory|killed process' | tail -n 5
}

t11() {
  ip -brief addr
  ip route
  ss -tulpn | head -n 20
}

t12() {
  resolvectl status 2>/dev/null | head -n 20 || cat /etc/resolv.conf
  dig +short github.com A
  dig +short github.com MX
  getent hosts github.com
  dig github.com A | grep -E 'Query time|SERVER'
}

t13() {
  curl -sS -o /dev/null -w 'status=%{http_code} dns=%{time_namelookup}s connect=%{time_connect}s tls=%{time_appconnect}s total=%{time_total}s\n' https://github.com
  curl -sS -v http://127.0.0.1:8080/health 2>&1 | head -n 25
  curl -sS -o /dev/null -w 'status=%{http_code} for /nope\n' http://127.0.0.1:8080/nope
}

t14() {
  # shellcheck disable=SC2024 # the redirect is mine on purpose; tcpdump runs as root
  sudo timeout 12 tcpdump -i any -c 8 -nn 'icmp or udp port 53' \
       > /tmp/opslab-tcpdump.txt 2>&1 &
  local pid=$!
  sleep 2
  ping -c 2 -W 2 1.1.1.1 > /dev/null 2>&1 || true
  dig +short github.com > /dev/null 2>&1 || true
  wait "$pid" 2>/dev/null || true
  cat /tmp/opslab-tcpdump.txt
  rm -f /tmp/opslab-tcpdump.txt
}

t15() {
  apt list --upgradable 2>/dev/null | head -n 8
  echo "installed packages: $(dpkg -l | grep -c '^ii')"
  tail -n 12 /var/log/apt/history.log
  systemctl status unattended-upgrades.service --no-pager | head -n 8
  cat /etc/apt/apt.conf.d/20auto-upgrades
}

echo "== capturing host identity and fifteen tasks from $(hostnamectl --static 2>/dev/null || hostname)"
cap 00 host         "host identity"                    t00
cap 01 users        "users, groups and sudo"            t01
cap 02 permissions  "permissions and ownership"         t02
cap 03 ssh          "ssh keys and sshd config"          t03
cap 04 firewall     "firewall state"                    t04
cap 05 service      "systemd service"                   t05
cap 06 timer        "systemd timer"                     t06
cap 07 journald     "journald"                          t07
cap 08 logrotate    "log rotation"                      t08
cap 09 disk         "disk and inodes"                   t09
cap 10 processes    "processes and load"                t10
cap 11 network      "addresses and sockets"             t11
cap 12 dns          "dns resolution"                    t12
cap 13 http         "http and tls"                      t13
cap 14 tcpdump      "packet capture"                    t14
cap 15 packages     "packages and upgrades"             t15

echo
python3 tools/fill_runbook.py
echo "== done. Review RUNBOOK.md, then commit it."
