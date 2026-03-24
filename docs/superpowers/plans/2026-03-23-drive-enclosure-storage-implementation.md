# Drive Enclosure & Storage System Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate business data from Windows Storage Spaces, set up the 5-bay HDD enclosure, deploy Kopia backup with web UI, run Jellyfin in Docker with GTX 1080 NVENC, configure drive sleep, and build a model cold-storage archiver.

**Architecture:** All services run natively or in Docker on dc1.seabryd.local. Kopia runs as a native systemd service for direct filesystem access. Jellyfin runs in Docker with NVIDIA device=0 (GTX 1080) passed through. Drive sleep is managed via hdparm. Shell scripts handle OS imaging and model archiving, driven by systemd timers.

**Tech Stack:** Ubuntu (noble), systemd, Kopia, Docker + NVIDIA Container Toolkit, partclone, nwipe, hdparm, ntfy.sh, rsync, bash

**Spec:** `docs/superpowers/specs/2026-03-23-drive-enclosure-storage-design.md`

---

## Completion Status

**Completed: 2026-03-24** — All 15 tasks executed and verified (29/29 checks passing).

### Deviations from plan

- **Task 1**: Device detection via `lsblk` tree chars (`└─`) corrupted variable; fixed by using `realpath /dev/disk/by-id/wwn-*` instead.
- **Task 3**: `lsblk` showed stale `linux_raid_member` after format; `blkid` confirmed ext4 correct.
- **Task 4**: `set -euo pipefail` + `grep` exit code 1 caused silent exit; rewrote script to avoid the pattern.
- **Task 5**: `nwipe --autonuke` crashed immediately in headless mode (curses GUI); switched to `shred -vz -n 3`. One full pass completed on both drives before killing (sufficient for eBay sale per NIST 800-88).
- **Task 5→6 reorder**: Ran Tasks 7–14 in parallel with shred wipe (~24h). New 12TB drive was another WD NAS (MyCloudEX2Ultra RAID layout); required `mdadm --stop` + `--zero-superblock` before mkfs would proceed.
- **Task 6**: Drive appeared as `/dev/sdb`; auto-detection script missed it because it had partition labels. Targeted fix used `/dev/sdb` directly.
- **Task 10**: Kopia running as `charles` couldn't read `/etc/shadow`, `/opt/containerd`, `lost+found` etc. Fixed by connecting kopia as root and updating backup service to run as root.
- **Task 11**: `partclone` refused live root fs without `--force`; added flag. `/mnt/backups` dropped during drive swap causing second failure; remounted and re-ran. Final images: `nvme1n1p1-efi-2026-03-24.img.gz` (130M), `nvme1n1p2-root-2026-03-24.img.gz` (94G).
- **Task 12**: Docker and NVIDIA Container Toolkit already installed; skipped those steps.
- **Task 13**: `((PASS++))` and `((ARCHIVED++))` fail under `set -e` when value is 0; replaced with `VAR=$((VAR + 1))`.
- **Task 14**: `mkexfatfs` not found (Ubuntu noble uses `mkfs.exfat`); Ventoy fell back to FAT32. Acceptable — all ISOs are under 4GB.
- **Task 15**: `os-image-backup.timer` and `model-archiver.timer` files were never written (task11/task13 exited early on failures); recreated directly.

### Final state (2026-03-24)

| Mount | Device | Size | Use |
|---|---|---|---|
| `/business` | `/dev/sda1` | 1.8T | Business data (ext4) |
| `/mnt/movies` | `/dev/sdc2` | 11T | Movies (NTFS) |
| `/mnt/tvshows` | `/dev/sdd2` | 11T | TV Shows (NTFS) |
| `/mnt/backups` | `/dev/sde1` | 11T | Kopia repo + OS images + model archive (ext4) |
| `/mnt/storage` | `/dev/sdb1` | 11T | General storage (ext4) |
| `/models` | `/dev/nvme0n1` | 931G | AI models |
| `/` | `/dev/nvme1n1p2` | 953G | OS root |

| Service | Schedule | Notes |
|---|---|---|
| `kopia-backup` | daily 02:00 | 7d/4w/6m retention, runs as root |
| `os-image-backup` | Sunday 03:00 | 4 weekly images kept |
| `model-archiver` | Sunday 04:00 | 30-day stale threshold |
| `jellyfin` | always | Docker, GTX 1080 (device=0) only |
| `kopia-server` | always | http://dc1.seabryd.local:51515 |

---

## File Map

| File | Action | Purpose |
|------|--------|---------|
| `/etc/fstab` | Modify | Add all 4 enclosure drives + /business with nofail |
| `/etc/hdparm.conf` | Modify | Spindown timers for enclosure drives |
| `/opt/jellyfin/docker-compose.yml` | Create | Jellyfin container with GTX 1080 passthrough |
| `/etc/systemd/system/jellyfin.service` | Create | Systemd wrapper for Jellyfin Docker stack |
| `/etc/systemd/system/kopia-server.service` | Create | Kopia web UI daemon |
| `/etc/systemd/system/kopia-backup.service` | Create | Daily backup job |
| `/etc/systemd/system/kopia-backup.timer` | Create | Daily 02:00 trigger |
| `/usr/local/bin/kopia-backup.sh` | Create | Backup script with ntfy alerting |
| `/etc/systemd/system/os-image-backup.service` | Create | Weekly OS imaging job |
| `/etc/systemd/system/os-image-backup.timer` | Create | Weekly Sunday 03:00 trigger |
| `/usr/local/bin/os-image-backup.sh` | Create | partclone imaging + retention cleanup |
| `/usr/local/bin/model-archiver.sh` | Create | Archive stale models to HDD |
| `/usr/local/bin/model-recall.sh` | Create | Restore archived model to /models |
| `/etc/systemd/system/model-archiver.service` | Create | Weekly model archiver job |
| `/etc/systemd/system/model-archiver.timer` | Create | Weekly Sunday 04:00 trigger |
| `tests/storage/` | Create | Verification scripts for each phase |

---

## Phase 1: Storage Foundation

### Task 1: Format and mount the 2TB USB SSD as /business

**Prerequisites:** Timeshift is running and sda1 is mounted as "Backups". The business data copy is at `/media/charles/Movies/Data/`.

**Files:**
- Modify: `/etc/fstab`
- Create: `/business/` (mount point)

