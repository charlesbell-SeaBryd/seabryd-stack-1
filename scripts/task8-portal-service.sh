#!/usr/bin/env bash
# Task 8: sudoers rule + systemd service for dc1-portal
# Run as: bash /tmp/setup-portal-service.sh
set -euo pipefail

echo "==> Step 1: Generating sudoers rule from services manifest..."
UNITS=$(python3 - << 'EOF'
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
units = [s['unit'] for s in data['services'] if s.get('unit') and s['unit'] not in (None, 'None', 'null')]
for u in units:
    for action in ['start', 'stop', 'restart']:
        print(f"charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl {action} {u}")
EOF
)

echo "$UNITS"
echo "$UNITS" | sudo tee /etc/sudoers.d/dc1-portal > /dev/null
sudo chmod 440 /etc/sudoers.d/dc1-portal
sudo visudo -c -f /etc/sudoers.d/dc1-portal
echo "==> Sudoers rule written OK"

echo ""
echo "==> Step 2: Writing systemd service unit..."
sudo tee /etc/systemd/system/dc1-portal.service > /dev/null << 'UNIT'
[Unit]
Description=dc1 Server Management Portal
After=network.target

[Service]
Type=simple
User=charles
WorkingDirectory=/opt/dc1-portal
ExecStart=/opt/dc1-portal/venv/bin/uvicorn main:app --host 0.0.0.0 --port 8500
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
UNIT
echo "==> Service unit written"

echo ""
echo "==> Step 3: Enabling and starting dc1-portal..."
sudo systemctl daemon-reload
sudo systemctl enable --now dc1-portal
sleep 2
sudo systemctl status dc1-portal --no-pager

echo ""
echo "==> Step 4: Verifying portal responds on :8500..."
HTTP=$(curl -s -o /dev/null -w "%{http_code}" http://localhost:8500/login)
if [[ "$HTTP" == "200" ]]; then
    echo "==> Portal is up — /login returned 200"
else
    echo "ERROR: /login returned $HTTP (expected 200)"
    exit 1
fi

echo ""
echo "==> All steps complete."
echo ""
echo "IMPORTANT: Change the default portal password before using:"
echo "  sudo nano /etc/dc1/portal.env"
echo "  sudo systemctl restart dc1-portal"
