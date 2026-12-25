# Runbook: Ubuntu administration on opslab-01

Fifteen tasks, in the order I run them on a host I have just been handed. Each
one has the command, a block for the output this host printed, and what I check
when that output looks wrong.

- **Host:** Ubuntu 24.04 LTS, VirtualBox guest, 2 vCPU, 4 GB RAM or more, hostname `opslab-01`
- **Baseline:** `sudo ./bootstrap.sh` from this repo
- **Output:** captured by `bash capture.sh`; the blocks between `BEGIN` and `END`
  are written by `tools/fill_runbook.py` from `capture/`
**Host as captured**

<!-- BEGIN:00 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the date, kernel, release, CPU count, memory and uptime of the host that produced this file.
```
<!-- END:00 -->

Everything here is synthetic: a lab service, a lab host, no real data. Nothing
in this file comes from an employer's systems.

---

## 01 · Users, groups and sudo

A service account should exist, have no login shell, and hold no sudo rights.

**Command**

```bash
id opslab
getent passwd | awk -F: '$3 >= 1000 { print }'
getent group sudo
sudo -l -U opslab
```

**Output**

<!-- BEGIN:01 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the opslab account with /usr/sbin/nologin and no sudo rights, the human accounts with a real shell, and the members of group sudo.
```
<!-- END:01 -->

**What I check**

- `opslab` has `/usr/sbin/nologin` as its shell and `sudo -l -U opslab` says it
  may not run anything. A service account with sudo is a finding, not a detail.
- Every human account has a home under `/home` and a shell I recognise. An
  account I cannot tie to a person is the first thing I ask about.
- Membership of `sudo` is a list I can say out loud. On this host it should be
  one user.

---

## 02 · File permissions and ownership

A service should be able to write its own logs and nothing else.

**Command**

```bash
ls -ld /opt/opslab /var/log/opslab
stat -c '%A %U:%G %n' /opt/opslab/health.py /opt/opslab/disk-report.sh
umask
getent group opslab
```

**Output**

<!-- BEGIN:02 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: root ownership on /opt/opslab, opslab ownership on /var/log/opslab, the mode bits on both scripts, and the current umask.
```
<!-- END:02 -->

**What I check**

- `/opt/opslab` is root-owned and the scripts inside are not writable by the
  service user: a compromised service cannot edit its own code.
- `/var/log/opslab` is owned by `opslab`, so the service writes there without
  running as root.
- `umask` is `0022`. A `0002` umask quietly makes every new file group-writable.

---

## 03 · SSH keys and the effective sshd configuration

`sshd -T` prints what the daemon actually uses, after every `Include` and
drop-in. The file on disk is not the truth.

**Command**

```bash
ls -l ~/.ssh
ssh-keygen -lf ~/.ssh/id_ed25519.pub
sudo sshd -T | grep -E '^(port|permitrootlogin|passwordauthentication|pubkeyauthentication|kbdinteractiveauthentication|maxauthtries) '
ls -l /etc/ssh/sshd_config.d/
```

**Output**

<!-- BEGIN:03 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the keys in ~/.ssh with their fingerprints, the six sshd settings that matter after every drop-in is applied, and the drop-in files.
```
<!-- END:03 -->

**What I check**

- `permitrootlogin no` and `passwordauthentication no` once a key login works.
  Until then password auth stays on, and this runbook says so rather than
  pretending the host is locked down.
- One key per machine, with a comment I can identify, so retiring a lost laptop
  is a one-line edit.
- `maxauthtries` is low enough that a password guess is not worth starting.

---

## 04 · Firewall state with ufw

**Command**

```bash
sudo ufw status verbose
sudo ufw status numbered
```

**Output**

<!-- BEGIN:04 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: ufw active with a deny-incoming default, SSH allowed, and port 8080 absent because the service binds to loopback.
```
<!-- END:04 -->

**What I check**

- `Status: active` and `Default: deny (incoming), allow (outgoing)`.
- SSH is the only inbound rule. Port 8080 is not open, because the service binds
  `127.0.0.1`: a firewall is not a substitute for binding to loopback.
- Rules are numbered, so removing one is `ufw delete <number>` and not a rewrite.

---

## 05 · A systemd service unit

**Command**

```bash
systemctl status opslab-health.service --no-pager -l
systemctl cat opslab-health.service
systemctl show -p ActiveState -p SubState -p MainPID opslab-health.service
ps -o pid,user,stat,cmd -p "$(systemctl show -p MainPID --value opslab-health.service)"
```

**Output**

<!-- BEGIN:05 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the unit active and running, its full definition, its main PID, and that PID's user and command line.
```
<!-- END:05 -->

