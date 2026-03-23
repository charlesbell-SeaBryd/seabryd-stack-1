#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 11 — .bashrc Update"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

BASHRC=/home/charles/.bashrc
[[ -f "$BASHRC" ]] || fail ".bashrc not found at $BASHRC"

mkdir -p /models/backups
BACKUP="/models/backups/.bashrc.bak.$(date +%Y%m%d-%H%M%S)"
cp "$BASHRC" "$BACKUP"
info "Backed up .bashrc to $BACKUP"

# Remove old broken CUDA entries
sed -i '/\/usr\/local\/cuda/d' "$BASHRC"
sed -i '/MODELSCOPE_CACHE.*LLM-Storage/d' "$BASHRC"
sed -i '/MODELSCOPE_CACHE.*CompanyFiles/d' "$BASHRC"
info "Removed old CUDA + MODELSCOPE entries"

# Append new LLM stack block if not already present
if grep -q 'SeaBryd LLM Stack' "$BASHRC"; then
    info "LLM stack block already in .bashrc — skipping"
else
    cat >> "$BASHRC" << 'EOF'

# ── SeaBryd LLM Stack ────────────────────────────────────────────────
# CUDA (interactive sessions only — systemd services use their own Environment=)
export PATH=/usr/local/cuda/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda/lib64:$LD_LIBRARY_PATH

# Exclude GTX 1080 (GPU 0) from ML workloads in interactive sessions
export CUDA_VISIBLE_DEVICES=1,2,3,4

# Model storage
export HF_HOME=/models/huggingface
export MODELSCOPE_CACHE=/models/huggingface

# Claude Code → local LiteLLM (unchanged)
alias claude-local='ANTHROPIC_BASE_URL="http://localhost:4000" ANTHROPIC_API_KEY="llmpass" claude'

# LLM management menu
alias llm-menu='/usr/local/bin/llm-menu'
# ── End SeaBryd LLM Stack ────────────────────────────────────────────
EOF
    pass "LLM stack block added to .bashrc"
fi

# Verify
grep -q 'HF_HOME=/models/huggingface' "$BASHRC" && pass "HF_HOME set correctly"
grep -q 'CUDA_VISIBLE_DEVICES=1,2,3,4' "$BASHRC" && pass "CUDA_VISIBLE_DEVICES set"
grep -q 'claude-local' "$BASHRC" && pass "claude-local alias present"
grep -q 'llm-menu' "$BASHRC" && pass "llm-menu alias present"

chown charles:charles "$BASHRC"

echo ""
echo "  Run: source ~/.bashrc  (or open a new terminal)"
echo ""
echo ""; echo "========================================"
echo "  .bashrc update complete"
echo "========================================"; echo ""
