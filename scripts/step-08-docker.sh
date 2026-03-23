#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08 — Docker Services"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

STACK_DIR=/home/charles/projects/llm-stack
ENV_FILE="$STACK_DIR/.env"
[[ -f "$ENV_FILE" ]] || fail ".env not found — run step-04 first"

# ── docker compose plugin (v2) ────────────────────────────────────────────────
if docker compose version > /dev/null 2>&1; then
    pass "docker compose (v2) already available"
else
    info "Installing docker compose v2 plugin via GitHub release..."
    COMPOSE_VER="v2.27.1"
    COMPOSE_ARCH="$(uname -m)"
    [[ "$COMPOSE_ARCH" == "x86_64" ]] && COMPOSE_ARCH="x86_64"
    COMPOSE_URL="https://github.com/docker/compose/releases/download/${COMPOSE_VER}/docker-compose-linux-${COMPOSE_ARCH}"
    COMPOSE_DEST="/usr/local/lib/docker/cli-plugins/docker-compose"
    mkdir -p /usr/local/lib/docker/cli-plugins
    curl -fsSL "$COMPOSE_URL" -o "$COMPOSE_DEST" \
        || fail "Failed to download docker compose binary"
    chmod +x "$COMPOSE_DEST"
    docker compose version > /dev/null 2>&1 \
        || fail "docker compose still not available after install"
    pass "docker compose v2 plugin installed ($(docker compose version --short))"
fi

# ── nvidia-container-toolkit ──────────────────────────────────────────────────
if docker info 2>/dev/null | grep -q 'Runtimes.*nvidia'; then
    pass "nvidia-container-toolkit already configured"
else
    info "Installing nvidia-container-toolkit for Docker GPU support..."
    . /etc/os-release
    # Linux Mint reports ID=linuxmint; use UBUNTU_CODENAME for the repo slug
    DIST_ID="${ID}"
    DIST_VER="${VERSION_ID}"
    if [[ "$ID" == "linuxmint" ]] && [[ -n "${UBUNTU_CODENAME:-}" ]]; then
        DIST_ID="ubuntu"
        case "$UBUNTU_CODENAME" in
            noble) DIST_VER="24.04" ;;
            jammy) DIST_VER="22.04" ;;
            focal) DIST_VER="20.04" ;;
        esac
    fi
    DISTRIBUTION="${DIST_ID}${DIST_VER}"
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey \
        | gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg \
        || fail "Failed to download nvidia-container-toolkit GPG key"
    curl -sL "https://nvidia.github.io/libnvidia-container/${DISTRIBUTION}/libnvidia-container.list" \
        | sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' \
        | tee /etc/apt/sources.list.d/nvidia-container-toolkit.list \
        || fail "Failed to add nvidia-container-toolkit repo"
    apt-get update -qq
    apt-get install -y nvidia-container-toolkit \
        || fail "Failed to install nvidia-container-toolkit"
    nvidia-ctk runtime configure --runtime=docker \
        || fail "nvidia-ctk runtime configure failed"
    systemctl restart docker
    pass "nvidia-container-toolkit installed"
fi

# ── docker-compose.yml ────────────────────────────────────────────────────────
info "Writing docker-compose.yml"
cat > "$STACK_DIR/docker-compose.yml" << 'COMPOSEOF'
services:

  open-webui:
    image: ghcr.io/open-webui/open-webui:main
    container_name: open-webui
    ports:
      - "3000:8080"
    environment:
      - OPENAI_API_BASE_URL=http://host-gateway:4000/v1
      - OPENAI_API_KEY=${LITELLM_MASTER_KEY}
      - WEBUI_NAME=SeaBryd LLM
      - ENABLE_SIGNUP=false
      - DEFAULT_USER_ROLE=user
      - WEBUI_AUTH=true
    env_file:
      - .env
    volumes:
      - open-webui-data:/app/backend/data
    extra_hosts:
      - "host-gateway:host-gateway"
    restart: unless-stopped

  unsloth-studio:
    image: unslothai/studio:latest
    container_name: unsloth-studio
    ports:
      - "8888:8888"
    volumes:
      - /models/huggingface:/root/.cache/huggingface
    environment:
      - HF_HOME=/root/.cache/huggingface
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    restart: "no"

volumes:
  open-webui-data:
COMPOSEOF
chown charles:charles "$STACK_DIR/docker-compose.yml"
pass "docker-compose.yml written"

# ── Start Open WebUI ──────────────────────────────────────────────────────────
info "Starting Open WebUI..."
# Export .env vars so ${LITELLM_MASTER_KEY} in docker-compose.yml resolves correctly
set -a; source "$ENV_FILE"; set +a
cd "$STACK_DIR"
docker compose up -d open-webui \
    || fail "docker compose up failed — check Docker daemon"
sleep 5

docker ps --format '{{.Names}}' | grep -qF open-webui \
    || fail "Open WebUI container not running — check: docker logs open-webui"
pass "Open WebUI container running"

# ── Verify port 3000 ──────────────────────────────────────────────────────────
sleep 3
if curl -sf --max-time 5 http://localhost:3000 > /dev/null 2>&1; then
    pass "Open WebUI responding at :3000"
else
    info "⚠ Port 3000 not yet responding — may still be pulling image (~1GB)"
    info "  Check in 60s: curl -I http://localhost:3000"
fi

echo ""
echo "  Open WebUI: http://dc1.seabryd.local:3000"
echo "  First login: create an admin account."
echo "  Admin Panel → Users to add other LAN users."
echo "  (Self-registration is disabled)"
echo ""
echo ""; echo "========================================"
echo "  Docker setup complete"
echo "========================================"; echo ""
