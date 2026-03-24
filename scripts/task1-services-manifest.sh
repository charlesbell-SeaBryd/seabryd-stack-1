#!/usr/bin/env bash
# Task 1: Create /etc/dc1/services.yaml services manifest
# Run as: bash /home/charles/projects/unsloth/scripts/task1-services-manifest.sh
set -euo pipefail

echo "==> Step 1: Creating /etc/dc1/ directory..."
sudo mkdir -p /etc/dc1

echo "==> Step 2: Writing /etc/dc1/services.yaml..."
sudo tee /etc/dc1/services.yaml > /dev/null << 'YAML'
services:
  # ── LLM ─────────────────────────────────────────
  - id: llm-coder
    name: "LLM Coder Server"
    domain: llm
    unit: llm-coder.service
    port: 8080
    url: "http://dc1.seabryd.local:8080"
    gpu: "1,2"
    description: "llama.cpp coder inference — Qwen3 series"
    enabled_at_boot: false

  - id: llm-reasoner
    name: "LLM Reasoner Server"
    domain: llm
    unit: llm-reasoner.service
    port: 8081
    url: "http://dc1.seabryd.local:8081"
    gpu: "3,4"
    description: "llama.cpp reasoner inference"
    enabled_at_boot: false

  - id: litellm
    name: "LiteLLM Proxy"
    domain: llm
    unit: litellm.service
    port: 4000
    url: "http://dc1.seabryd.local:4000"
    description: "OpenAI-compatible API proxy for all LAN clients"
    enabled_at_boot: true

  - id: open-webui
    name: "Open WebUI"
    domain: llm
    unit: null
    port: 3000
    url: "http://dc1.seabryd.local:3000"
    description: "Visual chat UI — connects to LiteLLM proxy"
    enabled_at_boot: true

  - id: unsloth-studio
    name: "Unsloth Studio"
    domain: llm
    unit: null
    port: 8888
    url: "http://dc1.seabryd.local:8888"
    description: "Fine-tuning UI — on-demand, claims all GPUs"
    enabled_at_boot: false

  # ── Media ────────────────────────────────────────
  - id: jellyfin
    name: "Jellyfin"
    domain: media
    unit: jellyfin.service
    port: 8096
    url: "http://dc1.seabryd.local:8096"
    description: "Media server with GTX 1080 NVENC transcoding"
    enabled_at_boot: true

  # ── Backup ───────────────────────────────────────
  - id: kopia-server
    name: "Kopia Backup UI"
    domain: backup
    unit: kopia-server.service
    port: 51515
    url: "http://dc1.seabryd.local:51515"
    description: "Kopia backup management web UI"
    enabled_at_boot: true

  # ── System ───────────────────────────────────────
  - id: portainer
    name: "Portainer"
    domain: system
    unit: null
    port: 9443
    url: "https://dc1.seabryd.local:9443"
    description: "Docker container management"
    enabled_at_boot: true

  - id: xrdp
    name: "XRDP"
    domain: system
    unit: xrdp.service
    port: 3389
    url: null
    description: "Remote desktop (RDP) access"
    enabled_at_boot: true

  - id: samba-ad-dc
    name: "Samba AD DC"
    domain: system
    unit: samba-ad-dc.service
    port: 445
    url: null
    description: "Samba Active Directory domain controller"
    enabled_at_boot: true

  - id: nfs-server
    name: "NFS Server"
    domain: system
    unit: nfs-server.service
    port: 2049
    url: null
    description: "NFS file sharing"
    enabled_at_boot: true

  - id: dc1-portal
    name: "dc1-portal"
    domain: system
    unit: dc1-portal.service
    port: 8500
    url: "http://dc1.seabryd.local:8500"
    description: "Web management portal — this app"
    enabled_at_boot: true
YAML

echo "==> Step 3: Setting permissions..."
sudo chown root:charles /etc/dc1/services.yaml
sudo chmod 640 /etc/dc1/services.yaml

echo "==> Step 4: Verifying file is readable..."
head -5 /etc/dc1/services.yaml

python3 -c "
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
count = len(data['services'])
print(f'Loaded {count} services')
for s in data['services']:
    print(f'  {s[\"id\"]:20s} {s[\"domain\"]:8s} {str(s.get(\"unit\",\"null\"))}')
if count != 12:
    print(f'ERROR: Expected 12 services, got {count}')
    exit(1)
else:
    print('OK: service count matches expected 12')
"

echo ""
echo "==> Step 5: Initializing git repo and committing docs..."
cd /home/charles/projects/unsloth
git init
git add docs/
git commit -m "docs: add server management portal spec and implementation plan"

echo ""
echo "==> All steps complete."
