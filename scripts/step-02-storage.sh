#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 02 — Storage Setup"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

# ── Detect nvme0n1 device ─────────────────────────────────────────────────────
# nvme0n1 may be a whole-disk ext4 (no partition table) or may have a partition.
# Prefer a partition if one exists; fall back to the raw device.
NVME_PART=$(lsblk -rno NAME /dev/nvme0n1 | grep -E '^nvme0n1p[0-9]+' | head -1)
if [[ -n "$NVME_PART" ]]; then
    NVME_DEV="/dev/$NVME_PART"
else
    NVME_DEV="/dev/nvme0n1"
fi
info "Using device: $NVME_DEV"
[[ -b "$NVME_DEV" ]] || fail "Block device $NVME_DEV not found"

# ── Check if already mounted at /models ──────────────────────────────────────
CURRENT_MOUNT=$(lsblk -rno MOUNTPOINT "$NVME_DEV" 2>/dev/null | head -1 || true)
if [[ "$CURRENT_MOUNT" == "/models" ]]; then
    pass "/models already mounted at $NVME_DEV — skipping remount"
else
    info "Currently mounted at: ${CURRENT_MOUNT:-[not mounted]}"

    # ── Purge old content (explicit confirmation required) ────────────────────
    if [[ -n "$CURRENT_MOUNT" ]] && [[ -d "$CURRENT_MOUNT" ]]; then
        echo ""
        echo "  ⚠  DESTRUCTIVE OPERATION: Purge contents of $CURRENT_MOUNT"
        echo "  The following will be permanently deleted:"
        du -sh "$CURRENT_MOUNT"/* 2>/dev/null | head -30 || true
        echo ""
        echo "  Total size:"
        du -sh "$CURRENT_MOUNT" 2>/dev/null || true
        echo ""
        read -rp "  Type YES to permanently delete these files: " CONFIRM
        [[ "$CONFIRM" == "YES" ]] || { echo "Aborted."; exit 0; }
        info "Purging old content..."
        rm -rf "${CURRENT_MOUNT:?}"/*
        pass "Old content purged"

        info "Unmounting $CURRENT_MOUNT"
        umount "$NVME_DEV" || fail "Could not unmount $NVME_DEV"
    fi

    # ── Update /etc/fstab ─────────────────────────────────────────────────────
    info "Updating /etc/fstab"
    cp /etc/fstab /etc/fstab.bak.$(date +%Y%m%d-%H%M%S)
    # Always remove stale entries for this device and any known old mount paths.
    # Done unconditionally so reruns after partial failures don't leave duplicates.
    sed -i "\|^$NVME_DEV[[:space:]]|d" /etc/fstab
    # Remove entry for old mount path (known: /home/charles/CompanyFiles)
    if [[ -n "$CURRENT_MOUNT" ]]; then
        ESCAPED_MOUNT=$(printf '%s\n' "$CURRENT_MOUNT" | sed 's|[][\/.^$*]|\\&|g')
        sed -i "\|[[:space:]]${ESCAPED_MOUNT}[[:space:]]|d" /etc/fstab
    fi
    # Also remove any stale /models entry to prevent duplicates on rerun
    sed -i '\|[[:space:]]/models[[:space:]]|d' /etc/fstab
    echo "$NVME_DEV  /models  ext4  defaults,noatime  0  2" >> /etc/fstab
    pass "fstab updated"

    # ── Create mount point and mount ──────────────────────────────────────────
    mkdir -p /models
    mount /models || fail "mount /models failed"
    pass "/models mounted"
fi

# ── Verify mount ──────────────────────────────────────────────────────────────
df -h /models
AVAIL=$(df --output=avail /models | tail -1)
# 500000000 = ~477 GB in 1K-blocks
[[ "$AVAIL" -gt 500000000 ]] || fail "/models has less than 500GB available — check mount"
pass "Disk space confirmed ($(( AVAIL / 1024 / 1024 )) GB available)"

# ── Directory structure ───────────────────────────────────────────────────────
info "Creating directory structure under /models"
mkdir -p /models/huggingface/hub
mkdir -p /models/llama-cpp/src
mkdir -p /models/backups
# Scope chown to specific dirs only — avoids clobbering service-account owned files on rerun
chown charles:charles /models \
    /models/huggingface /models/huggingface/hub \
    /models/llama-cpp /models/llama-cpp/src \
    /models/backups
pass "Directory structure created"

# ── 64GB swapfile ─────────────────────────────────────────────────────────────
if [[ -f /models/swapfile ]]; then
    pass "Swapfile already exists — skipping"
else
    info "Creating 64GB swapfile (takes a few minutes)..."
    dd if=/dev/zero of=/models/swapfile bs=1G count=64 status=progress \
        || fail "dd failed — check disk space"
    chmod 600 /models/swapfile
    mkswap /models/swapfile || fail "mkswap failed"
    swapon /models/swapfile || fail "swapon failed"
    grep -q '/models/swapfile' /etc/fstab || \
        echo "/models/swapfile  none  swap  sw  0  0" >> /etc/fstab
    pass "64GB swapfile created and activated"
fi

# ── Verify swap ───────────────────────────────────────────────────────────────
SWAP_TOTAL=$(free -h | grep Swap | awk '{print $2}')
info "Total swap: $SWAP_TOTAL"
# Verify at least 60GB of swap is active (accounts for existing 2GB root swapfile)
SWAP_BYTES=$(free -b | awk '/Swap/{print $2}')
[[ "$SWAP_BYTES" -gt 60000000000 ]] || fail "Swap < 60GB — swapon may have failed (got: $SWAP_TOTAL)"
pass "Swap active (>60GB confirmed)"

echo ""; echo "========================================"
echo "  Storage setup complete"
echo "========================================"; echo ""