**What I check**

- `ActiveState=active`, `SubState=running`, and the `MainPID` is a real process
  running as `opslab`, not as root.
- `Restart=on-failure` with `RestartSec=2`, and `NRestarts` in
  `systemctl status`: a service that restarts every minute is a service that is
  failing, not one that is fixed.
- The hardening lines (`ProtectSystem=strict`, `NoNewPrivileges`, `PrivateTmp`)
  are in `systemctl cat`. If I loosen one, I write down why in the commit.

---

## 06 · A systemd timer, the replacement for cron

**Command**

```bash
systemctl list-timers --all --no-pager | head -n 12
systemctl status opslab-disk-report.timer --no-pager -l
cat /opt/opslab/disk-report.sh
systemctl cat opslab-disk-report.service
```

**Output**

<!-- BEGIN:06 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the timer's last and next run, its status, the script it runs and the oneshot unit that wraps it.
```
<!-- END:06 -->

**What I check**

- `NEXT` and `LAST` are both populated. A timer with no `LAST` has never fired,
  which usually means it was never enabled.
- `Persistent=true`, so a run missed while the VM was off happens after boot.
- The triggered unit is `Type=oneshot` and its output lands in the log that
  logrotate rotates, not in the journal forever.

---

## 07 · journald: reading logs and bounding disk use

**Command**

```bash
sudo journalctl --disk-usage
sudo journalctl -u opslab-health.service --no-pager -n 15
sudo journalctl -p err -b --no-pager | tail -n 15
```

**Output**

<!-- BEGIN:07 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: journal disk usage, the service's last fifteen lines, and every error-level line since this boot.
```
<!-- END:07 -->

**What I check**

- `--disk-usage` stays inside `SystemMaxUse` from `journald.conf`. An unbounded
  journal is how a 20 GB guest fills its disk in a month.
- `-u` shows the unit's own lines, newest last, with the PID that wrote them.
- `-p err -b` for this boot is the first thing I read on a host that "was fine
  yesterday".

---

## 08 · logrotate: stopping one log from filling the disk

**Command**

```bash
cat /etc/logrotate.d/opslab
sudo logrotate --debug /etc/logrotate.d/opslab
ls -l /var/log/opslab/
```

**Output**

<!-- BEGIN:08 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the rotation rule, the dry-run decision logrotate would make today, and the log directory it applies to.
```
<!-- END:08 -->

**What I check**

- `--debug` reports `log does not need rotating` or the rotation it would do,
  and changes nothing. That is why it is safe on a live host.
- `copytruncate` is there because the writer holds the file open. Without it,
  rotation leaves the process writing to the old inode and the new file stays
  empty.
- Four rotations, compressed: the directory has a ceiling.

---

## 09 · Disk and inode pressure

**Command**

```bash
df -h
df -i /
du -xhd1 / 2>/dev/null | sort -h | tail -n 10
sudo find /var/log -type f -size +5M -exec ls -lh {} + 2>/dev/null | head -n 10
```

**Output**

<!-- BEGIN:09 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: space and inode use on /, the ten largest directories, and any log file over 5 MB.
```
<!-- END:09 -->

**What I check**

- Both `df -h` and `df -i` are under 80%. A disk can have free space and still
  be full of inodes, and the error looks the same from the application.
- The `du` list names the directory that grew, not just the total.
- A file over 5 MB in `/var/log` is either a log that is not rotating or a crash
  dump. Both are findings.

---

## 10 · Processes, load average and the OOM killer

**Command**

```bash
uptime
ps -eo pid,ppid,pcpu,pmem,stat,comm --sort=-pcpu | head -n 12
free -h
sudo dmesg -T | grep -i -E 'oom|out of memory|killed process' | tail -n 5
```

**Output**

