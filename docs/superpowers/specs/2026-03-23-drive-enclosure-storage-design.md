# Drive Enclosure & Storage System Design
**Date:** 2026-03-23
**Status:** Approved
**Author:** Charles (SeaBryd AI Stack session)

---

## 1. Overview

This document specifies the design for migrating business data from a Windows Storage Spaces volume, setting up the 5-bay external HDD enclosure as a managed storage system, deploying Jellyfin via Docker with GTX 1080 hardware transcoding, implementing Kopia-based backup with web UI, and establishing a disaster recovery procedure.

---

## 2. Hardware Inventory

### Host Machine: dc1.seabryd.local
| Component | Detail |
|-----------|--------|
| CPU | AMD Threadripper 2990WX |
| RAM | 128GB DDR4 |
| GPUs | 4× V100 (devices 1-4, LLM only) + GTX 1080 (device 0, Jellyfin/display) |
| OS NVMe | nvme1n1 — 953GB — `/` |
| Models NVMe | nvme0n1 — 931GB — `/models` |
| Business SSD | 2TB USB SSD — repurposed as `/business` |

### 5-Bay External Enclosure (JMicron JMS567, USB 3.0 @ 5Gbps)
| Bay | Drive | Size | Label | Final Mount |
|-----|-------|------|-------|-------------|
| 1 | 12TB (Movies) | 10.9TB usable | Movies | `/mnt/movies` |
| 2 | 12TB (TVShows) | 10.9TB usable | TVShows | `/mnt/tvshows` |
| 3 | 12TB (WD NAS — repurposed) | 10.9TB usable | Backups | `/mnt/backups` |
| 4 | 12TB (new) | 10.9TB usable | Storage | `/mnt/storage` |
| 5 | empty | — | — | future |

**Drives being wiped and sold:** 4TB (Storage Spaces) and 3TB (Storage Spaces mirror partner).
Both receive DoD 3-pass secure erase via `nwipe` before removal.

> **WARNING — Device Name Safety Rule:** Linux assigns `/dev/sdX` names dynamically at boot based on
> detection order. Device names WILL shift depending on which drives are connected. ALWAYS run
> `lsblk -o NAME,SIZE,LABEL,FSTYPE` and confirm by label/UUID before any destructive operation.
> Never assume sdb = 4TB drive or sdb = Ventoy USB. Always verify first.

---

## 3. Business Data

### Source (one-time migration)
Data was stored in a Windows Storage Spaces mirror across the 4TB and 3TB drives. The `Data` folder
was copied to `/media/charles/Movies/Data/` (NTFS Movies drive) via a Windows 11 machine.

> **Transit Risk:** The business data currently lives at `/media/charles/Movies/Data/` on the NTFS
> drive. This is an unprotected transit location. If that drive fails before migration is verified,
> the data is lost. Execute the rsync migration immediately — do not leave data in transit for days.

### Final Location
**Mount point:** `/business` on the 2TB USB SSD
**Filesystem:** ext4
**Mount:** Permanent via `/etc/fstab` by UUID

### Folder Structure
```
/business/
├── Audio Books Library/          # Personal audiobook collection
├── Business/                     # *** HIGHEST PRIORITY ***
│   ├── Active - SeaBryd Inc/     # Active business: dev, funding, marketing, OTA,
│   │                             #   product planning, QuickBooks, technical reference
│   ├── Personal Legal Tax/       # IRS, contracts, court docs, insurance, SAFT agreements
│   ├── QuickBooks/               # Financial records (Active + Archive)
│   ├── Consulting & Training/    # Client projects, Agile/Scrum, federal/corporate clients
│   ├── Archives/                 # Historical documents
│   ├── Past Ventures/            # Crypto, marine, product/service companies
│   ├── Projects & Ideas/         # 3D, software, incubator
│   └── Vendors & Suppliers/      # All vendor files (SeaBryd, ZF, Yanmar, etc.)
├── Media/
│   ├── Boat - Jupiter Project/   # 2018–2021 boat project photos + YouTube
│   └── Personal Photos/          # 2011–2025 personal photos (irreplaceable)
├── Personal/                     # Vehicles, entertainment
└── Software Licenses/            # License keys and installers
```

---

## 4. Storage Setup Procedure (One-Time)

### Step 0 — Verify transit copy BEFORE wiping anything

Run this before any wipe. All three counts must match between source and destination.