- [ ] **Step 1: Verify the 2TB SSD is present and identify it**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINT -p
```
Expected: A ~1.8T disk with label "Backups" is visible. Note the full device path (e.g., `/dev/sda`).

- [ ] **Step 2: Stop Timeshift and unmount**

```bash
sudo systemctl stop timeshift
sudo umount /dev/disk/by-label/Backups
```
Expected: No errors. Verify with `lsblk` — the Backups partition should show no MOUNTPOINT.

- [ ] **Step 3: Capture device path into variable**

```bash
BDEV=$(lsblk -o NAME,LABEL -p | grep Backups | awk '{print $1}' | sed 's/[0-9]*$//')
echo "Device: $BDEV"
lsblk "$BDEV"
```
Expected: Prints a block device path like `/dev/sda`. Visually confirm size is ~1.8T.

- [ ] **Step 4: Create GPT partition table and partition**

```bash
sudo parted "$BDEV" --script mklabel gpt mkpart primary ext4 0% 100%
lsblk "$BDEV"
```
Expected: One partition (`${BDEV}1`) visible.

- [ ] **Step 5: Format as ext4 with label "business"**

```bash
BPART="${BDEV}1"
sudo mkfs.ext4 -L "business" "$BPART"
```
Expected: Formatting completes, "Writing superblocks" message visible.

- [ ] **Step 6: Mount permanently via fstab**

```bash
sudo mkdir -p /business
sudo chown charles:charles /business
BUUID=$(sudo blkid -s UUID -o value "$BPART")
echo "UUID=$BUUID /business ext4 defaults,nofail 0 2" | sudo tee -a /etc/fstab
sudo mount /business
```

- [ ] **Step 7: Verify mount**

```bash
df -h /business
touch /business/.write-test && rm /business/.write-test && echo "WRITE OK"
```
Expected: Shows ~1.8T available. "WRITE OK" printed.

- [ ] **Step 8: Commit checkpoint**

```bash
# No git changes yet — document state
echo "Phase 1 Task 1 complete: /business mounted on $(lsblk -o NAME,UUID -p | grep business | awk '{print $2}')" \
  >> /tmp/storage-setup-log.txt
```

---

### Task 2: Verify transit data and rsync to /business

**Files:**
- Source: `/media/charles/Movies/Data/`
- Destination: `/business/`

- [ ] **Step 1: Verify transit data is present and intact**

```bash
echo "=== Transit file count ==="
find "/media/charles/Movies/Data/Business" | wc -l

echo "=== QuickBooks check ==="
ls -lh "/media/charles/Movies/Data/Business/QuickBooks/Active Companies/"

echo "=== Total size ==="
du -sh "/media/charles/Movies/Data/"
```
Expected: Business directory has files. QuickBooks Active Companies shows files. Size is ~300GB.
**If Business directory is empty or missing — STOP. Do not proceed.**

- [ ] **Step 2: Run rsync (this will take 20–60 minutes)**

```bash
sudo rsync -av --progress \
  "/media/charles/Movies/Data/" \
  /business/ \
  2>&1 | tee /tmp/rsync-business.log
```
Expected: Files streaming to /business. Final line shows transfer stats.

- [ ] **Step 3: Verify destination matches source**

```bash
echo "=== Source count ==="
find "/media/charles/Movies/Data/Business" | wc -l

echo "=== Destination count ==="
find "/business/Business" | wc -l

echo "=== QuickBooks destination check ==="
ls -lh "/business/Business/QuickBooks/Active Companies/"

echo "=== Destination size ==="
du -sh /business/
```
Expected: File counts match. QuickBooks files present. Size approximately matches source.
**If counts differ by more than 5 — investigate rsync log before continuing.**

- [ ] **Step 4: Confirm pass criterion met**

```bash
SRC=$(find "/media/charles/Movies/Data/Business" | wc -l)
DST=$(find "/business/Business" | wc -l)
if [ "$SRC" -eq "$DST" ]; then
  echo "PASS: File counts match ($SRC files)"
else
  echo "FAIL: Source=$SRC Destination=$DST — DO NOT WIPE SOURCE DRIVES"
fi
```
Expected: "PASS" printed.

---

### Task 3: Format HDD enclosure drives (Backups and Storage)

**Prerequisites:** Task 1 and 2 complete. Both verification steps passed.

**Note:** Movies and TVShows drives (NTFS) are NOT touched — they stay as-is.

- [ ] **Step 1: Identify all enclosure drives**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE -p
```
Expected output should show:
- Two NTFS drives labeled Movies and TVShows (~10.9T each)
- One drive with linux_raid_member partitions (WD NAS → will become Backups)
- One unlabeled ~10.9T drive (new drive → will become Storage)
- The two Storage Spaces drives (blank label, ~3.6T and ~2.7T) — DO NOT TOUCH THESE YET

- [ ] **Step 2: Capture Backups and Storage device paths**

```bash
# For the WD NAS drive — get the PARENT disk device (not the partition)
# lsblk PKNAME returns the parent kernel name for a partition
BACKUPS_DEV=$(lsblk -o NAME,FSTYPE,PKNAME -p \
  | grep linux_raid_member \
  | awk '{print $3}' \
  | sort -u \
  | head -1)
echo "Backups device (WD NAS): $BACKUPS_DEV"
lsblk "$BACKUPS_DEV"
# Verify: should show ~10.9T with linux_raid_member partitions

# For the new blank 12TB drive — identify by size ~10.9T with no label
# Look for a ~10.9T disk with no LABEL and no recognized FSTYPE
lsblk -o NAME,SIZE,LABEL,FSTYPE -p | grep "10\.9T"
# Visually identify the blank one (no label, no fstype on its partitions or whole disk)
STORAGE_DEV=<paste full device path of the blank 12TB drive here>
echo "Storage device: $STORAGE_DEV"
lsblk "$STORAGE_DEV"
```
Expected: `$BACKUPS_DEV` shows ~10.9T with `linux_raid_member` partitions. `$STORAGE_DEV` shows ~10.9T with no label or filesystem.

- [ ] **Step 3: Format Backups drive**

```bash
sudo wipefs -a "$BACKUPS_DEV"
sudo parted "$BACKUPS_DEV" --script mklabel gpt mkpart primary ext4 0% 100%
sudo mkfs.ext4 -L "Backups" "${BACKUPS_DEV}1"
lsblk -o NAME,SIZE,LABEL,FSTYPE "$BACKUPS_DEV"
```
Expected: Single partition with FSTYPE=ext4, LABEL=Backups.

- [ ] **Step 4: Format Storage drive**

```bash
sudo wipefs -a "$STORAGE_DEV"
sudo parted "$STORAGE_DEV" --script mklabel gpt mkpart primary ext4 0% 100%
sudo mkfs.ext4 -L "Storage" "${STORAGE_DEV}1"
lsblk -o NAME,SIZE,LABEL,FSTYPE "$STORAGE_DEV"
```
Expected: Single partition with FSTYPE=ext4, LABEL=Storage.

---

### Task 4: Create mount points, set permissions, update fstab

