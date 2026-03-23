#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08b — Open WebUI First Admin Setup"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

STACK_DIR=/home/charles/projects/llm-stack
COMPOSE="$STACK_DIR/docker-compose.yml"

[[ -f "$COMPOSE" ]] || fail "docker-compose.yml not found — run step-08 first"

# Enable signup temporarily so first admin can register
info "Enabling signup temporarily..."
sed -i 's/ENABLE_SIGNUP=false/ENABLE_SIGNUP=true/' "$COMPOSE"
grep -q 'ENABLE_SIGNUP=true' "$COMPOSE" || fail "Failed to patch docker-compose.yml"
pass "Signup enabled"

# Recreate the container with the new setting
cd "$STACK_DIR"
docker compose up -d --force-recreate open-webui \
    || fail "docker compose up failed"
sleep 4
docker ps --format '{{.Names}}' | grep -qF open-webui \
    || fail "open-webui container not running"
pass "Open WebUI restarted with signup enabled"

echo ""
echo "  ══════════════════════════════════════════════════"
echo "  Go to http://dc1.seabryd.local:3000 NOW"
echo "  Create your admin account (name, email, password)"
echo "  Then come back here and press Enter."
echo "  ══════════════════════════════════════════════════"
echo ""
read -rp "  Press Enter once admin account is created: "

# Lock signup back down
info "Disabling signup..."
sed -i 's/ENABLE_SIGNUP=true/ENABLE_SIGNUP=false/' "$COMPOSE"
grep -q 'ENABLE_SIGNUP=false' "$COMPOSE" || fail "Failed to restore docker-compose.yml"

cd "$STACK_DIR"
docker compose up -d --force-recreate open-webui \
    || fail "docker compose up failed"
sleep 4
docker ps --format '{{.Names}}' | grep -qF open-webui \
    || fail "open-webui container not running"
pass "Open WebUI restarted with signup disabled"

echo ""
echo "  Admin account created. Self-registration is locked."
echo "  Add other users: Admin Panel → Users → Add User"
echo ""
echo ""; echo "========================================"
echo "  WebUI admin setup complete"
echo "========================================"; echo ""