<!-- BEGIN:10 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: load average, the top CPU consumers with their parent PIDs, memory, and any OOM kill in the kernel log.
```
<!-- END:10 -->

**What I check**

- Load average against the vCPU count. On a 2-vCPU guest a load of 4 is a queue.
- The top CPU process is one I can name, and I know which unit owns it. I find
  that out before I kill anything.
- The OOM lines say which process was killed and how much memory the host had,
  which is the difference between a leak and a limit set too low.

---

## 11 · Addresses, routes and listening sockets

**Command**

```bash
ip -brief addr
ip route
ss -tulpn | head -n 20
```

**Output**

<!-- BEGIN:11 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: addresses per interface, the routing table, and every listening socket with the process that owns it.
```
<!-- END:11 -->

**What I check**

- One address on the interface I expect, and a `default via` that points at the
  gateway I expect. Two default routes is a host with a routing problem.
- `ss -tulpn` shows what is listening and which process owns it. `0.0.0.0:8080`
  is reachable from the network; `127.0.0.1:8080` is not.
- The health endpoint is on `127.0.0.1:8080`, which is exactly the point.

---

## 12 · DNS resolution

**Command**

```bash
resolvectl status
dig +short github.com A
dig +short github.com MX
getent hosts github.com
dig github.com A | grep -E 'Query time|SERVER'
```

**Output**

<!-- BEGIN:12 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: the resolver actually in use, A and MX answers, the NSS view through getent, and the query time.
```
<!-- END:12 -->

**What I check**

- `resolvectl status` shows the resolver actually in use. On Ubuntu that is
  usually `127.0.0.53` (systemd-resolved), not what `/etc/resolv.conf` seems to
  say.
- `Query time` in milliseconds. Seconds mean the first server in the list is
  dead and every lookup is paying its timeout.
- `getent hosts` uses the same path the applications use, including `/etc/hosts`
  and NSS. `dig` bypasses all of it, so the two can disagree and the application
  is the one that matters.

---

## 13 · HTTP and TLS from the command line

**Command**

```bash
curl -sS -o /dev/null -w 'status=%{http_code} dns=%{time_namelookup}s connect=%{time_connect}s tls=%{time_appconnect}s total=%{time_total}s\n' https://github.com
curl -sS -v http://127.0.0.1:8080/health
curl -sS -o /dev/null -w 'status=%{http_code} for /nope\n' http://127.0.0.1:8080/nope
```

**Output**

<!-- BEGIN:13 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: status and timing breakdown for one HTTPS request, the full request and response for /health, and a 404 for a path that does not exist.
```
<!-- END:13 -->

**What I check**

- The `-w` timings split the request into DNS, connect, TLS and total. A slow
  total with a fast connect is the server, not the network.
- `-v` shows the request line, the response headers and the body: the whole
  exchange, which is what a support ticket needs.
- `/nope` returns 404. A health check that answers 200 for every path is not a
  health check.

---

## 14 · Packet capture with tcpdump

**Command**

```bash
sudo timeout 12 tcpdump -i any -c 8 -nn 'icmp or udp port 53'
```

Run it, generate traffic in another shell (`ping -c 2 1.1.1.1`, `dig github.com`),
and read the eight packets it prints.

**Output**

<!-- BEGIN:14 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: eight packets matching the filter while a ping and a DNS lookup run, with numeric addresses and ports.
```
<!-- END:14 -->

**What I check**

- The filter is the point. An unfiltered capture on a busy host is unreadable,
  and `-c` bounds it so I do not forget it is running.
- `-nn` keeps addresses and ports numeric, so they match `ss` output without a
  DNS lookup in the middle of the investigation.
- A capture that shows the request and no reply puts the drop on the way back:
  a firewall or a route, not the client.

---

## 15 · Package state and unattended upgrades

**Command**

```bash
apt list --upgradable
echo "installed packages: $(dpkg -l | grep -c '^ii')"
tail -n 12 /var/log/apt/history.log
systemctl status unattended-upgrades.service --no-pager
cat /etc/apt/apt.conf.d/20auto-upgrades
```

**Output**

<!-- BEGIN:15 -->
```text
Awaiting capture from opslab-01: run `bash capture.sh`.

What it will show: upgradable packages, the installed count, the last entries in apt's history, the unattended-upgrades unit, and its config.
```
<!-- END:15 -->

**What I check**

- `--upgradable` is short on a host with unattended upgrades working. A long
  list means they are not running, whatever the config file says.
- `/var/log/apt/history.log` is the only honest answer to "what changed since it
  last worked": it has the date, the packages and the command that ran them.
- Both `20auto-upgrades` lines are `1`. A kernel upgrade still needs a reboot,
  and the log says when one is waiting.