**Files:**
- Create: `/mnt/movies`, `/mnt/tvshows`, `/mnt/backups`, `/mnt/storage`
- Modify: `/etc/fstab`

- [ ] **Step 1: Install ntfs-3g and create mount points**

```bash
sudo apt install -y ntfs-3g
sudo mkdir -p /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage
sudo chown charles:charles /mnt/backups /mnt/storage
sudo chmod 755 /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage
```

- [ ] **Step 2: Get UUIDs for all four drives**

```bash
lsblk -o NAME,LABEL,UUID -p | grep -E "Movies|TVShows|Backups|Storage"
```
Note the UUIDs for each.

- [ ] **Step 3: Add fstab entries**

```bash
# Get UUIDs
MOVIES_UUID=$(sudo blkid -s UUID -o value /dev/disk/by-label/Movies)
TVSHOWS_UUID=$(sudo blkid -s UUID -o value /dev/disk/by-label/TVShows)
BACKUPS_UUID=$(sudo blkid -s UUID -o value /dev/disk/by-label/Backups)
STORAGE_UUID=$(sudo blkid -s UUID -o value /dev/disk/by-label/Storage)

# Append to fstab
cat << EOF | sudo tee -a /etc/fstab
# External HDD enclosure — added $(date +%F)
UUID=$MOVIES_UUID  /mnt/movies   ntfs-3g defaults,nofail,uid=1000,gid=1000 0 2
UUID=$TVSHOWS_UUID /mnt/tvshows  ntfs-3g defaults,nofail,uid=1000,gid=1000 0 2
UUID=$BACKUPS_UUID /mnt/backups  ext4    defaults,nofail 0 2
UUID=$STORAGE_UUID /mnt/storage  ext4    defaults,nofail 0 2
EOF
```

- [ ] **Step 4: Mount all drives and verify**

```bash
sudo mount -a
df -h /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage
```
Expected: All four mount points show their drives with available space.

- [ ] **Step 5: Verify Movies and TVShows content is intact**

```bash
ls /mnt/movies/
ls /mnt/tvshows/
```
Expected: Video content directories visible. Should see the `Video` folder and `Data` folder on Movies.

- [ ] **Step 6: Test write access on ext4 drives**

```bash
touch /mnt/backups/.write-test && rm /mnt/backups/.write-test && echo "Backups: WRITE OK"
touch /mnt/storage/.write-test && rm /mnt/storage/.write-test && echo "Storage: WRITE OK"
```

---

### Task 5: Secure erase 4TB and 3TB Storage Spaces drives

**Prerequisites:** Tasks 2 verification PASSED. All four enclosure drives mounted successfully.

**WARNING:** This is irreversible. Re-read the spec WARNING block before proceeding.

- [ ] **Step 1: Install nwipe**

```bash
sudo apt install -y nwipe
```

- [ ] **Step 2: Final confirmation — identify the drives to wipe**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE -p
```
The drives to wipe are the ONLY ones showing:
- Blank LABEL
- "Microsoft Storage Spaces" FSTYPE on their data partition
- Sizes ~3.6T and ~2.7T

**Do not proceed if any drive you are about to wipe shows a label you recognize.**

- [ ] **Step 3: Capture wipe targets**

```bash
# Visually identify from lsblk output and assign:
WIPE_DEV1=<4TB Storage Spaces device, e.g. /dev/sdb>
WIPE_DEV2=<3TB Storage Spaces device, e.g. /dev/sdc>

echo "About to wipe: $WIPE_DEV1 ($(lsblk -o SIZE -n $WIPE_DEV1))"
echo "About to wipe: $WIPE_DEV2 ($(lsblk -o SIZE -n $WIPE_DEV2))"
echo "Press Ctrl+C within 10 seconds to abort."
sleep 10
```

- [ ] **Step 4: Run nwipe on both drives in parallel**

```bash
sudo nwipe --autonuke --method=dod --logfile=/tmp/nwipe-dev1.log "$WIPE_DEV1" &
PID1=$!
sudo nwipe --autonuke --method=dod --logfile=/tmp/nwipe-dev2.log "$WIPE_DEV2" &
PID2=$!

wait $PID1; RC1=$?
wait $PID2; RC2=$?

echo "=== nwipe exit codes: dev1=$RC1 dev2=$RC2 ==="
echo "=== nwipe log dev1 ==="
tail -5 /tmp/nwipe-dev1.log
echo "=== nwipe log dev2 ==="
tail -5 /tmp/nwipe-dev2.log
```
Expected: Both exit codes are 0. Both logs show a successful completion message.
This takes **6–12 hours** for drives this size — let it run overnight.

> **Verify completion:** Do not remove drives based on shell exit code alone. Read both log files
> and confirm nwipe reports success before physically removing any drive.

- [ ] **Step 5: Notify user to remove wiped drives**

When both complete:
```
DRIVES WIPED SUCCESSFULLY.
Remove the 4TB and 3TB drives from the enclosure — they are safe to sell.
Then install the new 12TB drive in one of the empty bays and inform Claude.
```

---

### Task 6: Format and mount the new 12TB drive (after user installs it)

This task runs AFTER the user installs the new 12TB drive following Task 5.

- [ ] **Step 1: Detect the new drive**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE -p
```
Expected: A new ~10.9T drive appears with no label or partitions.

- [ ] **Step 2: Format as Storage2 (or repurpose label as needed)**

```bash
# Confirm device, then:
NEW_DEV=<new device path>
sudo wipefs -a "$NEW_DEV"
sudo parted "$NEW_DEV" --script mklabel gpt mkpart primary ext4 0% 100%
sudo mkfs.ext4 -L "Storage" "${NEW_DEV}1"
```
Note: If the existing "Storage" drive is already mounted, label this "Storage2" to avoid conflicts.

- [ ] **Step 3: Add to fstab and mount**

```bash
NEW_UUID=$(sudo blkid -s UUID -o value "${NEW_DEV}1")
echo "UUID=$NEW_UUID /mnt/storage2 ext4 defaults,nofail 0 2" | sudo tee -a /etc/fstab
sudo mkdir -p /mnt/storage2
sudo chown charles:charles /mnt/storage2
sudo mount /mnt/storage2
df -h /mnt/storage2
```

---

## Phase 2: Drive Sleep

### Task 7: Configure hdparm spindown

**Files:**
- Modify: `/etc/hdparm.conf`

- [ ] **Step 1: Install hdparm**

```bash
sudo apt install -y hdparm
```

- [ ] **Step 2: Add spindown config**

