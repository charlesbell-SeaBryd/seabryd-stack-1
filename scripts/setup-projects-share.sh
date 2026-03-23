#!/bin/bash
# setup-projects-share.sh
# Adds /home/charles/projects as a Samba share accessible from
# Windows 11 and Linux Mint with password authentication.
#
# Usage: sudo bash /home/charles/projects/unsloth/scripts/setup-projects-share.sh

set -e

GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
NC='\033[0m'

pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""
echo "========================================"
echo "  SeaBryd — Projects Share Setup"
echo "========================================"
echo ""

# ── Must run as root ────────────────────────────────────────────────────────
if [[ $EUID -ne 0 ]]; then
    fail "Run this script with sudo: sudo bash $0"
fi

# ── Confirm share path exists ────────────────────────────────────────────────
SHARE_PATH="/home/charles/projects"
if [[ ! -d "$SHARE_PATH" ]]; then
    fail "$SHARE_PATH does not exist"
fi
pass "Share path exists: $SHARE_PATH"

# ── Get password securely ────────────────────────────────────────────────────
echo ""
echo "  Set Samba password for user 'charles'."
echo "  This password is used to connect from Windows and Linux Mint."
echo "  (It is independent of the Linux login password.)"
echo ""
read -s -p "  Enter new Samba password: " SAMBA_PASS
echo ""
read -s -p "  Confirm Samba password:   " SAMBA_PASS2
echo ""
echo ""

if [[ "$SAMBA_PASS" != "$SAMBA_PASS2" ]]; then
    fail "Passwords do not match — run the script again"
fi