```bash
# Count files in critical Business subdirectory on transit location
find "/media/charles/Movies/Data/Business" | wc -l

# After rsync completes, count the same on /business
find "/business/Business" | wc -l

# Spot-check QuickBooks (most critical)
ls -lh "/media/charles/Movies/Data/Business/QuickBooks/Active Companies/"
ls -lh "/business/Business/QuickBooks/Active Companies/"
```

**Pass criterion:** File counts match AND QuickBooks active files are present at destination.
**Do not proceed to Step 5 (wipe) until this passes.**

### Step 1 — Format 2TB USB SSD as /business

First confirm the current partition layout:
```bash
lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINT
# Identify the 2TB USB SSD by size (~1.8T) and current "Backups" label
# Confirm device name (e.g., /dev/sda) — DO NOT ASSUME
```

Stop Timeshift and reformat:
```bash
# Stop Timeshift
sudo systemctl stop timeshift
sudo umount /dev/disk/by-label/Backups

# Identify the exact device — capture it into a variable now
BDEV=$(lsblk -o NAME,SIZE,LABEL -p | grep Backups | awk '{print $1}' | sed 's/[0-9]*$//')
echo "Business SSD device: $BDEV  — verify this looks correct before continuing"
lsblk "$BDEV"

# Create new GPT partition table and single partition
sudo parted "$BDEV" --script mklabel gpt mkpart primary ext4 0% 100%

# Re-detect the new partition (will be ${BDEV}1 or ${BDEV}p1 depending on device type)
BPART="${BDEV}1"
echo "Formatting partition: $BPART"
sudo mkfs.ext4 -L "business" "$BPART"

# Mount permanently
sudo mkdir -p /business
sudo chown charles:charles /business
BUUID=$(sudo blkid -s UUID -o value "$BPART")
echo "UUID=$BUUID /business ext4 defaults,nofail 0 2" | sudo tee -a /etc/fstab
sudo mount /business
```

### Step 2 — rsync business data from transit to /business

```bash
sudo rsync -av --progress \
  "/media/charles/Movies/Data/" \
  /business/

# Verify (see Step 0 criteria — run again against /business now)
```

### Step 3 — Format and mount HDD enclosure drives

The WD NAS drive (Backups) and new drive (Storage) must be reformatted. Movies and TVShows (NTFS) remain as-is.

```bash
# ALWAYS confirm devices before proceeding — capture into variables
lsblk -o NAME,SIZE,LABEL,FSTYPE -p

# Identify the WD NAS drive (MyCloudEX2Ultra) — confirm visually, then assign:
# It will have linux_raid_member fstype and no clean label
BACKUPS_DEV=<paste device path here, e.g. /dev/sdf>
echo "Backups device: $BACKUPS_DEV"
lsblk "$BACKUPS_DEV"   # confirm before continuing

# Identify the new blank 12TB drive (no label, no partitions or all unformatted)
STORAGE_DEV=<paste device path here, e.g. /dev/sdg>
echo "Storage device: $STORAGE_DEV"
lsblk "$STORAGE_DEV"   # confirm before continuing

# Reformat Backups drive
sudo wipefs -a "$BACKUPS_DEV"
sudo parted "$BACKUPS_DEV" --script mklabel gpt mkpart primary ext4 0% 100%
sudo mkfs.ext4 -L "Backups" "${BACKUPS_DEV}1"

# Reformat Storage drive
sudo wipefs -a "$STORAGE_DEV"
sudo parted "$STORAGE_DEV" --script mklabel gpt mkpart primary ext4 0% 100%
sudo mkfs.ext4 -L "Storage" "${STORAGE_DEV}1"
```

Set ownership:
```bash
sudo mkdir -p /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage
sudo chown charles:charles /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage
```

Add all four enclosure drives to `/etc/fstab` with `nofail` to prevent emergency mode if drives are absent at boot:
```bash
# Run for each drive — get UUIDs first
lsblk -o NAME,LABEL,UUID | grep -E "Movies|TVShows|Backups|Storage"

# Template for each entry in /etc/fstab:
# UUID=<uuid> /mnt/<label> <fstype> defaults,nofail,x-systemd.automount 0 2
#
# Movies and TVShows are NTFS:
# UUID=<uuid> /mnt/movies ntfs-3g defaults,nofail,uid=charles,gid=charles 0 2
# UUID=<uuid> /mnt/tvshows ntfs-3g defaults,nofail,uid=charles,gid=charles 0 2
#
# Backups and Storage are ext4:
# UUID=<uuid> /mnt/backups ext4 defaults,nofail 0 2
# UUID=<uuid> /mnt/storage ext4 defaults,nofail 0 2
```