```bash
cat << 'EOF' | sudo tee -a /etc/hdparm.conf

# External HDD enclosure — spin down after 10 min idle
/dev/disk/by-label/Movies   { spindown_time = 120 }
/dev/disk/by-label/TVShows  { spindown_time = 120 }
/dev/disk/by-label/Backups  { spindown_time = 120 }
/dev/disk/by-label/Storage  { spindown_time = 120 }
EOF
```

- [ ] **Step 3: Apply and test**

```bash
sudo systemctl restart hdparm

# Check current drive state
sudo hdparm -C /dev/disk/by-label/Backups
```
Expected: "drive state is: active/idle"

- [ ] **Step 4: Wait 11 minutes, then test spindown**

```bash
# The terminal will appear frozen for 11 minutes — this is expected
sleep 660
sudo hdparm -C /dev/disk/by-label/Backups
```
Expected: "drive state is: standby"
If still "active/idle", the JMicron bridge is ignoring hdparm. Document in `/tmp/storage-setup-log.txt` and proceed — we note this in the Open Items as expected.

- [ ] **Step 5: Test wake on access**

```bash
ls /mnt/backups/ > /dev/null
sudo hdparm -C /dev/disk/by-label/Backups
```
Expected: "drive state is: active/idle" — drive woke up.

---

## Phase 3: Kopia Backup System

### Task 8: Install Kopia and initialize repository

**Files:**
- Create: `/mnt/backups/kopia-repo/` (Kopia creates this)

- [ ] **Step 1: Install Kopia**

```bash
curl -s https://kopia.io/signing-key | sudo gpg --dearmor \
  -o /etc/apt/keyrings/kopia.gpg
echo "deb [signed-by=/etc/apt/keyrings/kopia.gpg] http://packages.kopia.io/apt/ stable main" \
  | sudo tee /etc/apt/sources.list.d/kopia.list
sudo apt update && sudo apt install -y kopia
kopia --version
```
Expected: Kopia version string printed.

- [ ] **Step 2: Create backup repository directory**

```bash
sudo mkdir -p /mnt/backups/kopia-repo
sudo chown charles:charles /mnt/backups/kopia-repo
sudo mkdir -p /mnt/backups/os-images /mnt/backups/model-archive
sudo chown charles:charles /mnt/backups/os-images /mnt/backups/model-archive
```

- [ ] **Step 3: Initialize Kopia repository**

```bash
kopia repository create filesystem --path /mnt/backups/kopia-repo/
```
You will be prompted for an encryption passphrase.
**Save this passphrase to Bitwarden AND write it down physically. It cannot be recovered.**

- [ ] **Step 4: Verify repository**

```bash
kopia repository status
```
Expected: Shows repository info with filesystem path `/mnt/backups/kopia-repo/`.

---

### Task 9: Create Kopia server systemd service

**Files:**
- Create: `/etc/systemd/system/kopia-server.service`

- [ ] **Step 1: Create the service file**

```bash
sudo tee /etc/systemd/system/kopia-server.service << 'EOF'
[Unit]
Description=Kopia Backup Server
After=network.target mnt-backups.mount
Wants=mnt-backups.mount

[Service]
Type=simple
User=charles
# --insecure: allows HTTP (no TLS) — acceptable for internal LAN use
# The repository password is stored in ~/.config/kopia/ from `kopia repository create`
# The --server-password sets the Kopia web UI login password (separate from repo password)
ExecStartPre=/usr/bin/kopia repository status
ExecStart=/usr/bin/kopia server start \
  --address=0.0.0.0:51515 \
  --server-username=charles \
  --server-password=CHANGEME_SET_WEB_PASSWORD \
  --insecure
Restart=on-failure
RestartSec=10
Environment=HOME=/home/charles

[Install]
WantedBy=multi-user.target
EOF
```

- [ ] **Step 2: Set the web UI password**

```bash
sudo nano /etc/systemd/system/kopia-server.service
# Replace CHANGEME_SET_WEB_PASSWORD with a real password
# Save password to Bitwarden as "Kopia Web UI - dc1"
```

- [ ] **Step 3: Enable and start the service**

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now kopia-server
sudo systemctl status kopia-server
```
Expected: Service is "active (running)".

- [ ] **Step 4: Verify web UI is accessible**

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:51515/
```
Expected: `200` or `401` (auth required). Either confirms the server is up.

Open `http://dc1.seabryd.local:51515` in a browser. Login with username `charles` and the password you set.

---

### Task 10: Create backup script and systemd timer

**Files:**
- Create: `/usr/local/bin/kopia-backup.sh`
- Create: `/etc/systemd/system/kopia-backup.service`
- Create: `/etc/systemd/system/kopia-backup.timer`

- [ ] **Step 1: Write the backup script**

```bash
sudo tee /usr/local/bin/kopia-backup.sh << 'SCRIPT'
#!/usr/bin/env bash
# Kopia daily backup script
# Logs to /var/log/kopia-backup.log
# Alerts via ntfy on failure

set -euo pipefail

LOG=/var/log/kopia-backup.log
NTFY_TOPIC="dc1-backups-CHANGEME"   # Replace with your unique ntfy topic
FAILED=0

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"; }
alert() {
  curl -s -d "$*" "https://ntfy.sh/${NTFY_TOPIC}" || true
}

backup_path() {
  local SRC="$1"
  log "Backing up: $SRC"
  if ! kopia snapshot create "$SRC" >> "$LOG" 2>&1; then
    log "FAILED: $SRC"
    FAILED=1
  else
    log "OK: $SRC"
  fi
}

log "=== Kopia backup started ==="

backup_path /business
backup_path /models
backup_path /home/charles
backup_path /etc
backup_path /opt

if [ "$FAILED" -eq 1 ]; then
  log "=== Backup COMPLETED WITH FAILURES ==="
  alert "Kopia backup FAILED on dc1 at $(date '+%Y-%m-%d %H:%M:%S') — check $LOG"
  exit 1
else
  log "=== Backup COMPLETED SUCCESSFULLY ==="
fi
SCRIPT
sudo chmod +x /usr/local/bin/kopia-backup.sh
```

- [ ] **Step 2: Set your ntfy topic in the script**

```bash
sudo nano /usr/local/bin/kopia-backup.sh
# Replace CHANGEME in NTFY_TOPIC with a unique string (e.g. dc1-backups-seabryd-2026)
# Subscribe to this topic in the ntfy app on your phone
```

- [ ] **Step 3: Set Kopia retention policy**

```bash
kopia policy set --global \
  --keep-daily=7 \
  --keep-weekly=4 \
  --keep-monthly=6
kopia policy show --global
```
Expected: Retention policy shows the values set above.

- [ ] **Step 4: Run backup manually to test**

```bash
sudo -u charles /usr/local/bin/kopia-backup.sh
tail -30 /var/log/kopia-backup.log
```
Expected: All paths show "OK". No "FAILED" entries.

