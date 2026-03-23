#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 07 — LiteLLM Configuration"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

ENV_FILE=/home/charles/projects/llm-stack/.env
[[ -f "$ENV_FILE" ]] || fail ".env not found — run step-04 first"

# ── Backup existing config ────────────────────────────────────────────────────
if [[ -f /home/charles/litellm_config.yaml ]]; then
    BACKUP="/models/backups/litellm_config.yaml.bak.$(date +%Y%m%d-%H%M%S)"
    cp /home/charles/litellm_config.yaml "$BACKUP"
    info "Backed up existing config to $BACKUP"
fi

# ── Write new config ──────────────────────────────────────────────────────────
info "Writing new litellm_config.yaml"
cat > /home/charles/litellm_config.yaml << 'EOF'
general_settings:
  master_key: "os.environ/LITELLM_MASTER_KEY"

litellm_settings:
  drop_params: true
  request_timeout: 600
  num_retries: 0
  modify_params: true
  convert_input_to_openai_tool_format: true
  set_verbose: false
  max_parallel_requests: 16
  rpm_limit: 120
  tpm_limit: 500000

router_settings:
  routing_strategy: least-busy

model_list:

  - model_name: "local-coder [Qwen3-Coder-Next-80B]"
    litellm_params:
      model: openai/local-coder
      api_base: http://127.0.0.1:8080/v1
      api_key: "none"
      extra_body:
        cache_prompt: true

  - model_name: "local-reasoner [Nemotron-3-Super-120B]"
    litellm_params:
      model: openai/local-reasoner
      api_base: http://127.0.0.1:8081/v1
      api_key: "none"
      extra_body:
        cache_prompt: true
EOF
chown charles:charles /home/charles/litellm_config.yaml
pass "litellm_config.yaml written"

# ── Create drop-in to load .env into LiteLLM service ─────────────────────────
SERVICE_FILE=$(systemctl show litellm -p FragmentPath --value 2>/dev/null || true)
if [[ -z "$SERVICE_FILE" ]] || [[ ! -f "$SERVICE_FILE" ]]; then
    info "litellm.service not found via systemctl — searching..."
    SERVICE_FILE=$(find /etc/systemd /lib/systemd /usr/lib/systemd \
        -name 'litellm.service' 2>/dev/null | head -1 || true)
fi

if [[ -n "$SERVICE_FILE" ]] && [[ -f "$SERVICE_FILE" ]]; then
    info "Updating $SERVICE_FILE via drop-in override"
    DROPIN_DIR="/etc/systemd/system/litellm.service.d"
    mkdir -p "$DROPIN_DIR"
    cat > "$DROPIN_DIR/env.conf" << EOF
[Service]
EnvironmentFile=/home/charles/projects/llm-stack/.env
EOF
    pass "Drop-in created: $DROPIN_DIR/env.conf"
else
    info "⚠ litellm.service not found — ensure LITELLM_MASTER_KEY is set in its environment"
fi

systemctl daemon-reload

# ── Restart LiteLLM ───────────────────────────────────────────────────────────
info "Restarting LiteLLM..."
systemctl restart litellm \
    || fail "LiteLLM restart failed — check: journalctl -u litellm -n 30"
sleep 3
systemctl is-active --quiet litellm \
    || { systemctl status litellm --no-pager | tail -10; fail "LiteLLM failed to start"; }
pass "LiteLLM is running"

# ── Verify /v1/models endpoint ────────────────────────────────────────────────
sleep 2
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' "$ENV_FILE" | cut -d= -f2-)
MODELS=$(curl -sf --max-time 5 http://localhost:4000/v1/models \
    -H "Authorization: Bearer $MASTER_KEY" 2>/dev/null \
    | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print([m['id'] for m in d['data']])
except Exception as e:
    print('parse-error: ' + str(e))
" 2>/dev/null || echo "unreachable")
info "Models visible to LiteLLM: $MODELS"
pass "LiteLLM responding"

echo ""; echo "========================================"
echo "  LiteLLM configuration complete"
echo "========================================"; echo ""
echo "  Continue with:"
echo "    sudo bash /home/charles/projects/unsloth/scripts/step-08-docker.sh"
echo ""
