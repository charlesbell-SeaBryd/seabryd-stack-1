# Kopia Backup Ownership Fix — Design Spec

**Date:** 2026-03-25
**Status:** Approved

---

## Problem

`kopia-server.service` is stuck in a restart loop (165+ restarts) because its `ExecStartPre` step (`kopia repository status`) fails with `permission denied` on a file in `/mnt/backups/kopia-repo/x/n0_/`.

On top of that, the web UI "Backup Now" button has never worked: the portal calls `sudo systemctl start kopia-backup.service`, but `kopia-backup.service` is missing from `services.yaml` and therefore absent from the auto-generated `/etc/sudoers.d/dc1-portal`. The sudo call fails before the service is even attempted.

**Root cause — ownership:** `kopia-backup.service` has no `User=` directive, so it runs as root. On 2026-03-24 at ~12:35 it wrote at least one index blob as `root:root 600`. The kopia-server service runs as `User=charles` and cannot read it.

**Root cause — sudoers:** `task8-portal-service.sh` generates sudoers rules only for units listed in `/etc/dc1/services.yaml`. `kopia-backup.service` was never added to that file.

**Cascade:**
1. Root-owned blob in kopia repo → `kopia repository status` exits 1
2. `kopia-server.service` ExecStartPre fails → never reaches running state → restart loop
3. `kopia-backup.service` has `After=kopia-server.service` → timer-triggered backup blocked
4. Web UI "Backup Now" → `POST /api/kopia/backup-now` → `sudo systemctl start kopia-backup.service` → fails on missing sudoers entry (and would also fail on the service dependency even if sudoers were present)

---

## Solution

### Change 1 — One-time repo ownership repair

```
sudo chown -R charles:charles /mnt/backups/kopia-repo/
```

Restores uniform ownership so `kopia repository status` succeeds and the server exits its restart loop.

### Change 2 — `kopia-backup.service`: add `ExecStopPost` chown

The backup script (`/usr/local/bin/kopia-backup.sh`) intentionally runs as root to access system directories (`/etc`, `/opt`, `/business`, `/models`, `/mnt/storage`). We keep root, but add an `ExecStopPost` that restores ownership after each run regardless of exit code:

```ini
ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/
```

`ExecStopPost` (unlike `ExecStartPost`) fires whether or not the service exits successfully. This is critical: a partial backup run that fails midway can still write root-owned blobs, which is exactly when the repair is needed most.

This runs as root (same as the service), so it has permission to chown. It keeps the repo permanently readable by `charles` after every run, successful or not.

The resulting `[Service]` block:

```ini
[Service]
Type=oneshot
ExecStart=/usr/local/bin/kopia-backup.sh
ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/
StandardOutput=append:/var/log/kopia-backup.log
StandardError=append:/var/log/kopia-backup.log
```

### Change 3 — Add `kopia-backup` to `services.yaml` and regenerate sudoers

Add to the backup domain in `/etc/dc1/services.yaml`:

```yaml
  - id: kopia-backup
    name: "Kopia Daily Backup"
    domain: backup
    unit: kopia-backup.service
    port: null
    url: null
    description: "Daily snapshot job — triggered by timer or Backup Now button"
    enabled_at_boot: false
```

Then regenerate **only** the sudoers file — do not re-run the full `task8-portal-service.sh`, as that script also rewrites and restarts `dc1-portal.service`, causing a portal outage. Instead, run just the sudoers portion:

```bash
python3 - << 'EOF'
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
units = [s['unit'] for s in data['services'] if s.get('unit') and s['unit'] not in (None, 'None', 'null')]
for u in units:
    for action in ['start', 'stop', 'restart']:
        print(f"charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl {action} {u}")
EOF
```

Pipe the output to `sudo tee /etc/sudoers.d/dc1-portal`, set `440`, and validate with `sudo visudo -c -f /etc/sudoers.d/dc1-portal`.

### Change 4 — Reload and restart

```
sudo systemctl daemon-reload
sudo systemctl restart kopia-server.service
```

`daemon-reload` is required to pick up the edits to **both** `kopia-backup.service` (Change 2) and for systemd to re-evaluate `kopia-server.service`'s restart state. Restarting `kopia-server.service` clears the 165-restart counter and starts fresh now that the repo is readable.

### Change 5 — Add logrotate for `/var/log/kopia-backup.log`

Create `/etc/logrotate.d/kopia-backup`:

```
/var/log/kopia-backup.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
}
```

### Verification

1. `systemctl status kopia-server.service` → `active (running)`
2. `kopia repository status` (as charles) → exits 0
3. Web UI Backup Now → `POST /api/kopia/backup-now` → `{"status": "started"}`
4. `sudo systemctl start kopia-backup.service` → service starts; wait for completion with `journalctl -fu kopia-backup.service`
5. Confirm backup completed: `tail /var/log/kopia-backup.log` shows "COMPLETED SUCCESSFULLY" or "COMPLETED WITH FAILURES"
6. After backup completes: `ls -la /mnt/backups/kopia-repo/x/n0_/` → all files owned by `charles:charles` (confirms `ExecStopPost` fired)

### Note on timer catch-up

`kopia-backup.timer` has `Persistent=true`. If the scheduled 02:00 window was missed while the server was in its restart loop, the timer may fire the backup immediately after `daemon-reload`. This is harmless — a spurious backup run is safe.

---

## What is not changing

- No portal application code changes — `/api/kopia/backup-now` is correct.
- `kopia-server.service` — already correctly configured with `User=charles`.
- `kopia-backup.sh` script — no changes.
- `kopia-backup.timer` — no changes.
- `Environment=HOME=/home/charles` is **not** added to `kopia-backup.service` — the backup script has been running successfully as root without it (confirmed by the charles-owned blobs from 2026-03-24 11:18), so kopia resolves the config correctly in the root environment. Adding it is unnecessary.

---

## Alternatives Considered

**Run backup as `User=charles`:** Would break system-path backups (`/etc`, `/opt`, `/business`) that require root read access. Rejected.

**Run kopia-server as root:** Security regression for a process with broad filesystem access and a web UI. Rejected.

**Periodic repair cron instead of `ExecStartPost`:** More complex, delays the fix, could miss edge cases. Rejected.
