# Kopia Backup Ownership Fix — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix `kopia-server.service` restart loop and make the web UI "Backup Now" button work end-to-end.

**Architecture:** Three independent fixes applied in sequence: (1) one-time ownership repair on the kopia repo, (2) systemd unit edit to prevent recurrence via `ExecStopPost` chown, (3) sudoers entry for `kopia-backup.service` so the portal can trigger it. Logrotate added as housekeeping.

**Tech Stack:** systemd, sudoers, logrotate, YAML (`/etc/dc1/services.yaml`)

---

### Task 1: Repair repo ownership

Root-owned blobs in `/mnt/backups/kopia-repo/` are preventing `kopia repository status` from succeeding, blocking the server from starting.

**Files:**
- No files in the repo — live system command only

- [ ] **Step 1: Confirm the broken state**

```bash
kopia repository status
```

Expected: exits 1 with `permission denied` on a file in `/mnt/backups/kopia-repo/x/n0_/`

- [ ] **Step 2: Confirm kopia-server is in restart loop**

```bash
systemctl status kopia-server.service
```

Expected: `activating (start-pre)`, restart counter > 0

- [ ] **Step 3: Fix ownership**

```bash
sudo chown -R charles:charles /mnt/backups/kopia-repo/
```

- [ ] **Step 4: Verify all files in repo are now owned by charles**

```bash
find /mnt/backups/kopia-repo/ -not -user charles -not -user root 2>/dev/null
sudo find /mnt/backups/kopia-repo/ -user root
```

Expected: both commands return no output (no root-owned files remain)

- [ ] **Step 5: Verify kopia repository status now succeeds**

```bash
kopia repository status
```

Expected: exits 0, prints repository details

---

### Task 2: Edit `kopia-backup.service` — add `ExecStopPost`

Prevents recurrence: after every backup run (successful or failed), chown repairs the repo. `ExecStopPost` fires regardless of exit code — unlike `ExecStartPost`, which is skipped on failure.

**Files:**
- Modify: `/etc/systemd/system/kopia-backup.service`

- [ ] **Step 1: Open the service file**

```bash
sudo nano /etc/systemd/system/kopia-backup.service
```

- [ ] **Step 2: Add `ExecStopPost` line**

The file currently reads:

```ini
[Unit]
Description=Kopia Daily Backup
After=mnt-backups.mount kopia-server.service
Wants=mnt-backups.mount

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kopia-backup.sh
StandardOutput=append:/var/log/kopia-backup.log
StandardError=append:/var/log/kopia-backup.log
```

Add one line to `[Service]` so it becomes:

```ini
[Unit]
Description=Kopia Daily Backup
After=mnt-backups.mount kopia-server.service
Wants=mnt-backups.mount

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kopia-backup.sh
ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/
StandardOutput=append:/var/log/kopia-backup.log
StandardError=append:/var/log/kopia-backup.log
```

- [ ] **Step 3: Verify the edit looks correct**

```bash
systemctl cat kopia-backup.service
```

Expected: output includes `ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/`

---

### Task 3: Add `kopia-backup` to `services.yaml` and regenerate sudoers

The portal calls `sudo systemctl start kopia-backup.service`. That sudo rule has never existed — it must be added. The sudoers file is auto-generated from `/etc/dc1/services.yaml`.

**Files:**
- Modify: `/etc/dc1/services.yaml`
- Modify: `/etc/sudoers.d/dc1-portal` (via script, not directly)

- [ ] **Step 1: Add `kopia-backup` entry to services.yaml**

Open `/etc/dc1/services.yaml` and add the following entry in the `# ── Backup ───` section, after the `kopia-server` entry:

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

- [ ] **Step 2: Verify the YAML parses correctly**

```bash
python3 -c "import yaml; data=yaml.safe_load(open('/etc/dc1/services.yaml')); print([s['id'] for s in data['services']])"
```

Expected: list includes `kopia-backup`

- [ ] **Step 3: Preview the new sudoers content**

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

Expected: output includes lines for `kopia-backup.service` and all previously-existing units. Review that nothing is missing.

- [ ] **Step 4: Write the new sudoers file**

