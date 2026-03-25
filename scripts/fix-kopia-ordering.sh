#!/usr/bin/env bash
set -euo pipefail

echo "==> Fixing backup script: run /home/charles first, then root paths"
cat > /usr/local/bin/kopia-backup.sh << 'SCRIPT'
#!/usr/bin/env bash
# Kopia daily backup — runs as root for full filesystem access
# /home/charles runs FIRST as charles to avoid FUSE mount and
# root-owned blob conflicts
set -euo pipefail

LOG=/var/log/kopia-backup.log
NTFY_TOPIC="dc1-backups-seabryd-2026"
FAILED=0

log()   { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "$LOG"; }
alert() { curl -s -d "$*" "https://ntfy.sh/${NTFY_TOPIC}" || true; }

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

# /home/charles runs first as charles (avoids FUSE mount conflicts
# and root-owned blob permission issues)
log "Backing up: /home/charles (as charles)"
if ! sudo -u charles kopia snapshot create /home/charles >> "$LOG" 2>&1; then
    log "FAILED: /home/charles"
    FAILED=1
else
    log "OK: /home/charles"
fi

# System paths run as root for full filesystem access
backup_path /business
backup_path /models
backup_path /etc
backup_path /opt
backup_path /mnt/storage

if [ "$FAILED" -eq 1 ]; then
    log "=== Backup COMPLETED WITH FAILURES ==="
    alert "Kopia backup FAILED on dc1 at $(date '+%Y-%m-%d %H:%M:%S') — check $LOG"
    exit 1
else
    log "=== Backup COMPLETED SUCCESSFULLY ==="
fi
SCRIPT

chmod +x /usr/local/bin/kopia-backup.sh
echo "    OK"

echo ""
echo "==> Fixing repo ownership (root blobs from previous run)"
chown -R charles:charles /mnt/backups/kopia-repo/
echo "    OK"

echo ""
echo "==> Running backup"
systemctl start kopia-backup.service &
echo "    Following log (Ctrl-C when done)..."
echo ""
tail -f /var/log/kopia-backup.log
