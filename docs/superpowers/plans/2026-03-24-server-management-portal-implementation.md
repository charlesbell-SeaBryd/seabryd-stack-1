# Server Management Portal Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace `llm-menu` with a domain-organized `dc1-menu` covering all server services, driven by a shared YAML manifest, auto-launching on SSH; then build a FastAPI web portal at `:8500` providing the same controls in a browser with live log streaming and an embedded wiki.

**Architecture:** A shared services manifest at `/etc/dc1/services.yaml` is the single source of truth for all managed services. Phase 1 (`dc1-menu`) is a bash script that reads the manifest for status display and contains all service control logic. Phase 2 (`dc1-portal`) is a FastAPI app that reads the same manifest and exposes a browser UI with service cards, SSE log streaming, and Markdown wiki pages.

**Tech Stack:** Bash 5 (dc1-menu), Python 3 / FastAPI / Uvicorn / Jinja2 / itsdangerous (dc1-portal), pytest + httpx (tests), systemd (deployment)

---

## Scope Note

This plan has two phases. Phase 2 depends on the manifest created in Phase 1. Each phase produces independently usable, testable software — do not start Phase 2 until Phase 1 is verified working.

---

## File Map

### Created
| File | Responsibility |
|------|---------------|
| `/etc/dc1/services.yaml` | Shared services manifest — single source of truth |
| `/etc/dc1/portal.env` | Portal password + session secret |
| `/usr/local/bin/dc1-menu` | Text menu — all server management via SSH |
| `/opt/dc1-portal/main.py` | FastAPI app — routing, auth, service control, SSE |
| `/opt/dc1-portal/manifest.py` | Manifest reader with hot-reload via watchdog |
| `/opt/dc1-portal/services.py` | systemctl subprocess calls + status polling |
| `/opt/dc1-portal/wiki_gen.py` | Auto-generates index.md and ports.md from manifest |
| `/opt/dc1-portal/requirements.txt` | fastapi, uvicorn, python-dotenv, watchdog, markdown, itsdangerous, python-multipart |
| `/opt/dc1-portal/templates/base.html` | Base Jinja2 template (top nav, auth check, SSE JS) |
| `/opt/dc1-portal/templates/login.html` | Login form |
| `/opt/dc1-portal/templates/dashboard.html` | Service cards grid |
| `/opt/dc1-portal/templates/domain.html` | Filtered domain view (reused for LLM/Media/Backup/System) |
| `/opt/dc1-portal/templates/wiki.html` | Wiki page renderer |
| `/opt/dc1-portal/static/style.css` | Minimal dark theme CSS |
| `/opt/dc1-portal/static/logs.js` | SSE log panel — open/close/stream |
| `/opt/dc1-portal/wiki/llm-stack.md` | LLM stack documentation |
| `/opt/dc1-portal/wiki/media.md` | Jellyfin documentation |
| `/opt/dc1-portal/wiki/storage-backup.md` | Storage and backup documentation |
| `/opt/dc1-portal/wiki/system.md` | System/hardware documentation |
| `/opt/dc1-portal/wiki/recovery.md` | Emergency recovery runbook |
| `/etc/systemd/system/dc1-portal.service` | Portal systemd unit |
| `/etc/sudoers.d/dc1-portal` | Passwordless systemctl for charles |
| `~/projects/unsloth/tests/test_portal.py` | pytest tests for FastAPI endpoints |

### Modified
| File | Change |
|------|--------|
| `/home/charles/.bashrc` | Add SSH auto-launch guard for dc1-menu |

### Replaced
| Old | New |
|-----|-----|
| `/usr/local/bin/llm-menu` | `/usr/local/bin/dc1-menu` |

---

## Phase 1 — Manifest + dc1-menu

### Task 1: Create services manifest

**Files:**
- Create: `/etc/dc1/services.yaml`

- [ ] **Step 1: Create the `/etc/dc1/` directory**

```bash
sudo mkdir -p /etc/dc1
```

- [ ] **Step 2: Write the services manifest**

```bash
sudo tee /etc/dc1/services.yaml > /dev/null << 'EOF'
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
EOF
```

- [ ] **Step 3: Set permissions**

```bash
sudo chown root:charles /etc/dc1/services.yaml
sudo chmod 640 /etc/dc1/services.yaml
```

- [ ] **Step 4: Verify file is readable by charles**

```bash
cat /etc/dc1/services.yaml | head -5
# Expected: first 5 lines of YAML with no permission error
```

- [ ] **Step 5: Commit**

```bash
cd /home/charles/projects/unsloth
git add docs/superpowers/specs/2026-03-24-server-management-portal-design.md
git add docs/superpowers/plans/2026-03-24-server-management-portal-implementation.md
git commit -m "docs: add server management portal spec and implementation plan"
```

---

### Task 2: Write dc1-menu — skeleton and dashboard

**Files:**
- Create: `/usr/local/bin/dc1-menu`

The menu reads `services.yaml` to display status. The `yq` tool parses YAML in bash. Check if it's installed first; if not, use a Python fallback.

- [ ] **Step 1: Check for yaml parsing tool**

```bash
which yq 2>/dev/null || python3 -c "import yaml; print('python yaml ok')"
# If yq missing and python yaml missing: sudo apt install python3-yaml
```

- [ ] **Step 2: Write the menu skeleton with dashboard**

Create `/usr/local/bin/dc1-menu`:

```bash
sudo tee /usr/local/bin/dc1-menu > /dev/null << 'MENUEOF'
#!/bin/bash
# dc1-menu — SeaBryd Server Management Menu
# /usr/local/bin/dc1-menu

MANIFEST=/etc/dc1/services.yaml
LLAMA_SERVER=/models/llama-cpp/src/llama.cpp/build/bin/llama-server
LLAMA_BENCH=/models/llama-cpp/src/llama.cpp/build/bin/llama-bench
HUB=/models/huggingface/hub
HF_CLI=/home/charles/.local/bin/hf
STACK_DIR=/home/charles/projects/llm-stack
LITELLM_CONFIG=/home/charles/litellm_config.yaml
ENV_FILE="$STACK_DIR/.env"
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' "$ENV_FILE" 2>/dev/null | cut -d= -f2- || echo "llmpass")

# ── YAML helpers (python fallback) ──────────────────────────────────────────
# Parse services.yaml to get field for a service id
# Usage: yaml_get <id> <field>
yaml_get() {
    local ID=$1 FIELD=$2
    python3 - "$MANIFEST" "$ID" "$FIELD" << 'PYEOF'
import sys, yaml
manifest_path, svc_id, field = sys.argv[1], sys.argv[2], sys.argv[3]
with open(manifest_path) as f:
    data = yaml.safe_load(f)
for svc in data.get('services', []):
    if svc.get('id') == svc_id:
        val = svc.get(field)
        print('' if val is None else str(val))
        break
PYEOF
}

# Get all service ids, optionally filtered by domain
# Usage: yaml_ids [domain]
yaml_ids() {
    local DOMAIN=${1:-}
    python3 - "$MANIFEST" "$DOMAIN" << 'PYEOF'
import sys, yaml
manifest_path, domain = sys.argv[1], sys.argv[2]
with open(manifest_path) as f:
    data = yaml.safe_load(f)
for svc in data.get('services', []):
    if not domain or svc.get('domain') == domain:
        print(svc['id'])
PYEOF
}

# ── Status helpers ───────────────────────────────────────────────────────────
get_unit_status() {
    local UNIT=$1
    [[ -z "$UNIT" || "$UNIT" == "None" ]] && echo "docker" && return
    systemctl is-active "$UNIT" 2>/dev/null || echo "inactive"
}

get_status_indicator() {
    local STATUS=$1
    case "$STATUS" in
        active)   echo "●" ;;   # green in terminal via tput or plain
        inactive|failed) echo "○" ;;
        docker)   echo "◆" ;;
        *)        echo "?" ;;
    esac
}

get_model_name() {
    local PORT=$1
    curl -sf --max-time 1 "http://localhost:${PORT}/v1/models" 2>/dev/null \
    | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print(d['data'][0]['id'])
except:
    print('')" 2>/dev/null || echo ""
}

show_dashboard_status() {
    echo "  STATUS"
    echo "  --------------------------------------------------"
    while IFS= read -r ID; do
        local UNIT NAME GPU URL
        UNIT=$(yaml_get "$ID" unit)
        NAME=$(yaml_get "$ID" name)
        GPU=$(yaml_get "$ID" gpu)
        local STATUS INDICATOR EXTRA=""
        STATUS=$(get_unit_status "$UNIT")
        INDICATOR=$(get_status_indicator "$STATUS")
        # Extra info for LLM services
        if [[ "$ID" == "llm-coder" ]] && [[ "$STATUS" == "active" ]]; then
            EXTRA=" → $(get_model_name 8080)"
        elif [[ "$ID" == "llm-reasoner" ]] && [[ "$STATUS" == "active" ]]; then
            EXTRA=" → $(get_model_name 8081)"
        fi
        [[ -n "$GPU" && "$GPU" != "None" ]] && EXTRA="$EXTRA  GPU $GPU"
        printf "  %s %-28s %s%s\n" "$INDICATOR" "$NAME" "$STATUS" "$EXTRA"
    done < <(yaml_ids)
    echo ""
}

# ── Main menu loop ───────────────────────────────────────────────────────────
while true; do
    clear
    echo ""
    echo "════════════════════════════════════════"
    echo "  SeaBryd dc1.seabryd.local"
    echo "════════════════════════════════════════"
    echo ""
    show_dashboard_status
    echo "  NAVIGATE"
    echo "  --------"
    echo "  1)  LLM Stack"
    echo "  2)  Media"
    echo "  3)  Storage & Backup"
    echo "  4)  System"
    echo "  5)  Web UIs — quick links"
    echo "  0)  Exit to shell"
    echo ""
    read -rp "  Choice: " CHOICE
    case "$CHOICE" in
        1) menu_llm ;;
        2) menu_media ;;
        3) menu_storage ;;
        4) menu_system ;;
        5) menu_webuis ;;
        0) echo ""; exit 0 ;;
        *) echo "  Invalid" ;;
    esac
done
MENUEOF
```

