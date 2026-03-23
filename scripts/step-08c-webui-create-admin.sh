#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08c — Create Open WebUI Admin via API"
echo "========================================"; echo ""

# Prompt for credentials
read -rp "  Admin name    : " ADMIN_NAME
read -rp "  Admin email   : " ADMIN_EMAIL
read -rsp "  Admin password: " ADMIN_PASS
echo ""

[[ -z "$ADMIN_NAME" || -z "$ADMIN_EMAIL" || -z "$ADMIN_PASS" ]] \
    && fail "Name, email, and password are all required"

[[ ${#ADMIN_PASS} -lt 8 ]] && fail "Password must be at least 8 characters"

# Ensure signup is enabled in the running container
STACK_DIR=/home/charles/projects/llm-stack
COMPOSE="$STACK_DIR/docker-compose.yml"
[[ -f "$COMPOSE" ]] || fail "docker-compose.yml not found"

if docker inspect open-webui --format '{{range .Config.Env}}{{println .}}{{end}}' 2>/dev/null \
        | grep -q 'ENABLE_SIGNUP=false'; then
    info "Signup is disabled — enabling temporarily..."
    sed -i 's/ENABLE_SIGNUP=false/ENABLE_SIGNUP=true/' "$COMPOSE"
    cd "$STACK_DIR"
    docker compose up -d --force-recreate open-webui > /dev/null 2>&1
    sleep 5
    pass "Container restarted with signup enabled"
fi

info "Creating admin account via Open WebUI API..."
RESPONSE=$(curl -sf --max-time 10 http://localhost:3000/api/v1/auths/signup \
    -H "Content-Type: application/json" \
    -d "{\"name\":\"${ADMIN_NAME}\",\"email\":\"${ADMIN_EMAIL}\",\"password\":\"${ADMIN_PASS}\"}" \
    2>&1) || fail "API call failed — is Open WebUI running on :3000?"

# Check for error in response
if echo "$RESPONSE" | python3 -c "import sys,json; d=json.load(sys.stdin); exit(0 if 'token' in d else 1)" 2>/dev/null; then
    pass "Admin account created: $ADMIN_EMAIL"
else
    info "Response: $RESPONSE"
    fail "Account creation failed — see response above"
fi

# Lock signup back down
STACK_DIR=/home/charles/projects/llm-stack
COMPOSE="$STACK_DIR/docker-compose.yml"
if grep -q 'ENABLE_SIGNUP=true' "$COMPOSE"; then
    info "Disabling signup..."
    sed -i 's/ENABLE_SIGNUP=true/ENABLE_SIGNUP=false/' "$COMPOSE"
    cd "$STACK_DIR"
    docker compose up -d --force-recreate open-webui > /dev/null 2>&1
    sleep 3
    pass "Signup disabled — registration is now locked"
fi

echo ""
echo "  Log in at: http://dc1.seabryd.local:3000"
echo "  Email   : $ADMIN_EMAIL"
echo ""
echo ""; echo "========================================"
echo "  Admin account setup complete"
echo "========================================"; echo ""