```bash
python3 - << 'EOF' | sudo tee /etc/sudoers.d/dc1-portal > /dev/null
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
units = [s['unit'] for s in data['services'] if s.get('unit') and s['unit'] not in (None, 'None', 'null')]
for u in units:
    for action in ['start', 'stop', 'restart']:
        print(f"charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl {action} {u}")
EOF
```

- [ ] **Step 5: Set correct permissions and validate syntax**

```bash
sudo chmod 440 /etc/sudoers.d/dc1-portal
sudo visudo -c -f /etc/sudoers.d/dc1-portal
```

Expected: `sudo visudo` prints `/etc/sudoers.d/dc1-portal: parsed OK`

- [ ] **Step 6: Verify the sudo rule was written correctly**

```bash
sudo -l | grep kopia-backup
```

Expected: output includes lines for `start`, `stop`, `restart` on `kopia-backup.service`

---

### Task 4: Reload systemd and restart kopia-server

Applies the `kopia-backup.service` edit and clears the restart loop on `kopia-server.service`.

**Files:**
- No file changes — live system commands only

> **Note:** `kopia-backup.timer` has `Persistent=true`. After `daemon-reload`, if the 02:00 scheduled window was missed during the restart loop, the timer may immediately trigger a backup run. This is harmless.

- [ ] **Step 1: Reload systemd to pick up the service file edit**

```bash
sudo systemctl daemon-reload
```

- [ ] **Step 2: Restart kopia-server**

```bash
sudo systemctl restart kopia-server.service
```

- [ ] **Step 3: Confirm kopia-server is now running**

```bash
systemctl status kopia-server.service
```

Expected: `active (running)` — not `activating`, not `failed`

- [ ] **Step 4: Confirm kopia repository is accessible**

```bash
kopia repository status
```

Expected: exits 0

---

### Task 5: Add logrotate config

`/var/log/kopia-backup.log` has no rotation policy and grows unbounded at daily runs.

**Files:**
- Create: `/etc/logrotate.d/kopia-backup`

- [ ] **Step 1: Create the logrotate config**

```bash
sudo tee /etc/logrotate.d/kopia-backup > /dev/null << 'EOF'
/var/log/kopia-backup.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
}
EOF
```

- [ ] **Step 2: Verify logrotate accepts the config**

```bash
sudo logrotate --debug /etc/logrotate.d/kopia-backup
```

Expected: no errors; output shows it would rotate `/var/log/kopia-backup.log`

---

### Task 6: End-to-end verification

- [ ] **Step 1: Confirm kopia-server is running**

```bash
systemctl status kopia-server.service
```

Expected: `active (running)`

- [ ] **Step 2: Trigger backup via the portal API**

```bash
curl -s -X POST -c /tmp/kopia-cookies.txt \
  -d "password=$(grep PORTAL_PASSWORD /etc/dc1/portal.env | cut -d= -f2-)" \
  http://localhost:8500/login > /dev/null

curl -s -X POST -b /tmp/kopia-cookies.txt \
  http://localhost:8500/api/kopia/backup-now
```

Expected: `{"status":"started"}`

- [ ] **Step 3: Wait for backup to complete and check the log**

```bash
journalctl -u kopia-backup.service -f --no-pager
```

Follow in real time — Ctrl-C once you see "COMPLETED SUCCESSFULLY" or "COMPLETED WITH FAILURES" in the output. Either is acceptable; confirms the job ran to completion, not just that it started.

- [ ] **Step 4: Confirm ExecStopPost fired — all repo files owned by charles**

```bash
sudo find /mnt/backups/kopia-repo/ -user root
```

Expected: no output (no root-owned files)

- [ ] **Step 5: Commit the services.yaml change**

```bash
cd /home/charles/projects/unsloth
git add -p  # review changes
git commit -m "fix: add kopia-backup to services manifest for sudoers generation"
```

---

### Summary of files changed

| File | Change |
|---|---|
| `/mnt/backups/kopia-repo/` | `chown -R charles:charles` (one-time repair) |
| `/etc/systemd/system/kopia-backup.service` | Add `ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/` |
| `/etc/dc1/services.yaml` | Add `kopia-backup` entry in backup domain |
| `/etc/sudoers.d/dc1-portal` | Regenerated — now includes `kopia-backup.service` rules |
| `/etc/logrotate.d/kopia-backup` | New file — weekly rotation, 8 weeks retention |