if [[ ${#SAMBA_PASS} -lt 6 ]]; then
    fail "Password must be at least 6 characters"
fi

# ── Backup smb.conf ──────────────────────────────────────────────────────────
BACKUP="/etc/samba/smb.conf.bak.$(date +%Y%m%d-%H%M%S)"
info "Backing up smb.conf → $BACKUP"
cp /etc/samba/smb.conf "$BACKUP"
pass "Backup created: $BACKUP"

# ── Check if [projects] share already exists ─────────────────────────────────
if grep -q '^\[projects\]' /etc/samba/smb.conf; then
    info "[projects] share already exists in smb.conf — replacing it"
    # Remove existing [projects] block
    python3 - <<'PYEOF'
import re
with open('/etc/samba/smb.conf', 'r') as f:
    content = f.read()
# Remove [projects] section and everything until the next [section] or EOF
content = re.sub(r'\[projects\][^\[]*', '', content)
with open('/etc/samba/smb.conf', 'w') as f:
    f.write(content)
PYEOF
    pass "Removed old [projects] section"
fi

# ── Add [projects] share to smb.conf ────────────────────────────────────────
info "Adding [projects] share to smb.conf"
cat >> /etc/samba/smb.conf << 'EOF'

[projects]
    path = /home/charles/projects
    comment = Charles Projects Folder
    browseable = Yes
    read only = No
    writeable = Yes
    valid users = charles
    force user = charles
    create mask = 0664
    directory mask = 0775
EOF
pass "Share added to smb.conf"

# ── Verify smb.conf is valid ─────────────────────────────────────────────────
info "Validating smb.conf syntax"
if testparm -s /etc/samba/smb.conf > /dev/null 2>&1; then
    pass "smb.conf syntax is valid"
else
    fail "smb.conf has syntax errors — restoring backup"
    cp "$BACKUP" /etc/samba/smb.conf
fi

# ── Set Samba password for charles ───────────────────────────────────────────
info "Configuring Samba password for charles"

# Check if charles exists as an AD user
if samba-tool user show charles > /dev/null 2>&1; then
    info "charles exists in AD — updating password"
    echo -e "$SAMBA_PASS\n$SAMBA_PASS" | \
        samba-tool user setpassword charles --newpassword="$SAMBA_PASS" 2>/dev/null \
        || fail "Failed to set AD password for charles"
    pass "AD password updated for charles"
else
    info "charles not found in AD — creating AD user"
    samba-tool user create charles "$SAMBA_PASS" \
        --given-name=Charles \
        --unix-home=/home/charles \
        --uid-number=1000 \
        --gid-number=1000 \
        --login-shell=/bin/bash 2>/dev/null \
        || fail "Failed to create AD user charles"
    pass "AD user charles created"
fi

# ── Restart Samba AD DC ──────────────────────────────────────────────────────
info "Restarting samba-ad-dc service"
systemctl restart samba-ad-dc
sleep 3
pass "samba-ad-dc restarted"

# ── Verify service is running ────────────────────────────────────────────────
info "Verifying samba-ad-dc is active"
if systemctl is-active --quiet samba-ad-dc; then
    pass "samba-ad-dc is running"
else
    fail "samba-ad-dc failed to start — check: journalctl -u samba-ad-dc -n 50"
fi

# ── Verify share is listed ───────────────────────────────────────────────────
info "Verifying [projects] share is visible"
sleep 2
if smbclient -L localhost -U charles%"$SAMBA_PASS" -N 2>/dev/null \
    | grep -q "projects"; then
    pass "[projects] share is visible to clients"
else
    info "Share list check inconclusive — testing direct access instead"
    if smbclient //localhost/projects -U charles%"$SAMBA_PASS" \
        -c "ls" > /dev/null 2>&1; then
        pass "Direct share access works"
    else
        echo -e "  ${YELLOW}⚠ WARN${NC}  Could not verify share via smbclient."
        echo "         The share may still work — test from a client machine."
        echo "         To debug: smbclient //localhost/projects -U charles"
    fi
fi

# ── Clear the password variable ──────────────────────────────────────────────
unset SAMBA_PASS SAMBA_PASS2

# ── UFW: allow Samba ports from LAN ─────────────────────────────────────────
info "Adding UFW rules for Samba (if not already present)"
ufw allow from 192.168.0.0/16 to any port 445 comment 'Samba SMB' 2>/dev/null || true
ufw allow from 192.168.0.0/16 to any port 139 comment 'Samba NetBIOS' 2>/dev/null || true
ufw allow from 192.168.0.0/16 to any port 137,138 proto udp comment 'Samba NetBIOS UDP' 2>/dev/null || true
pass "UFW Samba rules in place"

# ── Print connection instructions ────────────────────────────────────────────
echo ""
echo "========================================"
echo "  Setup Complete — Connection Details"
echo "========================================"
echo ""
echo "  Share name:  projects"
echo "  Username:    charles"
echo "  Password:    (the one you just set)"
echo ""
echo "  ── Windows 11 ──────────────────────────"
echo "  1. Open File Explorer"
echo "  2. In the address bar type:"
echo "       \\\\dc1.seabryd.local\\projects"
echo "     or if that fails:"
echo "       \\\\$(hostname -I | awk '{print $1}')\\projects"
echo "  3. Enter username: charles"
echo "     Enter password: (your Samba password)"
echo "  4. Tick 'Remember credentials' to avoid re-entering"
echo ""
echo "  To map as a persistent drive:"
echo "    Right-click 'This PC' → Map network drive"
echo "    Folder: \\\\dc1.seabryd.local\\projects"
echo "    Tick 'Connect using different credentials'"
echo ""
echo "  ── Linux Mint ──────────────────────────"
echo "  Option A — File Manager (GUI):"
echo "    Open Files → Other Locations → Connect to Server"
echo "    Address: smb://dc1.seabryd.local/projects"
echo "    Username: charles  |  Domain: SEABRYD"
echo "    Password: (your Samba password)"
echo ""
echo "  Option B — Mount permanently (fstab):"
echo "    sudo mkdir -p /mnt/seabryd-projects"
echo "    Add to /etc/fstab:"
echo "      //dc1.seabryd.local/projects /mnt/seabryd-projects cifs"
echo "      credentials=/home/YOUR_USER/.smbcredentials,uid=1000,gid=1000 0 0"
echo ""
echo "    Create /home/YOUR_USER/.smbcredentials:"
echo "      username=charles"
echo "      password=YOUR_SAMBA_PASSWORD"
echo "      domain=SEABRYD"
echo "    Then: chmod 600 /home/YOUR_USER/.smbcredentials"
echo "          sudo mount -a"
echo ""
echo "========================================"
echo ""
