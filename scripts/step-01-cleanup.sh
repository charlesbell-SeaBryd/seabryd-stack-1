#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 01 — Cleanup Old Stack"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

# ── Ollama ─────────────────────────────────────────────────────────────────────
info "Stopping and disabling Ollama"
systemctl stop ollama 2>/dev/null && info "ollama stopped" || info "ollama not running"
systemctl disable ollama 2>/dev/null && info "ollama disabled" || info "ollama not enabled"
if systemctl is-active --quiet ollama; then
    fail "Ollama still active"
else
    pass "Ollama service inactive"
fi

info "Removing ollama binary and supporting files"
rm -f /usr/local/bin/ollama
rm -rf /usr/local/lib/ollama
rm -f /etc/systemd/system/ollama.service
command -v ollama &>/dev/null && fail "ollama binary still found" || pass "ollama binary removed"

# ── vllm-playground (podman container + service) ───────────────────────────────
info "Stopping vllm-playground service"
systemctl stop vllm-playground 2>/dev/null && info "vllm-playground stopped" || info "not running"
systemctl disable vllm-playground 2>/dev/null && info "disabled" || info "not enabled"
rm -f /etc/systemd/system/vllm-playground.service
systemctl daemon-reload && pass "systemd daemon reloaded"
if systemctl is-active --quiet vllm-playground; then
    fail "vllm-playground still active"
else
    pass "vllm-playground service inactive"
fi

info "Removing vllm-playground container"
if command -v podman &>/dev/null; then
    podman rm -f vllm-playground 2>/dev/null && info "container removed" || info "container not found"
    if podman ps -a --format '{{.Names}}' 2>/dev/null | grep -q vllm-playground; then
        fail "vllm-playground container still present"
    else
        pass "vllm-playground container gone"
    fi
else
    info "podman not installed — skipping container removal"
    pass "vllm-playground container gone (podman absent)"
fi

# ── Remove llm-status alias from .bashrc ──────────────────────────────────────
TARGET_USER="${SUDO_USER:-charles}"
BASHRC="/home/${TARGET_USER}/.bashrc"
info "Checking $BASHRC for llm-status alias"
if [[ -f "$BASHRC" ]] && grep -q 'llm-status' "$BASHRC"; then
    sed -i '/alias llm-status=/d' "$BASHRC"
    pass "llm-status alias removed from $BASHRC"
else
    pass "llm-status not in $BASHRC (already clean)"
fi

echo ""; echo "========================================"
echo "  Cleanup complete"
echo "========================================"; echo ""