- [ ] **Step 3: Make it executable**

```bash
sudo chmod +x /usr/local/bin/dc1-menu
```

- [ ] **Step 4: Test the skeleton launches without errors**

```bash
# dc1-menu will fail because menu_llm etc. are not defined yet — that's expected
# Just verify it loads yaml correctly:
python3 - /etc/dc1/services.yaml << 'EOF'
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
print(f"Loaded {len(data['services'])} services")
for s in data['services']:
    print(f"  {s['id']:20s} {s['domain']:8s} {s.get('unit','null')}")
EOF
# Expected: 13 services listed with ids, domains, units
```

---

### Task 3: Implement LLM submenu (porting llm-menu logic)

**Files:**
- Modify: `/usr/local/bin/dc1-menu` (append submenu functions before the main loop)

The LLM submenu ports all logic from `/usr/local/bin/llm-menu`: switch_model, download_model_prompt, run_quality_tests, run_mcp_test, run_benchmark. Those functions are proven; copy them verbatim and call them from the new menu structure.

- [ ] **Step 1: Read existing llm-menu to extract reusable functions**

```bash
grep -n "^switch_model\|^download_model\|^run_quality\|^run_mcp\|^run_bench" /usr/local/bin/llm-menu
# Note the line numbers of each function
```

- [ ] **Step 2: Append LLM submenu to dc1-menu**

Add this block to `/usr/local/bin/dc1-menu` **before** the `while true` main loop. Insert using `sudo tee -a` or edit with sudo:

```bash
# ── LLM submenu helpers (ported from llm-menu) ──────────────────────────────

switch_model() {
    # [COPY VERBATIM from /usr/local/bin/llm-menu lines covering switch_model()]
    # The function signature and all internal logic stays identical.
    # Only change: it's now called from menu_llm instead of case 7/8.
    :
}

download_model_prompt() {
    # [COPY VERBATIM from /usr/local/bin/llm-menu]
    :
}

run_quality_tests() {
    # [COPY VERBATIM from /usr/local/bin/llm-menu]
    :
}

run_mcp_test() {
    # [COPY VERBATIM from /usr/local/bin/llm-menu]
    :
}

run_benchmark() {
    # [COPY VERBATIM from /usr/local/bin/llm-menu]
    :
}

menu_llm() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack"
        echo "  ════════════════════════════════"
        echo ""
        local cs rs ls ws
        cs=$(get_unit_status llm-coder.service)
        rs=$(get_unit_status llm-reasoner.service)
        ls=$(get_unit_status litellm.service)
        ws=$(curl -sf --max-time 1 http://localhost:3000 > /dev/null 2>&1 && echo active || echo inactive)
        printf "  %-28s %s\n" "Coder  (llm-coder):"    "$cs"
        printf "  %-28s %s\n" "Reasoner (llm-reasoner):" "$rs"
        printf "  %-28s %s\n" "LiteLLM:"                "$ls"
        printf "  %-28s %s\n" "Open WebUI:"             "$ws"
        echo ""
        echo "  CONTROL"
        echo "  1)  Start coder server"
        echo "  2)  Stop coder server"
        echo "  3)  Start reasoner server"
        echo "  4)  Stop reasoner server"
        echo "  5)  Start both servers"
        echo "  6)  Stop both servers"
        echo "  7)  Switch coder model"
        echo "  8)  Switch reasoner model"
        echo "  9)  Start Unsloth Studio  ⚠ stops inference first"
        echo " 10)  Stop Unsloth Studio"
        echo ""
        echo "  MONITOR"
        echo " 11)  Live GPU monitor (nvitop)"
        echo " 12)  Tail coder logs"
        echo " 13)  Tail reasoner logs"
        echo " 14)  Tail LiteLLM logs"
        echo " 15)  Show LiteLLM model list + API status"
        echo ""
        echo "  MODELS"
        echo " 16)  Download model from HuggingFace"
        echo " 17)  List downloaded models + sizes"
        echo ""
        echo "  TESTING"
        echo " 18)  Run quality test suite"
        echo " 19)  Run MCP connectivity test"
        echo " 20)  Benchmark coder model (llama-bench)"
        echo " 21)  GPU health (nvidia-smi full)"
        echo ""
        echo "  MAINTENANCE"
        echo " 22)  Restart LiteLLM"
        echo " 23)  Rebuild llama.cpp"
        echo " 24)  Show LiteLLM Prometheus metrics"
        echo " 25)  Disk usage (/models)"
        echo ""
        echo "  REFERENCE"
        echo " 26)  Services & ports reference"
        echo " 27)  GPU assignment reference"
        echo " 28)  LiteLLM config"
        echo " 29)  File & directory layout"
        echo ""
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  sudo systemctl start llm-coder;    echo "Starting..."; sleep 2 ;;
            2)  sudo systemctl stop  llm-coder;    echo "Stopping..."; sleep 1 ;;
            3)  sudo systemctl start llm-reasoner; echo "Starting..."; sleep 2 ;;
            4)  sudo systemctl stop  llm-reasoner; echo "Stopping..."; sleep 1 ;;
            5)  sudo systemctl start llm-coder llm-reasoner; sleep 2 ;;
            6)  sudo systemctl stop  llm-coder llm-reasoner; sleep 1 ;;
            7)  switch_model "coder" ;;
            8)  switch_model "reasoner" ;;
            9)  if sudo systemctl is-active --quiet llm-coder || \
                   sudo systemctl is-active --quiet llm-reasoner; then
                    echo "  ⚠ Inference services are running."
                    echo "  Unsloth Studio claims ALL GPUs — stopping both services."
                    read -rp "  Proceed? [y/N]: " CONFIRM
                    [[ "$CONFIRM" == "y" ]] || continue
                    sudo systemctl stop llm-coder llm-reasoner
                fi
                docker compose -f "$STACK_DIR/docker-compose.yml" up -d unsloth-studio
                echo "  Unsloth Studio started — http://dc1.seabryd.local:8888"
                read -rp "  Press Enter..." ;;
           10)  docker compose -f "$STACK_DIR/docker-compose.yml" stop unsloth-studio
                echo "  Stopped."; sleep 1 ;;
           11)  nvitop ;;
           12)  journalctl -u llm-coder    -f ;;
           13)  journalctl -u llm-reasoner -f ;;
           14)  journalctl -u litellm      -f ;;
           15)  curl -s http://localhost:4000/v1/models \
                    -H "Authorization: Bearer $MASTER_KEY" \
                    | python3 -m json.tool 2>/dev/null
                read -rp "  Press Enter..." ;;
           16)  download_model_prompt; read -rp "  Press Enter..." ;;
           17)  echo ""
                find "$HUB" -name '*.gguf' -type f | sort | while read -r f; do
                    printf "  %-70s %s\n" "$(realpath --relative-to="$HUB" "$f")" "$(du -sh "$f" | cut -f1)"
                done
                echo "  Total: $(du -sh "$HUB" | cut -f1)"
                read -rp "  Press Enter..." ;;
           18)  echo "  1=coder(:8080) 2=reasoner(:8081)"; read -rp "  Choice: " SRV
                [[ "$SRV" == "1" ]] && run_quality_tests 8080 "coder" || run_quality_tests 8081 "reasoner"
                read -rp "  Press Enter..." ;;
           19)  run_mcp_test; read -rp "  Press Enter..." ;;
           20)  run_benchmark; read -rp "  Press Enter..." ;;
           21)  nvidia-smi -q; read -rp "  Press Enter..." ;;
           22)  sudo systemctl restart litellm; echo "Restarted."; sleep 2 ;;
           23)  sudo cmake --build /models/llama-cpp/src/llama.cpp/build --config Release -j"$(nproc)"
                read -rp "  Press Enter..." ;;
           24)  curl -s http://localhost:4000/metrics 2>/dev/null | head -50
                read -rp "  Press Enter..." ;;
           25)  df -h /models; du -sh "$HUB"/*.gguf 2>/dev/null | sort -k2
                read -rp "  Press Enter..." ;;
           26)  echo ""
                printf "  %-25s %-8s %-10s %s\n" Service Port Auto Manager
                while IFS= read -r ID; do
                    printf "  %-25s %-8s %-10s %s\n" \
                        "$(yaml_get "$ID" name)" \
                        "$(yaml_get "$ID" port)" \
                        "$(yaml_get "$ID" enabled_at_boot)" \
                        "$(yaml_get "$ID" unit)"
                done < <(yaml_ids)
                read -rp "  Press Enter..." ;;
           27)  echo ""
                printf "  %-20s %-22s %s\n" Slot "nvidia-smi GPUs" Purpose
                printf "  %-20s %-22s %s\n" "Coder"    "GPU 1,2 (PCIE)" "Qwen3-Coder-Next"
                printf "  %-20s %-22s %s\n" "Reasoner" "GPU 3,4 (SXM2)" "Reasoning model"
                printf "  %-20s %-22s %s\n" "Excluded" "GPU 0 (GTX 1080)" "Display only"
                read -rp "  Press Enter..." ;;
           28)  cat "$LITELLM_CONFIG"; read -rp "  Press Enter..." ;;
           29)  echo ""
                echo "  /models/huggingface/hub/                ← GGUF model files"
                echo "  /models/llama-cpp/current-coder.gguf    ← active coder symlink"
                echo "  /models/llama-cpp/current-reasoner.gguf ← active reasoner symlink"
                echo "  /home/charles/litellm_config.yaml"
                echo "  /home/charles/projects/llm-stack/.env"
                echo "  /etc/dc1/services.yaml"
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid" ;;
        esac
    done
}
```