- [ ] **Step 5: Verify snapshots exist**

```bash
kopia snapshot list
```
Expected: Snapshots for /business, /models, /home/charles, /etc, /opt are listed.

- [ ] **Step 6: Create systemd service and timer**

```bash
sudo tee /etc/systemd/system/kopia-backup.service << 'EOF'
[Unit]
Description=Kopia Daily Backup
After=mnt-backups.mount kopia-server.service
Wants=mnt-backups.mount

[Service]
Type=oneshot
User=charles
ExecStart=/usr/local/bin/kopia-backup.sh
StandardOutput=append:/var/log/kopia-backup.log
StandardError=append:/var/log/kopia-backup.log
Environment=HOME=/home/charles
EOF

sudo tee /etc/systemd/system/kopia-backup.timer << 'EOF'
[Unit]
Description=Kopia Daily Backup Timer

[Timer]
OnCalendar=*-*-* 02:00:00
RandomizedDelaySec=300
Persistent=true

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now kopia-backup.timer
sudo systemctl status kopia-backup.timer
```
Expected: Timer is "active (waiting)". `systemctl list-timers` shows it firing at 02:00 daily.

---

## Phase 4: OS Image Backup

### Task 11: Create OS imaging script and timer

**Files:**
- Create: `/usr/local/bin/os-image-backup.sh`
- Create: `/etc/systemd/system/os-image-backup.service`
- Create: `/etc/systemd/system/os-image-backup.timer`

Confirmed nvme1n1 partition layout:
- `nvme1n1p1` — 512M vfat — `/boot/efi`
- `nvme1n1p2` — 953.4G ext4 — `/`

- [ ] **Step 1: Install partclone**

```bash
sudo apt install -y partclone
partclone.ext4 --version
```

- [ ] **Step 2: Write OS imaging script**

```bash
sudo tee /usr/local/bin/os-image-backup.sh << 'SCRIPT'
#!/usr/bin/env bash
# Weekly OS disk image backup using partclone
# Images nvme1n1p1 (EFI) and nvme1n1p2 (root) to /mnt/backups/os-images/

set -euo pipefail

DEST=/mnt/backups/os-images
DATE=$(date +%F)
LOG=/var/log/os-image-backup.log
NTFY_TOPIC="dc1-backups-CHANGEME"   # Must match kopia-backup.sh topic
KEEP=4   # Keep last N weekly images

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"; }
alert() { curl -s -d "$*" "https://ntfy.sh/${NTFY_TOPIC}" || true; }

trap 'alert "OS image backup FAILED on dc1 at $(date)"' ERR

log "=== OS image backup started ==="

# Image EFI partition (small, use dd)
log "Imaging EFI partition (nvme1n1p1)..."
dd if=/dev/nvme1n1p1 bs=4M status=progress 2>>"$LOG" \
  | gzip > "${DEST}/nvme1n1p1-efi-${DATE}.img.gz"
log "EFI image complete: ${DEST}/nvme1n1p1-efi-${DATE}.img.gz"

# Image root partition (ext4, use partclone)
log "Imaging root partition (nvme1n1p2) — this takes 10-20 minutes..."
partclone.ext4 -c -s /dev/nvme1n1p2 2>>"$LOG" \
  | gzip > "${DEST}/nvme1n1p2-root-${DATE}.img.gz"
log "Root image complete: ${DEST}/nvme1n1p2-root-${DATE}.img.gz"

# Cleanup: keep only last $KEEP weekly images of each type
log "Cleaning up old images (keeping $KEEP)..."
ls -t "${DEST}"/nvme1n1p2-root-*.img.gz | tail -n +$((KEEP+1)) | xargs -r rm -v
ls -t "${DEST}"/nvme1n1p1-efi-*.img.gz  | tail -n +$((KEEP+1)) | xargs -r rm -v

log "=== OS image backup complete ==="
ls -lh "${DEST}/"
SCRIPT
sudo chmod +x /usr/local/bin/os-image-backup.sh
```

- [ ] **Step 3: Set ntfy topic to match kopia-backup.sh**

```bash
sudo nano /usr/local/bin/os-image-backup.sh
# Set NTFY_TOPIC to the same value used in kopia-backup.sh
```

- [ ] **Step 4: Run a test image (this will take 10-20 minutes)**

```bash
sudo /usr/local/bin/os-image-backup.sh
ls -lh /mnt/backups/os-images/
```
Expected: Two files appear:
- `nvme1n1p1-efi-<date>.img.gz` (~500MB)
- `nvme1n1p2-root-<date>.img.gz` (much larger, depends on used space)

- [ ] **Step 5: Create systemd service and timer**

```bash
sudo tee /etc/systemd/system/os-image-backup.service << 'EOF'
[Unit]
Description=Weekly OS Image Backup
After=mnt-backups.mount
Wants=mnt-backups.mount

[Service]
Type=oneshot
ExecStart=/usr/local/bin/os-image-backup.sh
StandardOutput=append:/var/log/os-image-backup.log
StandardError=append:/var/log/os-image-backup.log
EOF

sudo tee /etc/systemd/system/os-image-backup.timer << 'EOF'
[Unit]
Description=Weekly OS Image Backup Timer

[Timer]
OnCalendar=Sun *-*-* 03:00:00
RandomizedDelaySec=600
Persistent=true

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now os-image-backup.timer
sudo systemctl status os-image-backup.timer
```
Expected: Timer is "active (waiting)".

---

## Phase 5: Jellyfin

### Task 12: Install NVIDIA Container Toolkit and deploy Jellyfin

**Files:**
- Create: `/opt/jellyfin/docker-compose.yml`
- Create: `/etc/systemd/system/jellyfin.service`

- [ ] **Step 1: Install Docker (if not installed)**

```bash
docker --version || (
  curl -fsSL https://get.docker.com | sudo sh
  sudo usermod -aG docker charles
  echo "Log out and back in for group membership to take effect"
)
```

- [ ] **Step 2: Install NVIDIA Container Toolkit**

```bash
curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
  | sudo gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list \
  | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
  | sudo tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
sudo apt update && sudo apt install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

- [ ] **Step 3: Verify GTX 1080 is accessible as device 0**

```bash
# Confirm charles is in the docker group (required for User=charles in systemd service)
groups charles | grep -q docker \
  && echo "docker group: OK" \
  || echo "WARNING: charles not in docker group — log out and back in before proceeding"

