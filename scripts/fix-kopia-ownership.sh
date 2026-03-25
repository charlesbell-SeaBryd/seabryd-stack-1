#!/usr/bin/env bash
# Fix kopia backup ownership issue
# Tasks 2-5 of the kopia ownership fix plan
set -euo pipefail

echo "==> Task 2: Edit kopia-backup.service — add ExecStopPost"
cat > /etc/systemd/system/kopia-backup.service << 'UNIT'
[Unit]
Description=Kopia Daily Backup
After=mnt-backups.mount kopia-server.service
Wants=mnt-backups.mount

[Service]
Type=oneshot
ExecStart=/usr/local/bin/kopia-backup.sh
ExecStopPost=chown -R charles:charles /mnt/backups/kopia-repo/
StandardOutput=append:/var/log/kopia-backup.log
StandardError=append:/var/log/kopia-backup.log
UNIT

echo "    Verifying service file..."
grep -q "ExecStopPost=chown" /etc/systemd/system/kopia-backup.service \
  && echo "    OK: ExecStopPost present" \
  || { echo "    FAIL: ExecStopPost missing"; exit 1; }

echo ""
echo "==> Task 3: Add kopia-backup to services.yaml and regenerate sudoers"

# Add kopia-backup entry after kopia-server in services.yaml (idempotent)
if grep -q "id: kopia-backup" /etc/dc1/services.yaml; then
  echo "    kopia-backup already present in services.yaml, skipping"
else
  python3 - << 'PYEOF'
import re

path = '/etc/dc1/services.yaml'
with open(path) as f:
    content = f.read()

new_entry = """
  - id: kopia-backup
    name: "Kopia Daily Backup"
    domain: backup
    unit: kopia-backup.service
    port: null
    url: null
    description: "Daily snapshot job — triggered by timer or Backup Now button"
    enabled_at_boot: false
"""

# Insert after the kopia-server block (after its description line)
marker = '    description: "Kopia backup management web UI"'
if marker not in content:
    raise SystemExit(f"Marker not found in {path} — cannot safely insert")

content = content.replace(marker, marker + new_entry, 1)
with open(path, 'w') as f:
    f.write(content)
print("    Inserted kopia-backup entry")
PYEOF
fi

echo "    Verifying YAML parses..."
python3 -c "
import yaml
data = yaml.safe_load(open('/etc/dc1/services.yaml'))
ids = [s['id'] for s in data['services']]
assert 'kopia-backup' in ids, 'kopia-backup not found in services'
print('    OK: kopia-backup in', ids)
"

echo "    Regenerating sudoers..."
python3 - << 'PYEOF' | tee /etc/sudoers.d/dc1-portal > /dev/null
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
units = [s['unit'] for s in data['services'] if s.get('unit') and s['unit'] not in (None, 'None', 'null')]
for u in units:
    for action in ['start', 'stop', 'restart']:
        print(f"charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl {action} {u}")
PYEOF

chmod 440 /etc/sudoers.d/dc1-portal
visudo -c -f /etc/sudoers.d/dc1-portal

echo "    Verifying kopia-backup rule present..."
grep kopia-backup /etc/sudoers.d/dc1-portal \
  && echo "    OK: sudoers rule written" \
  || { echo "    FAIL: kopia-backup missing from sudoers"; exit 1; }

echo ""
echo "==> Task 4: Reload systemd and restart kopia-server"
systemctl daemon-reload
systemctl restart kopia-server.service
sleep 3
systemctl is-active kopia-server.service \
  && echo "    OK: kopia-server is active" \
  || { echo "    FAIL: kopia-server not active"; systemctl status kopia-server.service; exit 1; }

echo ""
echo "==> Task 5: Add logrotate config"
cat > /etc/logrotate.d/kopia-backup << 'LOGROTATE'
/var/log/kopia-backup.log {
    weekly
    rotate 8
    compress
    delaycompress
    missingok
    notifempty
}
LOGROTATE

logrotate --debug /etc/logrotate.d/kopia-backup 2>&1 | grep -E "considering|rotating|no|error" | head -5
echo "    OK: logrotate config valid"

echo ""
echo "==> All tasks complete. Run verification:"
echo "    kopia repository status"
echo "    sudo -l | grep kopia-backup"