> **Important:** After writing the stubs above, copy the actual function bodies from `/usr/local/bin/llm-menu`:
> - `switch_model()` — lines covering that function
> - `download_model_prompt()` — its function body
> - `run_quality_tests()` — its function body
> - `run_mcp_test()` — its function body
> - `run_benchmark()` — its function body

- [ ] **Step 3: Test LLM submenu launches**

```bash
# Run dc1-menu in a test mode — just navigate to LLM and back out
dc1-menu
# Navigate: press 1 (LLM Stack), verify submenu appears without errors
# Press 0 to go back, then 0 to exit
```

---

### Task 4: Implement Media, Storage & Backup, System, and Web UIs submenus

**Files:**
- Modify: `/usr/local/bin/dc1-menu` (append remaining submenu functions)

- [ ] **Step 1: Append Media, Storage, System, and Web UIs functions**

Add before the `while true` main loop:

```bash
menu_media() {
    while true; do
        clear
        echo ""
        echo "  Media"
        echo "  ════════════════════════════════"
        echo ""
        printf "  %-28s %s\n" "Jellyfin:" "$(get_unit_status jellyfin.service)"
        echo ""
        echo "  1)  Start Jellyfin"
        echo "  2)  Stop Jellyfin"
        echo "  3)  Tail Jellyfin logs"
        echo "  4)  Show media library disk usage"
        echo "  5)  Print Jellyfin URL"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1) sudo systemctl start jellyfin; sleep 2 ;;
            2) sudo systemctl stop  jellyfin; sleep 1 ;;
            3) journalctl -u jellyfin -f ;;
            4) echo ""; df -h /mnt/movies /mnt/tvshows 2>/dev/null
               read -rp "  Press Enter..." ;;
            5) echo "  http://dc1.seabryd.local:8096"
               read -rp "  Press Enter..." ;;
            0) return ;;
            *) echo "  Invalid" ;;
        esac
    done
}

menu_storage() {
    while true; do
        clear
        echo ""
        echo "  Storage & Backup"
        echo "  ════════════════════════════════"
        echo ""
        printf "  %-28s %s\n" "Kopia server:" "$(get_unit_status kopia-server.service)"
        echo ""
        echo "  1)  Show mount status (all drives)"
        echo "  2)  Show disk usage overview"
        echo "  3)  Run Kopia backup now"
        echo "  4)  Show last backup log"
        echo "  5)  Tail backup logs"
        echo "  6)  Run model archiver now"
        echo "  7)  Drive health (smartctl)"
        echo "  8)  Print Kopia UI URL"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1) echo ""; lsblk -o NAME,SIZE,LABEL,FSTYPE,MOUNTPOINT; echo ""
               read -rp "  Press Enter..." ;;
            2) echo ""; df -h /business /models /mnt/movies /mnt/tvshows /mnt/backups /mnt/storage 2>/dev/null
               read -rp "  Press Enter..." ;;
            3) echo "  Running Kopia backup..."
               sudo systemctl start kopia-backup.service
               echo "  Started — tail logs with option 5 to monitor."
               read -rp "  Press Enter..." ;;
            4) journalctl -u kopia-backup.service -n 50 --no-pager
               read -rp "  Press Enter..." ;;
            5) journalctl -u kopia-backup.service -f ;;
            6) echo "  Running model archiver..."
               sudo systemctl start model-archiver.service
               echo "  Started."
               read -rp "  Press Enter..." ;;
            7) echo ""
               for DEV in $(lsblk -d -o NAME,TRAN | grep -v "nvme\|sr\|loop\|NAME" | awk '{print "/dev/"$1}'); do
                   echo "  $DEV:"
                   sudo smartctl -H "$DEV" 2>/dev/null | grep -E "SMART overall|result" || echo "  (no SMART data)"
               done
               read -rp "  Press Enter..." ;;
            8) echo "  http://dc1.seabryd.local:51515"
               read -rp "  Press Enter..." ;;
            0) return ;;
            *) echo "  Invalid" ;;
        esac
    done
}

menu_system() {
    while true; do
        clear
        echo ""
        echo "  System"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  System resource summary"
        echo "  2)  GPU health (nvidia-smi)"
        echo "  3)  Cooling status (coolercontrol)"
        echo "  4)  NFS / Samba status"
        echo "  5)  UFW firewall status"
        echo "  6)  Tail syslog"
        echo "  7)  Print Portainer URL"
        echo "  8)  Start dc1-portal"
        echo "  9)  Stop dc1-portal"
        echo " 10)  Restart dc1-portal"
        echo " 11)  Tail dc1-portal logs"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1) echo ""; free -h; echo ""; uptime; echo ""; top -bn1 | head -5
               read -rp "  Press Enter..." ;;
            2) nvidia-smi; read -rp "  Press Enter..." ;;
            3) systemctl status coolercontrold --no-pager
               read -rp "  Press Enter..." ;;
            4) echo "--- NFS ---"; systemctl status nfs-server --no-pager | head -5
               echo "--- Samba ---"; systemctl status samba-ad-dc --no-pager | head -5
               read -rp "  Press Enter..." ;;
            5) sudo ufw status verbose; read -rp "  Press Enter..." ;;
            6) journalctl -f -p warning ;;
            7) echo "  https://dc1.seabryd.local:9443"
               read -rp "  Press Enter..." ;;
            8)  sudo systemctl start  dc1-portal; echo "Starting..."; sleep 2 ;;
            9)  sudo systemctl stop   dc1-portal; echo "Stopping..."; sleep 1 ;;
           10)  sudo systemctl restart dc1-portal; echo "Restarted."; sleep 2 ;;
           11)  journalctl -u dc1-portal -f ;;
            0) return ;;
            *) echo "  Invalid" ;;
        esac
    done
}

menu_webuis() {
    clear
    echo ""
    echo "  Web UIs — Quick Links"
    echo "  ════════════════════════════════"
    echo ""
    while IFS= read -r ID; do
        local URL NAME PORT
        URL=$(yaml_get "$ID" url)
        NAME=$(yaml_get "$ID" name)
        PORT=$(yaml_get "$ID" port)
        [[ "$URL" == "None" || -z "$URL" ]] && continue
        printf "  %-30s %-8s %s\n" "$NAME" ":$PORT" "$URL"
    done < <(yaml_ids)
    echo ""
    read -rp "  Press Enter to return..."
}
```

