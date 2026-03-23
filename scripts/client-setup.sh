#!/bin/bash
# client-setup.sh — Set up Claude Code to use dc1.seabryd.local LLM stack
# Usage:
#   bash client-setup.sh            # Run setup
#   bash client-setup.sh --rollback # Restore previous state
#   bash client-setup.sh --status   # Check current state (no changes)

set -eo pipefail
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; BLUE='\033[0;34m'; NC='\033[0m'
pass()  { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail()  { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
warn()  { echo -e "  ${YELLOW}⚠ WARN${NC}  $1"; }
info()  { echo -e "  ${YELLOW}→${NC}      $1"; }
header(){ echo -e "\n  ${BLUE}── $1 ──${NC}"; }

# ── Configuration ─────────────────────────────────────────────────────────────
DC1_IP="192.168.50.237"
DC1_HOST="dc1.seabryd.local"
DC1_ALIAS="dc1"
LITELLM_PORT=4000
LITELLM_KEY="${LITELLM_KEY:-llmpass}"
BACKUP_DIR="$HOME/.llm-client-backups"
BASHRC="$HOME/.bashrc"
HOSTS="/etc/hosts"
MARKER="# SeaBryd LLM Stack"

# ── Helpers ───────────────────────────────────────────────────────────────────
backup_files() {
    local TS; TS=$(date +%Y%m%d-%H%M%S)
    local DIR="$BACKUP_DIR/$TS"
    mkdir -p "$DIR"
    cp "$HOSTS" "$DIR/hosts"
    [[ -f "$BASHRC" ]] || touch "$BASHRC"
    cp "$BASHRC" "$DIR/bashrc"
    echo "$DIR"
}

latest_backup() {
    ls -1d "$BACKUP_DIR"/????????-?????? 2>/dev/null \
        | sort | tail -1
}

litellm_models() {
    curl -sf --max-time 5 "http://${DC1_HOST}:${LITELLM_PORT}/v1/models" \
        -H "Authorization: Bearer ${LITELLM_KEY}" 2>/dev/null \
        | python3 -c "import sys,json; print(', '.join(m['id'] for m in json.load(sys.stdin)['data']))" \
        2>/dev/null || echo "unreachable"
}

# ═══════════════════════════════════════════════════════════════════════════════
# STATUS
# ═══════════════════════════════════════════════════════════════════════════════
cmd_status() {
    echo ""; echo "========================================"
    echo "  dc1 LLM Stack — Client Status"
    echo "========================================"; echo ""

    header "Hosts file"
    if grep -qF "$DC1_HOST" "$HOSTS" 2>/dev/null; then
        pass "Hosts entry present: $(grep "$DC1_HOST" "$HOSTS")"
    else
        warn "No hosts entry for $DC1_HOST"
    fi

    header "Connectivity"
    if ping -c1 -W2 "$DC1_HOST" > /dev/null 2>&1; then
        pass "$DC1_HOST is reachable"
    else
        warn "$DC1_HOST not reachable (try: ping $DC1_IP)"
    fi

    MODELS=$(litellm_models || true)
    if [[ "$MODELS" != "unreachable" ]]; then
        pass "LiteLLM responding — models: $MODELS"
    else
        warn "LiteLLM not reachable at ${DC1_HOST}:${LITELLM_PORT}"
    fi

    header "Shell alias"
    if grep -q "$MARKER" "$BASHRC" 2>/dev/null; then
        pass "claude-local alias present in $BASHRC"
    else
        warn "claude-local alias not in $BASHRC"
    fi

    header "Claude Code"
    if command -v claude > /dev/null 2>&1; then
        pass "Claude Code installed: $(claude --version 2>/dev/null | head -1)"
    else
        warn "Claude Code not found in PATH"
    fi

    header "Backups"
    LATEST=$(latest_backup)
    if [[ -n "$LATEST" ]]; then
        pass "Latest backup: $LATEST"
    else
        info "No backups found in $BACKUP_DIR"
    fi

    echo ""
}

# ═══════════════════════════════════════════════════════════════════════════════
# ROLLBACK
# ═══════════════════════════════════════════════════════════════════════════════
cmd_rollback() {
    echo ""; echo "========================================"
    echo "  dc1 LLM Stack — Client Rollback"
    echo "========================================"; echo ""

    LATEST=$(latest_backup)
    [[ -n "$LATEST" ]] || fail "No backups found in $BACKUP_DIR — nothing to rollback"
    info "Restoring from: $LATEST"

    echo ""
    echo "  This will restore:"
    echo "    /etc/hosts  ← $LATEST/hosts"
    echo "    ~/.bashrc   ← $LATEST/bashrc"
    echo ""
    read -rp "  Proceed? [y/N]: " CONFIRM
    [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "  Aborted."; exit 0; }

    [[ -s "$LATEST/hosts"  ]] || fail "Backup hosts file is missing or empty — aborting"
    [[ -s "$LATEST/bashrc" ]] || fail "Backup bashrc file is missing or empty — aborting"

    sudo cp "$LATEST/hosts"  "$HOSTS"  || fail "Failed to restore /etc/hosts (sudo required)"
    pass "/etc/hosts restored"

    cp "$LATEST/bashrc" "$BASHRC"
    pass "~/.bashrc restored"

    info "Reload shell: source ~/.bashrc"
    echo ""
    echo ""; echo "========================================"
    echo "  Rollback complete"
    echo "========================================"; echo ""
}

# ═══════════════════════════════════════════════════════════════════════════════
# SETUP
# ═══════════════════════════════════════════════════════════════════════════════
cmd_setup() {
    echo ""; echo "========================================"
    echo "  dc1 LLM Stack — Client Setup"
    echo "========================================"; echo ""

    # ── Pre-flight checks ─────────────────────────────────────────────────────
    header "Pre-flight checks"

    command -v curl    > /dev/null 2>&1 || fail "curl not found — run: sudo apt-get install -y curl"
    command -v python3 > /dev/null 2>&1 || fail "python3 not found — run: sudo apt-get install -y python3"
    command -v sudo    > /dev/null 2>&1 || fail "sudo not found"
    pass "Required tools present (curl, python3, sudo)"

    if command -v claude > /dev/null 2>&1; then
        pass "Claude Code installed: $(claude --version 2>/dev/null | head -1)"
    else
        fail "Claude Code not found in PATH. Install from: https://claude.ai/code"
    fi

    # Test sudo works before touching anything
    sudo -n true 2>/dev/null || {
        info "sudo password required for /etc/hosts edit"
        sudo true || fail "sudo authentication failed"
    }
    pass "sudo access confirmed"

    # ── Backup ────────────────────────────────────────────────────────────────
    header "Backing up files"
    BACKUP=$(backup_files)
    pass "Backed up to $BACKUP"

    # ── /etc/hosts ────────────────────────────────────────────────────────────
    header "Hosts file"
    if grep -qF "$DC1_HOST" "$HOSTS"; then
        EXISTING=$(grep "$DC1_HOST" "$HOSTS")
        if echo "$EXISTING" | grep -qF "$DC1_IP"; then
            pass "Correct entry already present — skipping"
        else
            warn "Stale entry found: $EXISTING"
            info "Removing stale entry and adding correct one..."
            sudo sed -i "/$DC1_HOST/d" "$HOSTS"
            printf '\n%s  %s %s\n' "$DC1_IP" "$DC1_HOST" "$DC1_ALIAS" | sudo tee -a "$HOSTS" > /dev/null
            pass "Hosts entry updated"
        fi
    else
        printf '\n%s  %s %s\n' "$DC1_IP" "$DC1_HOST" "$DC1_ALIAS" | sudo tee -a "$HOSTS" > /dev/null
        pass "Added: $DC1_IP  $DC1_HOST $DC1_ALIAS"
    fi

    # ── Connectivity ──────────────────────────────────────────────────────────
    header "Connectivity"
    if ping -c1 -W3 "$DC1_HOST" > /dev/null 2>&1; then
        pass "$DC1_HOST is reachable"
    else
        warn "$DC1_HOST not pingable — may still work if ICMP is blocked"
    fi

    info "Testing LiteLLM proxy at ${DC1_HOST}:${LITELLM_PORT}..."
    MODELS=$(litellm_models || true)
    if [[ "$MODELS" != "unreachable" ]]; then
        pass "LiteLLM responding — models: $MODELS"
    else
        fail "Cannot reach LiteLLM at ${DC1_HOST}:${LITELLM_PORT}
        Check:
          1. LiteLLM is running on dc1: sudo systemctl status litellm
          2. UFW allows port ${LITELLM_PORT}: sudo ufw status
          3. Try directly: curl http://${DC1_IP}:${LITELLM_PORT}/v1/models -H 'Authorization: Bearer ${LITELLM_KEY}'"
    fi

    # ── ~/.bashrc alias ───────────────────────────────────────────────────────
    header "Shell alias"
    if grep -q "$MARKER" "$BASHRC"; then
        pass "claude-local alias already present — skipping"
    else
        cat >> "$BASHRC" << EOF

$MARKER ──────────────────────────────────────────────────
# claude-local: routes Claude Code through dc1's local LLM stack
# Normal 'claude' still uses Anthropic cloud.
alias claude-local='ANTHROPIC_BASE_URL="http://${DC1_HOST}:${LITELLM_PORT}" ANTHROPIC_API_KEY="${LITELLM_KEY}" claude'
alias claude-local-ip='ANTHROPIC_BASE_URL="http://${DC1_IP}:${LITELLM_PORT}" ANTHROPIC_API_KEY="${LITELLM_KEY}" claude'
$MARKER end ──────────────────────────────────────────────
EOF
        pass "claude-local alias added to $BASHRC"
        info "claude-local-ip alias also added (uses IP directly, fallback if DNS breaks)"
    fi

    # ── Quick inference test ──────────────────────────────────────────────────
    header "Inference test"
    info "Sending test prompt to coder model via LiteLLM..."
    RESP=$(curl -sf --max-time 30 "http://${DC1_HOST}:${LITELLM_PORT}/v1/chat/completions" \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer ${LITELLM_KEY}" \
        -d '{"model":"local-coder [Qwen3-Coder-Next-80B]","messages":[{"role":"user","content":"Reply with only the word PONG"}],"max_tokens":10}' \
        2>/dev/null \
        | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'].strip())" \
        2>/dev/null || echo "ERROR")

    if [[ "$RESP" != "ERROR" && -n "$RESP" ]]; then
        pass "Inference OK — model replied: $RESP"
    else
        warn "Inference test failed — LiteLLM is reachable but model may still be loading"
        info "Try again in 60s or check: journalctl -u llm-coder -n 20 (on dc1)"
    fi

    # ── Summary ───────────────────────────────────────────────────────────────
    echo ""
    echo "========================================"
    echo "  Setup complete"
    echo "========================================"
    echo ""
    echo "  Run this in your current shell to activate:"
    echo "    source ~/.bashrc"
    echo ""
    echo "  Then launch Claude Code on the local stack:"
    echo "    claude-local"
    echo ""
    echo "  Inside Claude Code:"
    echo "    /model   — switch between local-coder and local-reasoner"
    echo ""
    echo "  Rollback if needed:"
    echo "    bash $(realpath "$0") --rollback"
    echo ""
}

# ── Entry point ───────────────────────────────────────────────────────────────
case "${1:-}" in
    --rollback) cmd_rollback ;;
    --status)   cmd_status   ;;
    "")         cmd_setup    ;;
    *) echo "Usage: bash $0 [--status | --rollback]"; exit 1 ;;
esac