### Step 4 — Jellyfin container permissions
The Jellyfin container runs as UID 1000 by default. Ensure media mounts are readable:
```bash
sudo chmod 755 /mnt/movies /mnt/tvshows
```
NTFS mounts will handle this via `uid=charles` in fstab.

### Step 5 — Secure erase 4TB and 3TB drives

> **CRITICAL:** Confirm device names with `lsblk` immediately before running these commands.
> The drives being wiped are the ones with NO label and Microsoft Storage Spaces partition type.
> Do NOT proceed if you see any label you recognize (Movies, TVShows, Backups, Storage, business).

```bash
# Confirm: lsblk -o NAME,SIZE,LABEL,FSTYPE
# The two Storage Spaces drives will show blank LABEL and "Microsoft Storage Spaces" fstype
# Example output:
#   sdb   3.6T  [blank]  [blank]   ← 4TB Storage Spaces
#   sdc   2.7T  [blank]  [blank]   ← 3TB Storage Spaces

# Run both wipes in parallel
sudo nwipe --autonuke --method=dod /dev/sdb &
sudo nwipe --autonuke --method=dod /dev/sdc &
wait

echo "Wipe complete. Confirm output above shows SUCCESS for both drives."
echo "Safe to remove and sell."
```

### Step 6 — Install 4th 12TB drive
After removing wiped drives, install new 12TB drive in an empty bay.
Rerun Step 3 to format it as `Storage`, then mount at `/mnt/storage`.

---

## 5. Backup System

### Tool: Kopia
Kopia provides deduplication, encryption at rest, compression, and a built-in web UI.
Run natively on the host (not in Docker) to avoid volume-mapping complexity with the NVIDIA runtime.

**Web UI:** `http://dc1.seabryd.local:51515`
**Service:** `/etc/systemd/system/kopia-server.service`

### Repository Initialization

```bash
# Install Kopia
curl -s https://kopia.io/signing-key | sudo gpg --dearmor -o /etc/apt/keyrings/kopia.gpg
echo "deb [signed-by=/etc/apt/keyrings/kopia.gpg] http://packages.kopia.io/apt/ stable main" \
  | sudo tee /etc/apt/sources.list.d/kopia.list
sudo apt update && sudo apt install -y kopia

# Initialize the primary backup repository (run once)
kopia repository create filesystem --path /mnt/backups/kopia-repo/

# You will be prompted for an encryption passphrase.
# Store this passphrase in your password manager (e.g., Bitwarden) AND
# write it down and store it physically off-machine.
# If this passphrase is lost, the backup is UNRECOVERABLE.
```

### Kopia Server Service

The Kopia web server runs as a persistent systemd service:

```ini
# /etc/systemd/system/kopia-server.service
[Unit]
Description=Kopia Backup Server
After=network.target mnt-backups.mount

[Service]
Type=simple
User=charles
ExecStart=/usr/bin/kopia server start \
  --address=0.0.0.0:51515 \
  --server-username=charles \
  --server-password=<choose-a-web-password> \
  --without-password
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now kopia-server
# Web UI now available at http://dc1.seabryd.local:51515
```

### Repositories
| Repo | Path | Contents |
|------|------|----------|
| Primary | `/mnt/backups/kopia-repo/` | All daily backups |
| OS Images | `/mnt/backups/os-images/` | Weekly OS disk images via partclone |
| Model Archive | `/mnt/backups/model-archive/` | Cold-stored AI models |

### Backup Sources and Schedule

**Daily at 02:00** (systemd timer → `/etc/systemd/system/kopia-backup.timer`):
| Source | Priority | Notes |
|--------|----------|-------|
| `/business/Business/` | CRITICAL | SeaBryd Inc, legal/tax, QuickBooks |
| `/business/Media/Personal Photos/` | HIGH | Irreplaceable photos 2011–2025 |
| `/business/Software Licenses/` | HIGH | License keys |
| `/business/` (full) | MEDIUM | Everything else in /business |
| `/models/` | HIGH | All AI models + runtime configs |
| `/home/charles/` | MEDIUM | User home |
| `/etc/` | MEDIUM | System config |
| `/opt/` | MEDIUM | Service configs (Jellyfin, Kopia, etc.) |

**Weekly at 03:00 Sunday** (systemd timer → `/etc/systemd/system/os-image-backup.timer`):
- Full disk image of `nvme1n1` (OS drive) using `partclone` (runs on live system, no reboot needed)
- Stored at: `/mnt/backups/os-images/nvme1n1-YYYY-MM-DD.img.gz`

