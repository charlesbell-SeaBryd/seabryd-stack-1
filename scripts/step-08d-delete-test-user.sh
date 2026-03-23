#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08d — Remove Test Admin Account"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

EMAIL="test@test.com"
DB="/var/lib/docker/volumes/llm-stack_open-webui-data/_data/webui.db"

[[ -f "$DB" ]] || fail "webui.db not found at $DB"

# Show what we're about to delete
info "Users currently in database:"
sqlite3 "$DB" "SELECT email, role FROM user ORDER BY created_at;" 2>/dev/null \
    || fail "sqlite3 not installed — run: sudo apt-get install -y sqlite3"

echo ""
info "Deleting $EMAIL from all tables..."

# Open WebUI stores users across multiple tables
for TABLE in user auth; do
    COUNT=$(sqlite3 "$DB" "SELECT COUNT(*) FROM $TABLE WHERE email='$EMAIL';" 2>/dev/null || echo 0)
    if [[ "$COUNT" -gt 0 ]]; then
        sqlite3 "$DB" "DELETE FROM $TABLE WHERE email='$EMAIL';"
        pass "Removed from $TABLE"
    else
        info "$TABLE: no matching row"
    fi
done

echo ""
info "Remaining users:"
sqlite3 "$DB" "SELECT email, role FROM user ORDER BY created_at;"

echo ""
echo ""; echo "========================================"
echo "  Test account removed"
echo "========================================"; echo ""
