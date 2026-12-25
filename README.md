# linux-ops-runbook

Ubuntu administration, documented from a real machine.

This is the runbook I keep for Linux hosts: a baseline script that takes a
fresh Ubuntu install to a known state, and the fifteen admin tasks I use most,
each with the exact command, a block for the output this host printed, and what
I check when that output is wrong.

It is not a tutorial. The commands are the ones I actually run. The output
blocks are written by `capture.sh` from what the host printed, never typed by
hand, and until that has run on a machine each block says so.

## What's in here

| Path | What it is |
| --- | --- |
| `bootstrap.sh` | Takes a fresh Ubuntu host to a small baseline. Idempotent: a second run changes nothing. |
| `capture.sh` | Runs the fifteen tasks on this host and saves their output under `capture/`. |
| `tools/fill_runbook.py` | Copies that output into the marked blocks of `RUNBOOK.md`. |
| `RUNBOOK.md` | The fifteen tasks: command, real output, and what I check. |

## The fifteen tasks

1. Users, groups and sudo
2. File permissions and ownership
3. SSH keys and the effective sshd configuration
4. Firewall state with ufw
5. A systemd service unit
6. A systemd timer, the replacement for cron
7. journald: reading logs and bounding the disk they use
8. logrotate: stopping one log from filling the disk
9. Disk and inode pressure
10. Processes, load average and the OOM killer
11. Addresses, routes and listening sockets
12. DNS resolution
13. HTTP and TLS from the command line
14. Packet capture with tcpdump
15. Package state and unattended upgrades

## Quick start

```bash
ssh-keygen -t ed25519 -C "opslab-01"    # once, if this host has no key
cat ~/.ssh/id_ed25519.pub               # add it at github.com/settings/ssh/new
git clone git@github.com:HazemSaleh98/linux-ops-runbook.git
cd linux-ops-runbook
sudo ./bootstrap.sh
bash capture.sh
git add -A && git commit -m "runbook: capture from opslab-01" && git push
```

Take a VirtualBox snapshot before `bootstrap.sh`. The host is disposable, and
that is the point: the fastest way to check the script is to roll back and run
it again.

## What the baseline does

- Sets the hostname to `opslab-01` (override with `HOSTNAME_TARGET`).
- Installs what I expect to find on a server: `curl`, `git`, `jq`, `ufw`,
  `openssh-server`, `tcpdump`, `dnsutils`, `logrotate`, `unattended-upgrades`.
- Creates a `opslab` service account with no login shell.
- Installs a small Python health endpoint on `127.0.0.1:8080` as a systemd
  unit, running unprivileged with `ProtectSystem=strict` and `NoNewPrivileges`.
- Adds a daily systemd timer that writes a disk report to
  `/var/log/opslab/disk.log`, and a logrotate rule for that directory.
- Denies inbound traffic by default with ufw and allows SSH.
- Enables unattended security upgrades.

`--harden-ssh` turns off password and root login. It is off by default on
purpose: on a remote host that is how you lock yourself out.

## Regenerating the runbook

`RUNBOOK.md` holds a block per task, delimited by `<!-- BEGIN:NN -->` and
`<!-- END:NN -->`. `capture.sh` writes `capture/NN-name.txt` and then runs
`tools/fill_runbook.py`, which replaces everything between the markers with
that file's content. Re-running is safe, so the runbook can be refreshed on
any host:

```bash
bash capture.sh
git diff RUNBOOK.md
```

`capture/` is gitignored: the committed runbook is the artifact, not the raw
files.

Until `capture.sh` has run on a host, each block says what it will contain.
Nothing in this repo is invented output: a block either holds what a host
printed, or says it is waiting for one.

## Environment

Ubuntu 24.04 LTS, a VirtualBox guest with 2 vCPU and 4 GB RAM or more,
hostname `opslab-01`. Commands are Ubuntu-specific where it matters (`ufw`,
`unattended-upgrades`, `sshd -T`) and are marked as such.

## Scope and safety

- Synthetic data only. Nothing here comes from an employer's systems: no real
  hostnames, no customer data, no production configuration.
- The baseline is a sensible lab default, not a hardening standard. It does not
  claim to be CIS or any other benchmark.
- `capture.sh` reads state and prints it. It changes nothing except the files
  it writes under `capture/`.

## License

MIT, see [LICENSE](LICENSE).