Confirmed `nvme1n1` partition layout (from `lsblk`):
```
nvme1n1     953.9G
├─nvme1n1p1   512M   vfat    /boot/efi
└─nvme1n1p2 953.4G   ext4    /
```

Command:
  ```bash
  sudo apt install -y partclone

  # Image the root partition (ext4)
  sudo partclone.ext4 -c -s /dev/nvme1n1p2 | gzip > \
    /mnt/backups/os-images/nvme1n1p2-root-$(date +%F).img.gz

  # Image the EFI partition (vfat, small — dd is fine)
  sudo dd if=/dev/nvme1n1p1 bs=4M | gzip > \
    /mnt/backups/os-images/nvme1n1p1-efi-$(date +%F).img.gz
  ```
- Retention: keep last 4 weekly images (cleanup script deletes oldest when count > 4)

### Retention Policy
```
--keep-daily   7
--keep-weekly  4
--keep-monthly 6
```

### Failure Alerting
On backup failure, the systemd service writes to `/var/log/kopia-backup.log` and sends an alert via
**ntfy.sh** (self-hosted or cloud) — works headlessly from systemd with no display required:
```bash
# On failure, post to ntfy topic
curl -s -d "Kopia backup FAILED on dc1 at $(date)" \
  https://ntfy.sh/dc1-backups-<your-unique-topic>
```
Configure `ntfy` app on phone to subscribe to the topic for push notifications.
Alternative: `msmtp` for email alerts if an SMTP relay is available.

---

## 6. Drive Sleep

All HDD enclosure drives are configured to spin down after 10 minutes idle.

> **Note:** `hdparm` spindown behavior over USB bridges (including JMicron JMS567) is inconsistent —
> many USB-SATA bridges ignore the ATA STANDBY command. Test after configuration:
> ```bash
> sudo hdparm -C /dev/disk/by-label/Movies
> # Should show "drive state is: active/idle" normally,
> # and "standby" after the idle timeout
> ```
> If `hdparm` does not work, use `udisksctl power-off -b /dev/sdX` in a systemd idle timer
> or `sdparm --command=stop /dev/sdX` as fallback.

```bash
# /etc/hdparm.conf
/dev/disk/by-label/Movies   { spindown_time = 120 }
/dev/disk/by-label/TVShows  { spindown_time = 120 }
/dev/disk/by-label/Backups  { spindown_time = 120 }
/dev/disk/by-label/Storage  { spindown_time = 120 }
```

`spindown_time = 120` = 10 minutes (120 × 5 seconds).
Drives wake automatically on first access. Jellyfin and Kopia tolerate the ~5 second spin-up.

---

## 7. Jellyfin (Docker)

### Container Configuration
- **Image:** `jellyfin/jellyfin:latest`
- **GPU:** GTX 1080 (`device=0`) passed through for NVENC transcoding
  - V100s (devices 1-4) are never exposed to Jellyfin
  - `NVIDIA_VISIBLE_DEVICES=0` is set explicitly in the container; the host's
    LLM services use `CUDA_VISIBLE_DEVICES=1,2,3,4` so there is no overlap
- **Config/metadata:** `/opt/jellyfin/` on NVMe (fast, stays snappy when HDDs sleep)
- **Media mounts:** Read-only bind mounts from HDD drives

### Prerequisites
```bash
# Install NVIDIA Container Toolkit (if not already installed)
sudo apt install -y nvidia-container-toolkit
sudo nvidia-ctk runtime configure --runtime=docker
sudo systemctl restart docker
```

### docker-compose.yml
```yaml
# /opt/jellyfin/docker-compose.yml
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
```

### Systemd Wrapper
```ini
# /etc/systemd/system/jellyfin.service
[Unit]
Description=Jellyfin Media Server
After=docker.service network-online.target
Requires=docker.service

[Service]
WorkingDirectory=/opt/jellyfin
ExecStart=/usr/bin/docker compose up
ExecStop=/usr/bin/docker compose down
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
```

### First-Run Setup
Fresh install — no config migration from Windows. Libraries re-scanned on first boot.
Metadata (posters, descriptions, episode data) auto-fetched from TMDB/TVDB.

---

## 8. Model Cold Storage Archiver

### Purpose
Automatically migrate AI models not accessed in 30+ days from `/models` (NVMe) to
`/mnt/backups/model-archive/` (HDD) to reclaim NVMe space.

