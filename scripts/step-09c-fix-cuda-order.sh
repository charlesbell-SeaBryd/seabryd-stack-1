#!/bin/bash
# step-09c-fix-cuda-order.sh
# 1. Restores CUDA_DEVICE_ORDER=PCI_BUS_ID to the coder service file
# 2. Patches llm-menu so all future switch_model writes include it too
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 09c — Fix CUDA_DEVICE_ORDER in coder service"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

MENU=/usr/local/bin/llm-menu
CODER_SVC=/etc/systemd/system/llm-coder.service

# ── 1. Fix the live coder service file ────────────────────────────────────────
info "Patching llm-coder.service..."

grep -q 'CUDA_DEVICE_ORDER' "$CODER_SVC" && {
    pass "CUDA_DEVICE_ORDER already present in coder service — skipping"
} || {
    # Insert after the CUDA_VISIBLE_DEVICES line
    sed -i '/Environment="CUDA_VISIBLE_DEVICES=1,2"/a Environment="CUDA_DEVICE_ORDER=PCI_BUS_ID"' "$CODER_SVC"
    grep -q 'CUDA_DEVICE_ORDER=PCI_BUS_ID' "$CODER_SVC" \
        || fail "Failed to patch llm-coder.service"
    pass "CUDA_DEVICE_ORDER=PCI_BUS_ID added to llm-coder.service"
}

# ── 2. Patch llm-menu so future switch_model writes include it ─────────────────
info "Patching llm-menu switch_model template..."

BACKUP="/models/backups/llm-menu.$(date +%Y%m%d-%H%M%S)"
cp "$MENU" "$BACKUP"

python3 << 'PYEOF'
import sys

with open('/usr/local/bin/llm-menu', 'r') as f:
    content = f.read()

OLD = 'Environment="${CUDA_ENV_LINE}"\nEnvironment="HF_HOME=/models/huggingface"'
NEW = 'Environment="${CUDA_ENV_LINE}"\nEnvironment="CUDA_DEVICE_ORDER=PCI_BUS_ID"\nEnvironment="HF_HOME=/models/huggingface"'

if OLD not in content:
    print("ERROR: template Environment block not found in llm-menu")
    sys.exit(1)

content = content.replace(OLD, NEW, 1)

with open('/usr/local/bin/llm-menu', 'w') as f:
    f.write(content)

print("  llm-menu template patched")
PYEOF

bash -n "$MENU" && pass "llm-menu syntax OK" || fail "llm-menu syntax error after patch"

# ── 3. Reload and restart coder ───────────────────────────────────────────────
info "Reloading systemd and restarting llm-coder..."
systemctl daemon-reload
systemctl stop llm-coder 2>/dev/null || true
sleep 2
systemctl start llm-coder

info "Waiting for coder to load (up to 120s)..."
TRIES=0
while [[ $TRIES -lt 24 ]]; do
    sleep 5
    if curl -sf --max-time 2 http://localhost:8080/health > /dev/null 2>&1; then
        pass "llm-coder is up and healthy"
        break
    fi
    # Check if it already crashed
    if ! systemctl is-active --quiet llm-coder; then
        echo ""
        journalctl -u llm-coder -n 10 --no-pager
        fail "llm-coder crashed during load — see logs above"
    fi
    echo "  ... still loading ($((TRIES * 5 + 5))s)"
    ((TRIES++))
done

curl -sf --max-time 2 http://localhost:8080/health > /dev/null 2>&1 \
    || fail "llm-coder not responding after 120s"

echo ""
echo ""; echo "========================================"
echo "  Coder service fixed and running"
echo "========================================"; echo ""
