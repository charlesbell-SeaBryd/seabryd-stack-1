#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 12 — Journald Log Rotation"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

mkdir -p /etc/systemd/journald.conf.d /models/backups

if [[ -f /etc/systemd/journald.conf.d/llm-logs.conf ]]; then
    cp /etc/systemd/journald.conf.d/llm-logs.conf \
       "/models/backups/llm-logs.conf.bak.$(date +%Y%m%d-%H%M%S)"
    info "Backed up existing config"
fi

cat > /etc/systemd/journald.conf.d/llm-logs.conf << 'EOF'
[Journal]
SystemMaxUse=2G
SystemKeepFree=10G
MaxRetentionSec=7day
EOF
pass "journald config written"

systemctl restart systemd-journald
pass "journald restarted"

journalctl --disk-usage
echo ""
echo ""; echo "========================================"
echo "  Journald log rotation configured"
echo "========================================"; echo ""