### Active-Use Detection
Models loaded by LLM frameworks (vLLM, Ollama, llama.cpp) are often memory-mapped — the file
handle may be closed after the model loads into VRAM, making `lsof` unreliable.

Detection strategy (defense in depth):
1. Check `lsof` for open file handles on model files
2. Check if any LLM service systemd units are in `active` state — if yes, skip all archiving
3. Provide a manual lock file: `/models/.archiver-lock` — if present, archiver exits immediately

This means archiver only runs safely when no LLM service is running. The weekly timer should be
coordinated with known maintenance windows or run with service awareness.

### Components
- **`/usr/local/bin/model-archiver.sh`** — scan, check active services, move, update index
- **`/usr/local/bin/model-recall.sh <model-name>`** — restore model to `/models`
- **`/mnt/backups/model-archive/archive-index.json`** — tracks: name, original path, archive date, size, sha256

### Schedule
Weekly systemd timer, Sunday at 04:00 (after OS image backup completes).

### Rules
- Never delete — only relocate
- Skip archiving entirely if any LLM service is active or `/models/.archiver-lock` exists
- Archive index updated atomically (write to temp file → rename)

---

## 9. Emergency Recovery

### Recovery USB (Ventoy — already exists)
> Identify by label or size, NOT device name (`/dev/sdX` names shift with connected drives).

Add to Ventoy:
- `clonezilla-live-<version>-amd64.iso` — for guided restore
- `ubuntu-server-<version>-live.iso` — fresh install fallback

### Recovery Procedure (after replacing dead nvme1n1)
1. Insert Ventoy USB, boot, select Clonezilla (for guided restore)
   OR boot Ubuntu live and use `partclone` directly:
   ```bash
   # Restore EFI partition
   zcat /mnt/backups/os-images/nvme1n1p1-efi-<YYYY-MM-DD>.img.gz | sudo dd of=/dev/nvme1n1p1
   # Restore root partition
   zcat /mnt/backups/os-images/nvme1n1p2-root-<YYYY-MM-DD>.img.gz | \
     sudo partclone.restore -o /dev/nvme1n1p2
   ```
2. Reboot — system comes up as of last weekly image
3. Connect to Kopia repository and restore anything newer than the weekly image:
   ```bash
   # Re-connect to the backup repository (you will need the encryption passphrase)
   kopia repository connect filesystem --path /mnt/backups/kopia-repo/

   # List latest snapshots to find the snapshot IDs
   kopia snapshot list /business
   kopia snapshot list /models

   # Restore latest snapshot for each source
   # Syntax: kopia snapshot restore <snapshot-id> <target-path>
   kopia snapshot restore <snapshot-id-for-business> /business
   kopia snapshot restore <snapshot-id-for-models> /models
   ```

### Recovery Time Objective
- **RTO:** ~30 minutes after new NVMe is physically installed
- **RPO:** Up to 7 days for OS changes; up to ~26 hours for data (Kopia daily at 02:00)

### What Is and Is Not Covered
| Item | Recovery Method | Max Data Loss |
|------|----------------|---------------|
| OS + installed packages | partclone weekly image | 7 days |
| Business files | Kopia daily | ~26 hours |
| AI models + configs | Kopia daily | ~26 hours |
| Jellyfin metadata | Kopia daily (`/opt/jellyfin`) | ~26 hours |
| Media (Movies/TVShows) | Not backed up — source files are on HDD | None (files are on HDD) |

### Encryption Passphrase Recovery
The Kopia repository is encrypted. **If the passphrase is lost, the backup is unrecoverable.**
Store the passphrase in:
- Password manager (e.g., Bitwarden) — primary
- Written on paper, stored physically off-machine — backup copy

---

## 10. Open Items / Future Work

| Item | Notes |
|------|-------|
| nvme0n1 upgrade | Replace with larger NVMe when needed; business files migrate from USB SSD to NVMe at that time |
| Timeshift | Retire once partclone + Kopia backup is validated and running cleanly for 30 days |
| 5th bay | Currently empty — available for future expansion |
| Kopia offsite | Consider Backblaze B2 for offsite copy of `/business/Business/` only (highest value, ~50GB critical subset) |
| ntfy.sh | Decide: self-hosted ntfy on dc1 vs. cloud ntfy.sh for backup failure alerts |
| hdparm validation | After setup, test spindown behavior on JMicron bridge and document which fallback (udisksctl/sdparm) is needed |
