#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 04 — Secrets + Project Structure"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

STACK_DIR=/home/charles/projects/llm-stack
mkdir -p "$STACK_DIR"

# ── .env file ─────────────────────────────────────────────────────────────────
ENV_FILE="$STACK_DIR/.env"
if [[ -f "$ENV_FILE" ]]; then
    info ".env already exists — skipping (delete it to recreate)"
else
    echo ""
    echo "  Enter the LiteLLM master key (used by Claude Code claude-local alias)."
    echo "  Default is 'llmpass' — press Enter to keep, or type a new key."
    read -rp "  LiteLLM master key [llmpass]: " MASTER_KEY
    MASTER_KEY="${MASTER_KEY:-llmpass}"
    echo ""
    echo "  Enter your HuggingFace token (needed to download gated models)."
    echo "  Get yours at: https://huggingface.co/settings/tokens"
    read -rs -p "  HuggingFace token: " HF_TOKEN
    echo ""

    [[ -n "$HF_TOKEN" ]] || fail "HuggingFace token cannot be empty"

    # Use printf to write values literally — avoids shell expansion of $, backticks, etc.
    printf 'LITELLM_MASTER_KEY=%s\nHF_TOKEN=%s\nHF_HOME=/models/huggingface\n' \
        "$MASTER_KEY" "$HF_TOKEN" > "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    chown charles:charles "$ENV_FILE"
    pass ".env created (chmod 600)"
fi

# ── .gitignore ────────────────────────────────────────────────────────────────
if [[ ! -f "$STACK_DIR/.gitignore" ]]; then
    cat > "$STACK_DIR/.gitignore" << 'EOF'
.env
*.log
__pycache__/
*.pyc
EOF
fi
pass ".gitignore in place"

# ── Store HF token for huggingface-cli ───────────────────────────────────────
# Use cut -d= -f2- to handle tokens that may contain = characters
HF_TOKEN=$(grep '^HF_TOKEN=' "$ENV_FILE" | cut -d= -f2-)
if [[ -n "$HF_TOKEN" ]]; then
    mkdir -p /models/huggingface
    # Write via printf to preserve literal value (no shell expansion)
    printf '%s\n' "$HF_TOKEN" > /models/huggingface/token
    chmod 600 /models/huggingface/token
    chown charles:charles /models/huggingface/token

    # Pass token via file read to avoid injection through shell quoting
    # huggingface-hub 1.7+ uses 'hf' CLI (installed at /home/charles/.local/bin/hf)
    HF_CLI=/home/charles/.local/bin/hf
    info "Logging into HuggingFace CLI as charles"
    sudo -u charles HF_HOME=/models/huggingface "$HF_CLI" auth login \
        --token "$(cat /models/huggingface/token)" \
        || info "HF CLI login failed — check token validity"
    pass "HF token stored"
else
    info "No HF_TOKEN found in .env — skipping HF login"
fi

# ── Verify HF login ───────────────────────────────────────────────────────────
HF_CLI=/home/charles/.local/bin/hf
if sudo -u charles HF_HOME=/models/huggingface "$HF_CLI" auth whoami 2>/dev/null; then
    pass "HuggingFace login verified"
else
    info "⚠ HF login not verified — model downloads may fail for gated models"
fi

chown -R charles:charles "$STACK_DIR"

echo ""; echo "========================================"
echo "  Secrets setup complete"
echo "========================================"; echo ""
echo "  Continue with:"
echo "    sudo bash /home/charles/projects/unsloth/scripts/step-05-download-models.sh"
echo ""