- [ ] **Step 2: Test full navigation**

```bash
dc1-menu
# Test each submenu in sequence:
# 1 → LLM Stack → check items render → 0 back
# 2 → Media → check items render → 0 back
# 3 → Storage & Backup → check items render → 0 back
# 4 → System → check items render → 0 back
# 5 → Web UIs → verify all URLs print → Enter back
# 0 → Exit
```

- [ ] **Step 3: Commit**

```bash
git add /usr/local/bin/dc1-menu 2>/dev/null || true
git -C /home/charles/projects/unsloth commit -m "feat: add dc1-menu with domain submenus" \
    --allow-empty-message || \
    cd /home/charles/projects/unsloth && git add . && git commit -m "feat: add dc1-menu with domain submenus"
```

---

### Task 5: SSH auto-launch and alias cleanup

**Files:**
- Modify: `/home/charles/.bashrc`

- [ ] **Step 1: Add SSH auto-launch guard to .bashrc**

```bash
# Append to .bashrc — check it's not already there first
grep -q 'dc1-menu' /home/charles/.bashrc && echo "already present" || \
cat >> /home/charles/.bashrc << 'EOF'

# Auto-launch dc1-menu on interactive SSH login
# Skip with: DC1_MENU_SKIP=1 ssh dc1
if [[ -n "$SSH_CONNECTION" ]] && [[ $- == *i* ]] && [[ -z "$DC1_MENU_SKIP" ]]; then
    dc1-menu
fi
EOF
```

- [ ] **Step 2: Update alias — replace llm-menu with dc1-menu**

```bash
sed -i "s|alias llm-menu=.*|alias dc1-menu='/usr/local/bin/dc1-menu'|" /home/charles/.bashrc
```

- [ ] **Step 3: Verify .bashrc changes look correct**

```bash
grep -A3 -B1 'dc1-menu\|llm-menu' /home/charles/.bashrc
# Expected: alias dc1-menu=... and the SSH auto-launch block
# llm-menu alias should be gone
```

- [ ] **Step 4: Test auto-launch in a new SSH session**

```bash
# From another terminal on the LAN:
ssh charles@dc1.seabryd.local
# Expected: dc1-menu launches automatically

# Test escape hatch:
DC1_MENU_SKIP=1 ssh charles@dc1.seabryd.local
# Expected: normal shell prompt, no menu
```

- [ ] **Step 5: Commit**

```bash
cd /home/charles/projects/unsloth
git add docs/
git commit -m "feat: dc1-menu SSH auto-launch and alias update"
```

---

## Phase 2 — dc1-portal (Web Portal)

**Prerequisites:** Phase 1 complete. `/etc/dc1/services.yaml` exists and is populated.

### Task 6: FastAPI scaffold, auth, and manifest reader

**Files:**
- Create: `/opt/dc1-portal/requirements.txt`
- Create: `/opt/dc1-portal/manifest.py`
- Create: `/opt/dc1-portal/main.py` (scaffold — login/logout/dashboard stub)
- Create: `/opt/dc1-portal/templates/base.html`
- Create: `/opt/dc1-portal/templates/login.html`
- Create: `~/projects/unsloth/tests/test_portal.py`

- [ ] **Step 1: Create directory structure**

```bash
sudo mkdir -p /opt/dc1-portal/templates /opt/dc1-portal/static /opt/dc1-portal/wiki
sudo chown -R charles:charles /opt/dc1-portal
```

- [ ] **Step 2: Write requirements.txt**

Create `/opt/dc1-portal/requirements.txt`:

```
fastapi==0.115.0
uvicorn[standard]==0.30.6
python-dotenv==1.0.1
watchdog==4.0.2
markdown==3.7
itsdangerous==2.2.0
python-multipart==0.0.12
httpx==0.27.2
pytest==8.3.3
pytest-asyncio==0.24.0
pyyaml==6.0.2
```

- [ ] **Step 3: Install dependencies**

```bash
cd /opt/dc1-portal
python3 -m venv venv
source venv/bin/activate
pip install -r requirements.txt
```

- [ ] **Step 4: Create portal.env**

```bash
# Generate a random secret
SECRET=$(python3 -c "import secrets; print(secrets.token_hex(32))")
sudo tee /etc/dc1/portal.env > /dev/null << EOF
PORTAL_PASSWORD=changeme
SESSION_SECRET=${SECRET}
EOF
sudo chown root:charles /etc/dc1/portal.env
sudo chmod 640 /etc/dc1/portal.env
echo "Created /etc/dc1/portal.env — update PORTAL_PASSWORD before deploying"
```

- [ ] **Step 5: Write failing auth tests first (TDD)**

Create `~/projects/unsloth/tests/test_portal.py`:

```python
"""Tests for dc1-portal FastAPI app."""
import sys
sys.path.insert(0, '/opt/dc1-portal')

import pytest
from fastapi.testclient import TestClient


@pytest.fixture
def client(monkeypatch, tmp_path):
    """TestClient with test manifest and env."""
    import os
    # Point to test env
    test_env = tmp_path / "portal.env"
    test_env.write_text("PORTAL_PASSWORD=testpass\nSESSION_SECRET=testsecret123456789012345678901234\n")
    monkeypatch.setenv("PORTAL_ENV_PATH", str(test_env))

    # Point to test manifest
    test_manifest = tmp_path / "services.yaml"
    test_manifest.write_text("""
services:
  - id: test-svc
    name: "Test Service"
    domain: system
    unit: test.service
    port: 9999
    url: "http://dc1:9999"
    description: "test"
    enabled_at_boot: false
  - id: docker-svc
    name: "Docker Service"
    domain: system
    unit: null
    port: 8888
    url: "http://dc1:8888"
    description: "docker managed"
    enabled_at_boot: true
  - id: no-url-svc
    name: "No URL Service"
    domain: system
    unit: no-url.service
    port: 2049
    url: null
    description: "no web ui"
    enabled_at_boot: true
""")
    monkeypatch.setenv("MANIFEST_PATH", str(test_manifest))

    from main import app
    return TestClient(app, follow_redirects=False)


def test_root_redirects_to_login_when_unauthenticated(client):
    resp = client.get("/")
    assert resp.status_code in (302, 307)
    assert "/login" in resp.headers["location"]


def test_login_page_renders(client):
    resp = client.get("/login")
    assert resp.status_code == 200
    assert b"login" in resp.content.lower()


def test_login_with_wrong_password_fails(client):
    resp = client.post("/login", data={"password": "wrongpass"})
    assert resp.status_code in (200, 401)
    # Should NOT redirect to dashboard
    assert resp.headers.get("location", "") != "/"


def test_login_with_correct_password_succeeds(client):
    resp = client.post("/login", data={"password": "testpass"})
    assert resp.status_code in (302, 307)
    assert resp.headers["location"] in ("/", "http://testserver/")


def test_dashboard_accessible_after_login(client):
    # Login first
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    # Access dashboard
    resp = client.get("/", cookies=cookies)
    assert resp.status_code == 200
    assert b"Test Service" in resp.content


def test_logout_clears_session(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    logout_resp = client.post("/logout", cookies=cookies)
    assert logout_resp.status_code in (302, 307)
    # After logout, dashboard should redirect to login
    resp = client.get("/", cookies=logout_resp.cookies)
    assert resp.status_code in (302, 307)


def test_api_status_accessible_without_auth(client):
    resp = client.get("/api/status")
    assert resp.status_code == 200
    data = resp.json()
    assert "services" in data
    assert any(s["id"] == "test-svc" for s in data["services"])


def test_api_start_requires_auth(client):
    resp = client.post("/api/service/test-svc/start")
    assert resp.status_code in (302, 307, 401, 403)


def test_api_start_returns_404_for_null_unit(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.post("/api/service/docker-svc/start", cookies=cookies)
    assert resp.status_code == 404


def test_api_logs_returns_404_for_null_unit(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.get("/api/service/docker-svc/logs", cookies=cookies)
    assert resp.status_code == 404


def test_api_start_returns_404_for_unknown_service(client):
    login_resp = client.post("/login", data={"password": "testpass"})
    cookies = login_resp.cookies
    resp = client.post("/api/service/does-not-exist/start", cookies=cookies)
    assert resp.status_code == 404
```