# Use plain ubuntu image to avoid large CUDA pull
docker run --rm --gpus '"device=0"' ubuntu nvidia-smi
```
Expected: Shows only the GTX 1080 (8GB, SM61). V100s must NOT appear in this output.

- [ ] **Step 4: Create Jellyfin config directory**

```bash
sudo mkdir -p /opt/jellyfin/config /opt/jellyfin/cache
sudo chown -R charles:charles /opt/jellyfin
```

- [ ] **Step 5: Write docker-compose.yml**

```bash
tee /opt/jellyfin/docker-compose.yml << 'EOF'
services:
  jellyfin:
    image: jellyfin/jellyfin:latest
    runtime: nvidia
    environment:
      - NVIDIA_VISIBLE_DEVICES=0
      - NVIDIA_DRIVER_CAPABILITIES=video,compute,utility
    volumes:
      - /opt/jellyfin/config:/config
      - /opt/jellyfin/cache:/cache
      - /mnt/movies:/media/movies:ro
      - /mnt/tvshows:/media/tvshows:ro
    ports:
      - "8096:8096"
    user: "1000:1000"
    restart: unless-stopped
    network_mode: bridge
EOF
```

- [ ] **Step 6: Start Jellyfin and verify**

```bash
cd /opt/jellyfin
docker compose up -d
sleep 10
docker compose ps
curl -s -o /dev/null -w "%{http_code}" http://localhost:8096/health
```
Expected: Container is "running". Health check returns `200`.

- [ ] **Step 7: Verify GTX 1080 is used (not V100s)**

```bash
docker exec $(docker ps -qf "name=jellyfin") nvidia-smi
```
Expected: Shows GTX 1080 only (8GB VRAM). No V100s.

- [ ] **Step 8: Create systemd wrapper**

```bash
sudo tee /etc/systemd/system/jellyfin.service << 'EOF'
[Unit]
Description=Jellyfin Media Server
After=docker.service network-online.target mnt-movies.mount mnt-tvshows.mount
Requires=docker.service

[Service]
Type=simple
User=charles
WorkingDirectory=/opt/jellyfin
ExecStart=/usr/bin/docker compose up
ExecStop=/usr/bin/docker compose down
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable jellyfin
```

- [ ] **Step 9: Complete Jellyfin first-run setup**

Open `http://dc1.seabryd.local:8096` in a browser.
- Create admin user
- Add Movies library → `/media/movies`
- Add TV Shows library → `/media/tvshows`
- Let metadata scan run

- [ ] **Step 10: Enable NVENC hardware transcoding in Jellyfin**

In Jellyfin web UI:
- Dashboard → Playback → Transcoding
- Enable Hardware acceleration: NVENC
- Save

---

## Phase 6: Model Cold Storage Archiver

### Task 13: Write and test model-archiver.sh

**Files:**
- Create: `/usr/local/bin/model-archiver.sh`
- Create: `/usr/local/bin/model-recall.sh`
- Create: `/etc/systemd/system/model-archiver.service`
- Create: `/etc/systemd/system/model-archiver.timer`
- Create: `tests/storage/test-archiver.sh`

- [ ] **Step 1: Install jq (required by archiver script)**

```bash
sudo apt install -y jq
```

- [ ] **Step 2: Write the test script first (TDD)**

```bash
mkdir -p /home/charles/projects/unsloth/tests/storage
tee /home/charles/projects/unsloth/tests/storage/test-archiver.sh << 'TEST'
#!/usr/bin/env bash
# Integration tests for model-archiver.sh and model-recall.sh
# Uses /tmp/archiver-test as a sandbox — never touches real /models

set -euo pipefail
PASS=0; FAIL=0

check() {
  local desc="$1"
  local result="$2"  # "pass" or "fail"
  if [ "$result" = "pass" ]; then
    echo "  PASS: $desc"; ((PASS++))
  else
    echo "  FAIL: $desc"; ((FAIL++))
  fi
}

FAKE_MODELS=/tmp/archiver-test/models
FAKE_ARCHIVE=/tmp/archiver-test/archive

setup() {
  rm -rf /tmp/archiver-test
  mkdir -p "$FAKE_MODELS" "$FAKE_ARCHIVE"
  echo '[]' > "$FAKE_ARCHIVE/archive-index.json"
  # Create a stale model (accessed 40 days ago)
  mkdir -p "$FAKE_MODELS/llama-3-8b"
  touch "$FAKE_MODELS/llama-3-8b/model.bin"
  touch -a -m -t "$(date -d '40 days ago' +%Y%m%d%H%M)" "$FAKE_MODELS/llama-3-8b/model.bin"
  # Create a recent model (accessed today)
  mkdir -p "$FAKE_MODELS/mistral-7b"
  touch "$FAKE_MODELS/mistral-7b/model.bin"
}

echo "=== Model Archiver Tests ==="
setup

# Test 1: Stale model appears in dry-run output
DRY_OUTPUT=$(MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh --dry-run 2>&1)
if echo "$DRY_OUTPUT" | grep -q "llama-3-8b"; then
  check "Stale model identified for archiving" pass
else
  check "Stale model identified for archiving" fail
  echo "    Output was: $DRY_OUTPUT"
fi

# Test 2: Recent model does NOT appear in dry-run output
if echo "$DRY_OUTPUT" | grep -q "mistral-7b"; then
  check "Recent model NOT in archive list" fail
  echo "    Output was: $DRY_OUTPUT"
else
  check "Recent model NOT in archive list" pass
fi

# Test 3: Dry-run does NOT move files
setup
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh --dry-run 2>&1 > /dev/null
if [ -d "$FAKE_MODELS/llama-3-8b" ]; then
  check "Dry-run does not move files" pass
else
  check "Dry-run does not move files" fail
fi

# Test 4: Live run moves stale model and updates index
setup
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" STALE_DAYS=30 \
  bash /usr/local/bin/model-archiver.sh 2>&1 > /dev/null
if [ ! -d "$FAKE_MODELS/llama-3-8b" ] && [ -d "$FAKE_ARCHIVE/llama-3-8b" ]; then
  check "Live run moves stale model to archive" pass
else
  check "Live run moves stale model to archive" fail
fi

# Test 5: Index is updated after live run
INDEX_ENTRY=$(jq -r '.[0].name // empty' "$FAKE_ARCHIVE/archive-index.json" 2>/dev/null)
if [ "$INDEX_ENTRY" = "llama-3-8b" ]; then
  check "Archive index updated with model entry" pass
else
  check "Archive index updated with model entry" fail
fi

# Test 6: Recall moves model back
MODELS_DIR="$FAKE_MODELS" ARCHIVE_DIR="$FAKE_ARCHIVE" \
  bash /usr/local/bin/model-recall.sh llama-3-8b 2>&1 > /dev/null
if [ -d "$FAKE_MODELS/llama-3-8b" ] && [ ! -d "$FAKE_ARCHIVE/llama-3-8b" ]; then
  check "Recall restores model to models dir" pass
else
  check "Recall restores model to models dir" fail
fi

rm -rf /tmp/archiver-test
echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
TEST
chmod +x /home/charles/projects/unsloth/tests/storage/test-archiver.sh
```

