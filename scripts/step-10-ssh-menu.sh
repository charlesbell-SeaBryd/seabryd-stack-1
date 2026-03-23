#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 10 — SSH Login Menu Update"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

# Backup existing
mkdir -p /models/backups
if [[ -f /etc/profile.d/99-ssh-rescue.sh ]]; then
    BACKUP="/models/backups/99-ssh-rescue.sh.bak.$(date +%Y%m%d-%H%M%S)"
    cp /etc/profile.d/99-ssh-rescue.sh "$BACKUP"
    info "Backed up to $BACKUP"
else
    info "No existing 99-ssh-rescue.sh — creating from scratch"
fi

# Write updated SSH menu
cat > /etc/profile.d/99-ssh-rescue.sh << 'EOF'
#!/bin/bash
# SSH login menu — dc1.seabryd.local

echo ""
echo "========================================="
echo "  dc1.seabryd.local — SSH Admin Menu"
echo "========================================="
echo ""
printf "  %-22s " "RDP:"; systemctl is-active xrdp 2>/dev/null || echo "inactive"
printf "  %-22s " "SSH:"; systemctl is-active ssh 2>/dev/null || echo "inactive"
printf "  %-22s " "GTX-1080:"; nvidia-smi -i 0 --query-gpu=memory.used \
                                --format=csv,noheader,nounits 2>/dev/null \
                                | awk '{print $1 " MB used"}' || echo "error"
printf "  %-22s " "Coder:"; curl -sf --max-time 1 \
                              http://localhost:8080/health \
                              > /dev/null && echo "running" || echo "stopped"
printf "  %-22s " "Reasoner:"; curl -sf --max-time 1 \
                                http://localhost:8081/health \
                                > /dev/null && echo "running" || echo "stopped"
echo ""
echo "  1) Run rescue script"
echo "  2) Command line        <- emergency backdoor, always works"
echo "  3) LLM Management Menu"
echo ""
read -t 10 -p "Choice [2]: " choice

case "${choice:-2}" in
    1) sudo bash /home/charles/projects/RDP-Fix/rescue.sh ;;
    2|"") echo "" ;;
    3) /usr/local/bin/llm-menu ;;
    *) echo "" ;;
esac
EOF
pass "99-ssh-rescue.sh updated"

# Verify syntax
bash -n /etc/profile.d/99-ssh-rescue.sh && pass "SSH menu syntax OK" || fail "SSH menu syntax error"

echo ""
echo "  The LLM status lines and option 3 will appear on next SSH login."
echo ""
echo ""; echo "========================================"
echo "  SSH menu update complete"
echo "========================================"; echo ""