- [ ] **Step 6: Run tests — verify they all fail (TDD red)**

```bash
cd ~/projects/unsloth
python3 -m pytest tests/test_portal.py -v 2>&1 | head -30
# Expected: ImportError or ModuleNotFoundError — main.py doesn't exist yet
```

- [ ] **Step 7: Write manifest.py**

Create `/opt/dc1-portal/manifest.py`:

```python
"""Reads and hot-reloads /etc/dc1/services.yaml."""
import os
import time
import threading
import yaml
from typing import Optional


MANIFEST_PATH = os.environ.get("MANIFEST_PATH", "/etc/dc1/services.yaml")
DEBOUNCE_SECONDS = 0.5

_services: list[dict] = []
_lock = threading.Lock()
_last_load: float = 0.0


def _load() -> list[dict]:
    with open(MANIFEST_PATH) as f:
        data = yaml.safe_load(f)
    return data.get("services", [])


def load_manifest() -> None:
    global _services, _last_load
    with _lock:
        _services = _load()
        _last_load = time.time()


def get_services(domain: Optional[str] = None) -> list[dict]:
    with _lock:
        svcs = list(_services)
    if domain:
        svcs = [s for s in svcs if s.get("domain") == domain]
    return svcs


def get_service(service_id: str) -> Optional[dict]:
    with _lock:
        for svc in _services:
            if svc.get("id") == service_id:
                return dict(svc)
    return None


def start_watcher() -> None:
    """Watch manifest file for changes and reload with debounce."""
    from watchdog.observers import Observer
    from watchdog.events import FileSystemEventHandler

    class ManifestHandler(FileSystemEventHandler):
        def __init__(self):
            self._pending = False
            self._timer: Optional[threading.Timer] = None

        def _do_reload(self):
            try:
                load_manifest()
            except Exception as e:
                print(f"[manifest] reload failed: {e}")
            self._pending = False

        def on_modified(self, event):
            if event.src_path != os.path.abspath(MANIFEST_PATH):
                return
            if self._timer:
                self._timer.cancel()
            self._timer = threading.Timer(DEBOUNCE_SECONDS, self._do_reload)
            self._timer.start()

    observer = Observer()
    observer.schedule(ManifestHandler(), path=os.path.dirname(os.path.abspath(MANIFEST_PATH)))
    observer.daemon = True
    observer.start()
```

- [ ] **Step 8: Write main.py — auth scaffold**

Create `/opt/dc1-portal/main.py`:

```python
"""dc1-portal — SeaBryd Server Management Web Portal."""
import os
import subprocess
import asyncio
from typing import Optional, AsyncGenerator

from fastapi import FastAPI, Request, Form, Response, Depends, HTTPException
from fastapi.responses import HTMLResponse, RedirectResponse, StreamingResponse
from fastapi.templating import Jinja2Templates
from fastapi.staticfiles import StaticFiles
from itsdangerous import URLSafeTimedSerializer, BadSignature, SignatureExpired
from dotenv import load_dotenv

import manifest as manifest_module

# ── Config ──────────────────────────────────────────────────────────────────
ENV_PATH = os.environ.get("PORTAL_ENV_PATH", "/etc/dc1/portal.env")
load_dotenv(ENV_PATH)

PASSWORD = os.environ.get("PORTAL_PASSWORD", "changeme")
SECRET_KEY = os.environ.get("SESSION_SECRET", "dev-secret-do-not-use-in-prod")
SESSION_MAX_AGE = 86400  # 24 hours
COOKIE_NAME = "dc1_session"

signer = URLSafeTimedSerializer(SECRET_KEY)

# ── App ──────────────────────────────────────────────────────────────────────
app = FastAPI(title="dc1-portal")
templates = Jinja2Templates(directory="/opt/dc1-portal/templates")

try:
    app.mount("/static", StaticFiles(directory="/opt/dc1-portal/static"), name="static")
except Exception:
    pass  # static dir may not exist in tests


@app.on_event("startup")
async def startup():
    manifest_module.load_manifest()
    manifest_module.start_watcher()


# ── Auth helpers ─────────────────────────────────────────────────────────────
def make_session_token() -> str:
    return signer.dumps("authenticated")


def verify_session_token(token: str) -> bool:
    try:
        signer.loads(token, max_age=SESSION_MAX_AGE)
        return True
    except (BadSignature, SignatureExpired):
        return False


def get_session(request: Request) -> Optional[str]:
    return request.cookies.get(COOKIE_NAME)


def require_auth(request: Request):
    token = get_session(request)
    if not token or not verify_session_token(token):
        raise HTTPException(status_code=302, headers={"location": "/login"})


# ── Auth routes ──────────────────────────────────────────────────────────────
@app.get("/login", response_class=HTMLResponse)
async def login_page(request: Request):
    return templates.TemplateResponse("login.html", {"request": request, "error": None})


@app.post("/login")
async def login(request: Request, password: str = Form(...)):
    if password != PASSWORD:
        return templates.TemplateResponse(
            "login.html", {"request": request, "error": "Invalid password"}, status_code=401
        )
    response = RedirectResponse(url="/", status_code=302)
    response.set_cookie(
        COOKIE_NAME, make_session_token(),
        max_age=SESSION_MAX_AGE, httponly=True, samesite="lax"
    )
    return response


@app.post("/logout")
async def logout():
    response = RedirectResponse(url="/login", status_code=302)
    response.delete_cookie(COOKIE_NAME)
    return response


# ── Dashboard ─────────────────────────────────────────────────────────────────
@app.get("/", response_class=HTMLResponse)
async def dashboard(request: Request):
    token = get_session(request)
    if not token or not verify_session_token(token):
        return RedirectResponse(url="/login", status_code=302)
    services = manifest_module.get_services()
    return templates.TemplateResponse(
        "dashboard.html", {"request": request, "services": services, "title": "Dashboard"}
    )


# ── Status API (unauthenticated) ──────────────────────────────────────────────
@app.get("/api/status")
async def api_status():
    services = manifest_module.get_services()
    result = []
    for svc in services:
        unit = svc.get("unit")
        if unit and unit != "None":
            try:
                proc = await asyncio.create_subprocess_exec(
                    "systemctl", "is-active", unit,
                    stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL
                )
                stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=2.0)
                status = stdout.decode().strip()
            except Exception:
                status = "unknown"
        else:
            status = "docker"
        result.append({
            "id": svc["id"],
            "name": svc["name"],
            "domain": svc["domain"],
            "status": status,
            "port": svc.get("port"),
            "url": svc.get("url"),
            "unit": unit,
        })
    return {"services": result}


# ── Control API (authenticated) ───────────────────────────────────────────────
def _get_authenticated_service(service_id: str, request: Request) -> dict:
    """Verify auth and return service, raising 404 if unit is null."""
    token = get_session(request)
    if not token or not verify_session_token(token):
        raise HTTPException(status_code=302, headers={"location": "/login"})
    svc = manifest_module.get_service(service_id)
    if not svc:
        raise HTTPException(status_code=404, detail=f"Service '{service_id}' not found")
    if not svc.get("unit") or svc["unit"] == "None":
        raise HTTPException(status_code=404, detail="Service has no systemd unit — managed externally")
    return svc


@app.post("/api/service/{service_id}/start")
async def service_start(service_id: str, request: Request):
    svc = _get_authenticated_service(service_id, request)
    await asyncio.create_subprocess_exec("sudo", "systemctl", "start", svc["unit"])
    return {"status": "started", "unit": svc["unit"]}


@app.post("/api/service/{service_id}/stop")
async def service_stop(service_id: str, request: Request):
    svc = _get_authenticated_service(service_id, request)
    await asyncio.create_subprocess_exec("sudo", "systemctl", "stop", svc["unit"])
    return {"status": "stopped", "unit": svc["unit"]}


@app.post("/api/service/{service_id}/restart")
async def service_restart(service_id: str, request: Request):
    svc = _get_authenticated_service(service_id, request)
    await asyncio.create_subprocess_exec("sudo", "systemctl", "restart", svc["unit"])
    return {"status": "restarted", "unit": svc["unit"]}


# ── SSE log streaming (authenticated) ─────────────────────────────────────────
@app.get("/api/service/{service_id}/logs")
async def service_logs(service_id: str, request: Request):
    svc = _get_authenticated_service(service_id, request)

    async def generate() -> AsyncGenerator[str, None]:
        proc = await asyncio.create_subprocess_exec(
            "journalctl", "-u", svc["unit"], "-f", "-n", "50",
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.DEVNULL
        )
        try:
            while True:
                if await request.is_disconnected():
                    break
                try:
                    line = await asyncio.wait_for(proc.stdout.readline(), timeout=5.0)
                    if not line:
                        break
                    yield f"data: {line.decode().rstrip()}\n\n"
                except asyncio.TimeoutError:
                    yield ": keepalive\n\n"
        finally:
            proc.kill()

    return StreamingResponse(generate(), media_type="text/event-stream")
```