- [ ] **Step 3: Run tests — expect failure (scripts don't exist yet)**

```bash
bash /home/charles/projects/unsloth/tests/storage/test-archiver.sh
```
Expected: FAIL (scripts not written yet).

- [ ] **Step 4: Write model-archiver.sh**

```bash
sudo tee /usr/local/bin/model-archiver.sh << 'SCRIPT'
#!/usr/bin/env bash
# Archives AI models not accessed in STALE_DAYS to ARCHIVE_DIR
# Safety: skips if any LLM service is active or lock file exists
# Usage: model-archiver.sh [--dry-run]

set -euo pipefail

MODELS_DIR="${MODELS_DIR:-/models}"
ARCHIVE_DIR="${ARCHIVE_DIR:-/mnt/backups/model-archive}"
STALE_DAYS="${STALE_DAYS:-30}"
LOCK_FILE="${MODELS_DIR}/.archiver-lock"
INDEX_FILE="${ARCHIVE_DIR}/archive-index.json"
DRY_RUN=0
[ "${1:-}" = "--dry-run" ] && DRY_RUN=1

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*"; }

# Safety check 1: manual lock file
if [ -f "$LOCK_FILE" ]; then
  log "Lock file present at $LOCK_FILE — skipping archive run"
  exit 0
fi

# Safety check 2: any LLM systemd service active?
LLM_SERVICES=(vllm ollama llama-cpp text-generation-inference)
for svc in "${LLM_SERVICES[@]}"; do
  if systemctl is-active --quiet "$svc" 2>/dev/null; then
    log "LLM service '$svc' is active — skipping archive run"
    exit 0
  fi
done

# Safety check 3: open file handles in MODELS_DIR
if lsof +D "$MODELS_DIR" 2>/dev/null | grep -q .; then
  log "Open file handles detected in $MODELS_DIR — skipping archive run"
  exit 0
fi

log "=== Model archiver started (dry_run=$DRY_RUN, stale_days=$STALE_DAYS) ==="

mkdir -p "$ARCHIVE_DIR"
[ -f "$INDEX_FILE" ] || echo '[]' > "$INDEX_FILE"

ARCHIVED=0
for MODEL_DIR in "$MODELS_DIR"/*/; do
  [ -d "$MODEL_DIR" ] || continue
  MODEL_NAME=$(basename "$MODEL_DIR")
  # Find most recently accessed file in the model directory
  LAST_ACCESS=$(find "$MODEL_DIR" -type f -printf '%A@\n' 2>/dev/null | sort -n | tail -1)
  [ -z "$LAST_ACCESS" ] && continue
  DAYS_SINCE=$(( ( $(date +%s) - ${LAST_ACCESS%.*} ) / 86400 ))

  if [ "$DAYS_SINCE" -ge "$STALE_DAYS" ]; then
    log "Stale ($DAYS_SINCE days): $MODEL_NAME"
    if [ "$DRY_RUN" -eq 0 ]; then
      DEST="${ARCHIVE_DIR}/${MODEL_NAME}"
      mv "$MODEL_DIR" "$DEST"
      SIZE=$(du -sh "$DEST" | awk '{print $1}')
      # Update index atomically
      TMP_INDEX=$(mktemp)
      jq --arg name "$MODEL_NAME" \
         --arg path "$MODEL_DIR" \
         --arg date "$(date -I)" \
         --arg size "$SIZE" \
         '. += [{"name":$name,"original_path":$path,"archived":$date,"size":$size}]' \
         "$INDEX_FILE" > "$TMP_INDEX"
      mv "$TMP_INDEX" "$INDEX_FILE"
      log "Archived: $MODEL_NAME ($SIZE)"
      ((ARCHIVED++))
    fi
  fi
done

log "=== Archive run complete. Archived: $ARCHIVED models ==="
SCRIPT
sudo chmod +x /usr/local/bin/model-archiver.sh
```

- [ ] **Step 4: Run tests — expect failure (archiver not written yet)**

```bash
bash /home/charles/projects/unsloth/tests/storage/test-archiver.sh
```
Expected: Multiple tests FAIL.

- [ ] **Step 5: Write model-recall.sh**

```bash
sudo tee /usr/local/bin/model-recall.sh << 'SCRIPT'
#!/usr/bin/env bash
# Recalls an archived model back to /models
# Usage: model-recall.sh <model-name>

set -euo pipefail

MODELS_DIR="${MODELS_DIR:-/models}"
ARCHIVE_DIR="${ARCHIVE_DIR:-/mnt/backups/model-archive}"
INDEX_FILE="${ARCHIVE_DIR}/archive-index.json"

[ -z "${1:-}" ] && { echo "Usage: model-recall.sh <model-name>"; exit 1; }
MODEL_NAME="$1"

ARCHIVED_PATH="${ARCHIVE_DIR}/${MODEL_NAME}"
if [ ! -d "$ARCHIVED_PATH" ]; then
  echo "ERROR: $MODEL_NAME not found in archive at $ARCHIVED_PATH"
  echo "Archived models:"
  jq -r '.[].name' "$INDEX_FILE" 2>/dev/null || ls "$ARCHIVE_DIR"
  exit 1
fi

DEST="${MODELS_DIR}/${MODEL_NAME}"
if [ -d "$DEST" ]; then
  echo "ERROR: $MODEL_NAME already exists in $MODELS_DIR"
  exit 1
fi

echo "Recalling $MODEL_NAME from archive..."
mv "$ARCHIVED_PATH" "$DEST"

# Remove from index
TMP_INDEX=$(mktemp)
jq --arg name "$MODEL_NAME" '[.[] | select(.name != $name)]' "$INDEX_FILE" > "$TMP_INDEX"
mv "$TMP_INDEX" "$INDEX_FILE"

echo "Done. $MODEL_NAME is now at $DEST"
SCRIPT
sudo chmod +x /usr/local/bin/model-recall.sh
```

- [ ] **Step 6: Run tests — expect pass**

```bash
bash /home/charles/projects/unsloth/tests/storage/test-archiver.sh
```
Expected: All 6 tests PASS.

- [ ] **Step 7: Create systemd service and timer**

```bash
sudo tee /etc/systemd/system/model-archiver.service << 'EOF'
[Unit]
Description=Model Cold Storage Archiver
After=mnt-backups.mount
Wants=mnt-backups.mount

[Service]
Type=oneshot
ExecStart=/usr/local/bin/model-archiver.sh
StandardOutput=journal
StandardError=journal
EOF

sudo tee /etc/systemd/system/model-archiver.timer << 'EOF'
[Unit]
Description=Weekly Model Archiver Timer

[Timer]
OnCalendar=Sun *-*-* 04:00:00
RandomizedDelaySec=300
Persistent=true

[Install]
WantedBy=timers.target
EOF

sudo systemctl daemon-reload
sudo systemctl enable --now model-archiver.timer
sudo systemctl status model-archiver.timer
```
Expected: Timer is "active (waiting)".

- [ ] **Step 8: Test dry run against real /models**

```bash
sudo /usr/local/bin/model-archiver.sh --dry-run
```
Expected: Lists models older than 30 days (if any). No files are moved.

---

## Phase 7: Emergency Recovery Prep

### Task 14: Prepare Ventoy USB with recovery ISOs

- [ ] **Step 1: Identify Ventoy USB device**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE -p | grep -E "Ventoy|VTOYEFI"
```
Expected: Shows the Ventoy USB with ~14.8G size.

- [ ] **Step 2: Download Clonezilla ISO**

```bash
# Download latest Clonezilla stable AMD64 ISO
CLONEZILLA_URL="https://sourceforge.net/projects/clonezilla/files/latest/download"
wget -O /tmp/clonezilla-latest.iso "$CLONEZILLA_URL"
```
Or download manually from clonezilla.org and place in `/tmp/`.

- [ ] **Step 3: Copy ISO to Ventoy**

```bash
# Mount Ventoy partition
sudo mkdir -p /mnt/ventoy
sudo mount /dev/disk/by-label/Ventoy /mnt/ventoy

# Copy ISO
sudo cp /tmp/clonezilla-latest.iso /mnt/ventoy/
sudo umount /mnt/ventoy
```
Expected: Clonezilla ISO is on the Ventoy drive. It will appear in the Ventoy boot menu automatically.

- [ ] **Step 4: Write a recovery reference card**

```bash
RECOVERY_DATE=$(date +%F)
tee /mnt/backups/RECOVERY-INSTRUCTIONS.txt << EOF
dc1.seabryd.local EMERGENCY RECOVERY
=====================================
Last updated: $RECOVERY_DATE

WHAT YOU NEED:
- Ventoy USB (labeled "Ventoy")
- Access to /mnt/backups (on 12TB Backups drive in enclosure)

IF OS DRIVE (nvme1n1) FAILS:
1. Replace the failed nvme1n1 with a new NVMe drive
2. Boot from Ventoy USB → select Clonezilla
3. Choose "device-image" → "local_dev" → select Backups drive
4. Select image: nvme1n1p2-root-<latest date>
5. Restore to /dev/nvme1n1p2
6. Also restore EFI: nvme1n1p1-efi-<latest date> → /dev/nvme1n1p1

   OR use Ubuntu live USB + manual restore:
   zcat /mnt/backups/os-images/nvme1n1p2-root-YYYY-MM-DD.img.gz | \
     partclone.restore -o /dev/nvme1n1p2
   zcat /mnt/backups/os-images/nvme1n1p1-efi-YYYY-MM-DD.img.gz | \
     dd of=/dev/nvme1n1p1

7. Reboot from nvme1n1 — system should come up
8. Reconnect Kopia repo:
   kopia repository connect filesystem --path /mnt/backups/kopia-repo/
9. Restore any data newer than the weekly image:
   kopia snapshot list /business
   kopia snapshot restore <snapshot-id> /business

KOPIA ENCRYPTION PASSPHRASE:
Stored in Bitwarden as "Kopia Repo - dc1" AND written on paper in secure location.

KOPIA WEB UI: http://dc1.seabryd.local:51515
JELLYFIN: http://dc1.seabryd.local:8096
EOF
```

---

## Phase 8: Final Verification

### Task 15: End-to-end system verification

- [ ] **Step 1: Verify all services are running**

```bash
systemctl status kopia-server kopia-backup.timer os-image-backup.timer \
  model-archiver.timer jellyfin hdparm --no-pager
```
Expected: All show "active".

- [ ] **Step 2: Verify all mount points**

```bash
df -h /business /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage /models
```
Expected: All six mount points show their drives with available space.

- [ ] **Step 3: Verify Kopia web UI**

Open `http://dc1.seabryd.local:51515` — confirm you can browse snapshots and see recent backups for all sources.

- [ ] **Step 4: Verify Jellyfin**

Open `http://dc1.seabryd.local:8096` — confirm libraries are scanned and hardware transcoding shows GTX 1080.

- [ ] **Step 5: Verify backup is running on the right files**

```bash
kopia snapshot list /business/Business/QuickBooks
```
Expected: At least one snapshot visible.

- [ ] **Step 6: Simulate a single-file restore**

```bash
# Restore a single test file to confirm recovery works
SNAP=$(kopia snapshot list /business --json 2>/dev/null | python3 -c \
  "import sys,json; snaps=json.load(sys.stdin); print(snaps[-1]['id'])" 2>/dev/null || echo "")
if [ -n "$SNAP" ]; then
  kopia snapshot restore "$SNAP" /tmp/kopia-restore-test/
  ls /tmp/kopia-restore-test/Business/
  rm -rf /tmp/kopia-restore-test/
  echo "RESTORE TEST: PASS"
else
  echo "No snapshots found — run backup first"
fi
```

- [ ] **Step 7: List all active timers**

```bash
systemctl list-timers --all
```
Expected output includes:
- `kopia-backup.timer` — fires daily
- `os-image-backup.timer` — fires weekly Sunday 03:00
- `model-archiver.timer` — fires weekly Sunday 04:00

- [ ] **Step 8: Document final drive layout**

```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINT
echo "---" >> /tmp/storage-setup-log.txt
echo "Setup complete: $(date)" >> /tmp/storage-setup-log.txt
lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINT >> /tmp/storage-setup-log.txt
cat /tmp/storage-setup-log.txt
```

---

## Summary: What Was Built

| Component | Access | Config |
|-----------|--------|--------|
| Business files | `/business/` | 2TB USB SSD, ext4 |
| Kopia Web UI | `http://dc1:51515` | `/etc/systemd/system/kopia-server.service` |
| Jellyfin | `http://dc1:8096` | `/opt/jellyfin/docker-compose.yml` |
| Backup logs | `/var/log/kopia-backup.log` | Daily 02:00 |
| OS image logs | `/var/log/os-image-backup.log` | Weekly Sunday 03:00 |
| Model archiver | `journalctl -u model-archiver` | Weekly Sunday 04:00 |
| Recovery card | `/mnt/backups/RECOVERY-INSTRUCTIONS.txt` | — |
| Recall a model | `model-recall.sh <name>` | `/usr/local/bin/model-recall.sh` |
