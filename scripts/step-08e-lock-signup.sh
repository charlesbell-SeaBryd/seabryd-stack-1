#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08e — Lock Down Open WebUI Signup"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

STACK_DIR=/home/charles/projects/llm-stack
COMPOSE="$STACK_DIR/docker-compose.yml"

[[ -f "$COMPOSE" ]] || fail "docker-compose.yml not found"

sed -i 's/ENABLE_SIGNUP=true/ENABLE_SIGNUP=false/' "$COMPOSE"
grep -q 'ENABLE_SIGNUP=false' "$COMPOSE" || fail "Failed to update docker-compose.yml"
pass "docker-compose.yml updated"

cd "$STACK_DIR"
docker compose up -d --force-recreate open-webui \
    || fail "docker compose up failed"
sleep 4

ACTUAL=$(docker inspect open-webui --format '{{range .Config.Env}}{{println .}}{{end}}' | grep SIGNUP)
info "Running container: $ACTUAL"
[[ "$ACTUAL" == "ENABLE_SIGNUP=false" ]] && pass "Signup is locked down" \
    || fail "Container still has signup enabled — check docker-compose.yml"

echo ""
echo "  Self-registration is now disabled."
echo "  Add users via: Admin Panel → Users → Add User"
echo ""
echo ""; echo "========================================"
echo "  Signup locked"
echo "========================================"; echo ""