- [ ] **Step 9: Write minimal templates**

Create `/opt/dc1-portal/templates/login.html`:

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>dc1 Login</title>
  <link rel="stylesheet" href="/static/style.css">
</head>
<body class="login-page">
  <div class="login-box">
    <h1>dc1.seabryd.local</h1>
    {% if error %}<p class="error">{{ error }}</p>{% endif %}
    <form method="post" action="/login">
      <input type="password" name="password" placeholder="Password" autofocus>
      <button type="submit">Login</button>
    </form>
  </div>
</body>
</html>
```

Create `/opt/dc1-portal/templates/base.html`:

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>dc1 — {{ title }}</title>
  <link rel="stylesheet" href="/static/style.css">
</head>
<body>
  <nav>
    <span class="nav-brand">dc1.seabryd.local</span>
    <a href="/" {% if title == 'Dashboard' %}class="active"{% endif %}>Dashboard</a>
    <a href="/domain/llm">LLM</a>
    <a href="/domain/media">Media</a>
    <a href="/domain/backup">Backup</a>
    <a href="/domain/system">System</a>
    <a href="/wiki/">Wiki</a>
    <form method="post" action="/logout" style="display:inline">
      <button type="submit" class="nav-logout">Logout</button>
    </form>
  </nav>
  <main>
    {% block content %}{% endblock %}
  </main>
  <script src="/static/logs.js"></script>
</body>
</html>
```

Create `/opt/dc1-portal/templates/dashboard.html`:

```html
{% extends "base.html" %}
{% block content %}
<h2>Service Status</h2>
<div id="service-cards" class="cards-grid">
  {% for svc in services %}
  <div class="card" id="card-{{ svc.id }}" data-id="{{ svc.id }}" data-unit="{{ svc.unit or '' }}">
    <div class="card-status">
      <span class="indicator" id="ind-{{ svc.id }}">●</span>
      <strong>{{ svc.name }}</strong>
      {% if svc.get('gpu') %}<span class="badge">GPU {{ svc.gpu }}</span>{% endif %}
    </div>
    <div class="card-meta">
      <span>:{{ svc.port }}</span>
      <span id="status-{{ svc.id }}">...</span>
    </div>
    <div class="card-desc">{{ svc.description }}</div>
    <div class="card-actions">
      {% if svc.unit and svc.unit != 'None' %}
      <button onclick="svcAction('{{ svc.id }}','start')" class="btn-start">Start</button>
      <button onclick="svcAction('{{ svc.id }}','stop')"  class="btn-stop">Stop</button>
      <button onclick="openLogs('{{ svc.id }}')"           class="btn-logs">Logs</button>
      {% else %}
      <span class="no-unit">managed externally</span>
      {% endif %}
      {% if svc.url and svc.url != 'None' %}
      <a href="{{ svc.url }}" target="_blank" class="btn-open">Open ↗</a>
      {% endif %}
    </div>
  </div>
  {% endfor %}
</div>

<div id="log-panel" class="log-panel hidden">
  <div class="log-header">
    <span id="log-title">Logs</span>
    <button onclick="closeLogs()">✕</button>
  </div>
  <pre id="log-output"></pre>
</div>

<script>
// Poll status every 10s
async function refreshStatus() {
  const resp = await fetch('/api/status');
  const data = await resp.json();
  for (const svc of data.services) {
    const el = document.getElementById('status-' + svc.id);
    const ind = document.getElementById('ind-' + svc.id);
    if (el) el.textContent = svc.status;
    if (ind) ind.className = 'indicator ' + svc.status;
  }
}
refreshStatus();
setInterval(refreshStatus, 10000);

async function svcAction(id, action) {
  await fetch('/api/service/' + id + '/' + action, {method: 'POST'});
  setTimeout(refreshStatus, 1500);
}
</script>
{% endblock %}
```

- [ ] **Step 10: Run tests — verify they pass (TDD green)**

```bash
cd /opt/dc1-portal
source venv/bin/activate
cd ~/projects/unsloth
python3 -m pytest tests/test_portal.py -v
# Expected: all tests pass
```

- [ ] **Step 11: Commit**

```bash
cd ~/projects/unsloth
git add tests/test_portal.py
git commit -m "test: add dc1-portal auth and api tests"
git add /opt/dc1-portal/ 2>/dev/null || true
git commit -m "feat: dc1-portal auth scaffold, manifest reader, dashboard, control API, SSE logs" \
    --allow-empty || echo "Commit the /opt/dc1-portal files separately if needed"
```

---

### Task 7: Domain tabs, wiki, and static assets

**Files:**
- Create: `/opt/dc1-portal/templates/domain.html`
- Create: `/opt/dc1-portal/templates/wiki.html`
- Create: `/opt/dc1-portal/wiki_gen.py`
- Create: `/opt/dc1-portal/static/style.css`
- Create: `/opt/dc1-portal/static/logs.js`
- Create: `/opt/dc1-portal/wiki/*.md` (hand-written pages)
- Modify: `/opt/dc1-portal/main.py` (add domain and wiki routes)

- [ ] **Step 1: Add domain and wiki routes to main.py**

Append to `/opt/dc1-portal/main.py`:

```python
import markdown as md_lib
import pathlib

WIKI_DIR = pathlib.Path("/opt/dc1-portal/wiki")


@app.get("/domain/{domain_name}", response_class=HTMLResponse)
async def domain_view(domain_name: str, request: Request):
    token = get_session(request)
    if not token or not verify_session_token(token):
        return RedirectResponse(url="/login", status_code=302)
    services = manifest_module.get_services(domain=domain_name)
    return templates.TemplateResponse(
        "domain.html",
        {"request": request, "services": services,
         "title": domain_name.title(), "domain": domain_name}
    )


@app.get("/wiki/", response_class=HTMLResponse)
async def wiki_index(request: Request):
    token = get_session(request)
    if not token or not verify_session_token(token):
        return RedirectResponse(url="/login", status_code=302)
    pages = sorted(WIKI_DIR.glob("*.md"))
    page_list = [{"name": p.stem, "modified": p.stat().st_mtime} for p in pages]
    return templates.TemplateResponse(
        "wiki.html", {"request": request, "title": "Wiki", "pages": page_list, "content": None}
    )


@app.get("/wiki/{page_name}", response_class=HTMLResponse)
async def wiki_page(page_name: str, request: Request):
    token = get_session(request)
    if not token or not verify_session_token(token):
        return RedirectResponse(url="/login", status_code=302)
    page_path = WIKI_DIR / f"{page_name}.md"
    if not page_path.exists():
        raise HTTPException(status_code=404, detail="Wiki page not found")
    raw = page_path.read_text()
    content = md_lib.markdown(raw, extensions=["tables", "fenced_code"])
    pages = sorted(WIKI_DIR.glob("*.md"))
    page_list = [{"name": p.stem, "modified": p.stat().st_mtime} for p in pages]
    return templates.TemplateResponse(
        "wiki.html",
        {"request": request, "title": f"Wiki — {page_name}",
         "pages": page_list, "content": content, "current": page_name}
    )
```

- [ ] **Step 2: Create domain.html template**

Create `/opt/dc1-portal/templates/domain.html`:

```html
{% extends "base.html" %}
{% block content %}
<h2>{{ title }}</h2>
<div id="service-cards" class="cards-grid">
  {% for svc in services %}
  <div class="card" id="card-{{ svc.id }}" data-unit="{{ svc.unit or '' }}">
    <div class="card-status">
      <span class="indicator" id="ind-{{ svc.id }}">●</span>
      <strong>{{ svc.name }}</strong>
    </div>
    <div class="card-meta">:{{ svc.port }}</div>
    <div class="card-desc">{{ svc.description }}</div>
    <div class="card-actions">
      {% if svc.unit and svc.unit != 'None' %}
      <button onclick="svcAction('{{ svc.id }}','start')" class="btn-start">Start</button>
      <button onclick="svcAction('{{ svc.id }}','stop')"  class="btn-stop">Stop</button>
      <button onclick="openLogs('{{ svc.id }}')"           class="btn-logs">Logs</button>
      {% else %}
      <span class="no-unit">managed externally</span>
      {% endif %}
      {% if svc.url and svc.url != 'None' %}
      <a href="{{ svc.url }}" target="_blank" class="btn-open">Open ↗</a>
      {% endif %}
    </div>
  </div>
  {% endfor %}
</div>

<div id="log-panel" class="log-panel hidden">
  <div class="log-header">
    <span id="log-title">Logs</span>
    <button onclick="closeLogs()">✕</button>
  </div>
  <pre id="log-output"></pre>
</div>

<script>
async function refreshStatus() {
  const resp = await fetch('/api/status');
  const data = await resp.json();
  for (const svc of data.services) {
    const ind = document.getElementById('ind-' + svc.id);
    if (ind) ind.className = 'indicator ' + svc.status;
  }
}
refreshStatus();
setInterval(refreshStatus, 10000);
async function svcAction(id, action) {
  await fetch('/api/service/' + id + '/' + action, {method: 'POST'});
  setTimeout(refreshStatus, 1500);
}
</script>
{% endblock %}
```

- [ ] **Step 3: Create wiki.html template**

Create `/opt/dc1-portal/templates/wiki.html`:

```html
{% extends "base.html" %}
{% block content %}
<div class="wiki-layout">
  <aside class="wiki-nav">
    <h3>Pages</h3>
    <ul>
      {% for p in pages %}
      <li><a href="/wiki/{{ p.name }}" {% if current == p.name %}class="active"{% endif %}>{{ p.name }}</a></li>
      {% endfor %}
    </ul>
  </aside>
  <article class="wiki-content">
    {% if content %}
      {{ content | safe }}
    {% else %}
      <p>Select a page from the list.</p>
    {% endif %}
  </article>
</div>
{% endblock %}
```

- [ ] **Step 4: Write wiki_gen.py (auto-generates index.md and ports.md)**

Create `/opt/dc1-portal/wiki_gen.py`:

```python
"""Auto-generates index.md and ports.md from services manifest."""
import pathlib
import time
import manifest as manifest_module

WIKI_DIR = pathlib.Path("/opt/dc1-portal/wiki")


def generate_index() -> None:
    services = manifest_module.get_services()
    lines = ["# What's Installed\n",
             f"*Auto-generated from `/etc/dc1/services.yaml` — do not edit manually.*\n\n",
             "| Service | Domain | Port | URL | Description |\n",
             "|---------|--------|------|-----|-------------|\n"]
    for svc in services:
        url = svc.get("url") or "—"
        url_md = f"[{url}]({url})" if url != "—" else "—"
        lines.append(
            f"| {svc['name']} | {svc['domain']} | {svc.get('port','—')} | {url_md} | {svc['description']} |\n"
        )
    (WIKI_DIR / "index.md").write_text("".join(lines))


def generate_ports() -> None:
    services = manifest_module.get_services()
    lines = ["# Port Reference\n",
             f"*Auto-generated from `/etc/dc1/services.yaml` — do not edit manually.*\n\n",
             "| Port | Service | Unit | Auto-start | URL |\n",
             "|------|---------|------|------------|-----|\n"]
    for svc in sorted(services, key=lambda s: s.get("port") or 0):
        unit = svc.get("unit") or "Docker"
        boot = "yes" if svc.get("enabled_at_boot") else "no"
        url = svc.get("url") or "—"
        lines.append(
            f"| {svc.get('port','—')} | {svc['name']} | {unit} | {boot} | {url} |\n"
        )
    (WIKI_DIR / "ports.md").write_text("".join(lines))


def regenerate_all() -> None:
    generate_index()
    generate_ports()
```

- [ ] **Step 5: Hook wiki_gen into startup and hot-reload**

In `/opt/dc1-portal/main.py`, update the startup event and manifest watcher:

```python
# Update startup handler:
@app.on_event("startup")
async def startup():
    manifest_module.load_manifest()
    import wiki_gen
    wiki_gen.regenerate_all()
    manifest_module.start_watcher(on_reload=wiki_gen.regenerate_all)
```

Update `manifest.py` `start_watcher` to accept an optional `on_reload` callback:

```python
def start_watcher(on_reload=None) -> None:
    class ManifestHandler(FileSystemEventHandler):
        def _do_reload(self):
            try:
                load_manifest()
                if on_reload:
                    on_reload()
            except Exception as e:
                print(f"[manifest] reload failed: {e}")
            self._pending = False
        # ... rest unchanged
```

- [ ] **Step 6: Write minimal CSS**

Create `/opt/dc1-portal/static/style.css`:

```css
:root {
  --bg: #0d1117; --surface: #161b22; --border: #30363d;
  --text: #c9d1d9; --muted: #8b949e; --accent: #58a6ff;
  --green: #2ea043; --red: #f85149; --yellow: #d29922;
}
* { box-sizing: border-box; margin: 0; padding: 0; }
body { background: var(--bg); color: var(--text); font-family: sans-serif; font-size: 14px; }
nav { background: var(--surface); border-bottom: 1px solid var(--border);
      padding: 10px 20px; display: flex; gap: 16px; align-items: center; }
.nav-brand { color: var(--accent); font-weight: bold; margin-right: 8px; }
nav a { color: var(--muted); text-decoration: none; }
nav a:hover, nav a.active { color: var(--text); }
.nav-logout { background: none; border: none; color: var(--muted); cursor: pointer; font-size: 14px; }
main { padding: 24px; }
h2 { margin-bottom: 16px; }
.cards-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(260px, 1fr)); gap: 12px; }
.card { background: var(--surface); border: 1px solid var(--border); border-radius: 6px; padding: 14px; }
.card-status { display: flex; align-items: center; gap: 8px; margin-bottom: 6px; }
.card-meta { color: var(--muted); font-size: 12px; margin-bottom: 6px; }
.card-desc { color: var(--muted); font-size: 12px; margin-bottom: 10px; }
.card-actions { display: flex; gap: 6px; flex-wrap: wrap; }
.indicator { font-size: 10px; }
.indicator.active { color: var(--green); }
.indicator.inactive, .indicator.failed { color: var(--red); }
.indicator.docker { color: var(--accent); }
.badge { background: var(--border); border-radius: 3px; padding: 1px 5px; font-size: 11px; }
button, .btn-start, .btn-stop, .btn-logs, .btn-open {
  padding: 3px 10px; border-radius: 4px; border: none; cursor: pointer; font-size: 12px; }
.btn-start { background: #238636; color: #fff; }
.btn-stop  { background: #b62324; color: #fff; }
.btn-logs  { background: var(--border); color: var(--text); }
.btn-open  { background: #1f6feb; color: #fff; text-decoration: none; }
.no-unit   { color: var(--muted); font-size: 11px; font-style: italic; }
.log-panel { position: fixed; bottom: 0; left: 0; right: 0; height: 40vh;
             background: #010409; border-top: 1px solid var(--border); display: flex; flex-direction: column; }
.log-panel.hidden { display: none; }
.log-header { display: flex; justify-content: space-between; align-items: center;
              padding: 6px 12px; background: var(--surface); border-bottom: 1px solid var(--border); }
#log-output { flex: 1; overflow-y: auto; padding: 10px; font-family: monospace; font-size: 12px;
              line-height: 1.5; color: var(--text); white-space: pre-wrap; word-break: break-all; }
.login-page { display: flex; align-items: center; justify-content: center; min-height: 100vh; }
.login-box { background: var(--surface); border: 1px solid var(--border); border-radius: 8px;
             padding: 32px; min-width: 280px; }
.login-box h1 { color: var(--accent); margin-bottom: 20px; }
.login-box input { width: 100%; padding: 8px; background: var(--bg); border: 1px solid var(--border);
                   color: var(--text); border-radius: 4px; margin-bottom: 12px; }
.login-box button { width: 100%; padding: 8px; background: var(--accent); color: #000;
                    border: none; border-radius: 4px; cursor: pointer; font-weight: bold; }
.error { color: var(--red); margin-bottom: 10px; font-size: 13px; }
.wiki-layout { display: flex; gap: 24px; }
.wiki-nav { min-width: 160px; }
.wiki-nav ul { list-style: none; }
.wiki-nav li { margin-bottom: 4px; }
.wiki-nav a { color: var(--muted); text-decoration: none; }
.wiki-nav a.active, .wiki-nav a:hover { color: var(--text); }
.wiki-content { flex: 1; line-height: 1.7; }
.wiki-content h1, .wiki-content h2, .wiki-content h3 { margin: 16px 0 8px; }
.wiki-content p { margin-bottom: 10px; }
.wiki-content table { border-collapse: collapse; width: 100%; margin-bottom: 16px; }
.wiki-content th, .wiki-content td { border: 1px solid var(--border); padding: 6px 10px; }
.wiki-content th { background: var(--surface); }
.wiki-content code { background: var(--surface); padding: 1px 4px; border-radius: 3px; font-size: 12px; }
.wiki-content pre { background: var(--surface); padding: 12px; border-radius: 4px;
                    overflow-x: auto; margin-bottom: 12px; }
```

- [ ] **Step 7: Write logs.js**

Create `/opt/dc1-portal/static/logs.js`:

```javascript
let logEventSource = null;

function openLogs(serviceId) {
  const panel = document.getElementById('log-panel');
  const output = document.getElementById('log-output');
  const title = document.getElementById('log-title');

  if (logEventSource) {
    logEventSource.close();
    logEventSource = null;
  }

  output.textContent = '';
  title.textContent = 'Logs — ' + serviceId;
  panel.classList.remove('hidden');

  logEventSource = new EventSource('/api/service/' + serviceId + '/logs');
  logEventSource.onmessage = (e) => {
    output.textContent += e.data + '\n';
    output.scrollTop = output.scrollHeight;
  };
  logEventSource.onerror = () => {
    output.textContent += '\n[stream ended]\n';
    logEventSource.close();
  };
}

function closeLogs() {
  if (logEventSource) {
    logEventSource.close();
    logEventSource = null;
  }
  document.getElementById('log-panel').classList.add('hidden');
}
```

- [ ] **Step 8: Write initial wiki pages**

Create `/opt/dc1-portal/wiki/llm-stack.md` with a brief summary of the LLM stack (ports, GPU assignment, model switching, startup order). Mirror content from the approved spec.

Create `/opt/dc1-portal/wiki/media.md` — Jellyfin setup, GTX 1080 transcoding, library paths.

Create `/opt/dc1-portal/wiki/storage-backup.md` — drive layout, mount points, Kopia schedule, retention.

Create `/opt/dc1-portal/wiki/system.md` — hardware overview, XRDP, Samba, NFS, UFW rules.

Create `/opt/dc1-portal/wiki/recovery.md` — emergency recovery runbook (distilled from storage spec).

> **Note:** Wiki content should be populated from the approved spec documents at `docs/superpowers/specs/`. Distill the operational runbook content — not the design rationale.

- [ ] **Step 9: Smoke-test portal locally**

```bash
cd /opt/dc1-portal
source venv/bin/activate
uvicorn main:app --host 0.0.0.0 --port 8500 --reload
# Open http://dc1.seabryd.local:8500 in browser
# Verify: login page renders, login works, dashboard shows service cards,
#         domain tabs work, wiki index shows pages, a wiki page renders
# Press Ctrl+C when done
```

- [ ] **Step 10: Run full test suite**

```bash
cd ~/projects/unsloth
source /opt/dc1-portal/venv/bin/activate
python3 -m pytest tests/test_portal.py -v
# Expected: all tests pass
```

- [ ] **Step 11: Commit**

```bash
cd ~/projects/unsloth
git add tests/ && git commit -m "feat: dc1-portal domain tabs, wiki, SSE logs, static assets"
```

---

### Task 8: sudoers rule and systemd service

**Files:**
- Create: `/etc/sudoers.d/dc1-portal`
- Create: `/etc/systemd/system/dc1-portal.service`

- [ ] **Step 1: Write sudoers rule**

```bash
# Generate the list of units from services.yaml
UNITS=$(python3 - << 'EOF'
import yaml
with open('/etc/dc1/services.yaml') as f:
    data = yaml.safe_load(f)
units = [s['unit'] for s in data['services'] if s.get('unit') and s['unit'] != 'None']
# Build sudoers lines
for u in units:
    for action in ['start', 'stop', 'restart']:
        print(f"charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl {action} {u}")
EOF
)

echo "$UNITS" | sudo tee /etc/sudoers.d/dc1-portal
sudo chmod 440 /etc/sudoers.d/dc1-portal

# Validate sudoers syntax
sudo visudo -c -f /etc/sudoers.d/dc1-portal
# Expected: /etc/sudoers.d/dc1-portal: parsed OK
```

- [ ] **Step 2: Write systemd service**

```bash
sudo tee /etc/systemd/system/dc1-portal.service > /dev/null << 'EOF'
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
EOF
```

- [ ] **Step 3: Enable and start the service**

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now dc1-portal
sudo systemctl status dc1-portal --no-pager
# Expected: Active: active (running)
```

- [ ] **Step 4: Verify portal is accessible**

```bash
curl -s -o /dev/null -w "%{http_code}" http://dc1.seabryd.local:8500/login
# Expected: 200
```

- [ ] **Step 5: Change the default portal password**

```bash
sudo nano /etc/dc1/portal.env
# Change PORTAL_PASSWORD=changeme to a real password
sudo systemctl restart dc1-portal
```

- [ ] **Step 6: Final end-to-end verification**

```bash
# 1. SSH from another machine — dc1-menu should auto-launch
ssh charles@dc1.seabryd.local

# 2. Navigate all four domain submenus in dc1-menu — verify no errors
# (navigate 1→0, 2→0, 3→0, 4→0, 5→enter, 0→exit)

# 3. Open portal in browser: http://dc1.seabryd.local:8500
# Verify: login, dashboard cards, domain tabs, log streaming, wiki pages

# 4. Test service control: start/stop a safe service (e.g., kopia-server)
#    via both dc1-menu and the web portal

# 5. Verify DC1_MENU_SKIP escape hatch:
DC1_MENU_SKIP=1 ssh charles@dc1.seabryd.local
# Expected: raw shell, no menu
```

- [ ] **Step 7: Final commit**

```bash
cd ~/projects/unsloth
git add .
git commit -m "feat: dc1-portal systemd service, sudoers rule — Phase 2 complete"
```

---

## Summary

| Phase | Deliverable | Key File | Test |
|-------|-------------|----------|------|
| 1 | Services manifest | `/etc/dc1/services.yaml` | `cat` + python parse |
| 1 | dc1-menu text menu | `/usr/local/bin/dc1-menu` | Manual nav all submenus |
| 1 | SSH auto-launch | `~/.bashrc` | New SSH session |
| 2 | dc1-portal FastAPI app | `/opt/dc1-portal/main.py` | `pytest tests/test_portal.py` |
| 2 | Web portal systemd service | `/etc/systemd/system/dc1-portal.service` | `systemctl status` |
| 2 | Wiki pages | `/opt/dc1-portal/wiki/*.md` | Browser render |

## Status: COMPLETE (2026-03-24)

All 8 tasks delivered and running in production.

**Post-implementation fixes applied (not in original plan):**
- Service control buttons were calling `systemctl` without `sudo` — fixed to `sudo systemctl`; sudoers rule already correct
- Button feedback: added spinner indicator + 3-poll refresh (1.5s/4s/8s) to handle slow Docker service startups
- LLM coder/reasoner cards now show currently loaded model name (via `/v1/models` endpoint, 60s cache)
- Kopia card shows most recent completed backup timestamp (parsed from `~/.cache/kopia/cli-logs/`)
- `jinja2` missing from `requirements.txt` — added
- Path traversal fix in `/wiki/{page_name}` route
- `logs.js` double-load removed from `domain.html`

**Not implemented (scope for Phase 3):**
- Model switching UI (switch coder/reasoner model from web)
- "Start both" / "Stop both" compound LLM actions
- GPU monitor (nvidia-smi) in browser
- LiteLLM model list / Prometheus metrics view
- HuggingFace model download UI
- Kopia "run backup now" button
- Disk usage / drive health views
- System resource summary page
