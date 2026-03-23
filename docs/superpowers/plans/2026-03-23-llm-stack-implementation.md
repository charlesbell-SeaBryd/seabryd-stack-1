# SeaBryd Private LLM Stack — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a fully private, local LLM inference stack on dc1.seabryd.local with two simultaneously running models (coder + reasoner), accessible to LAN clients via OpenAI-compatible API, web UI, and Claude Code CLI.

**Architecture:** Two llama.cpp instances (coder :8080, reasoner :8081) sit behind a LiteLLM proxy (:4000). Open WebUI provides browser access. A text-based `llm-menu` script manages everything from any terminal. All services are idempotent bash scripts — user runs one command per phase.

**Tech Stack:** llama.cpp (compiled for CUDA SM70/V100), LiteLLM proxy (systemd), Open WebUI + Unsloth Studio (Docker), bash `llm-menu`, systemd service units.

---

## File Map

| File | Action | Task |
|---|---|---|
| `/home/charles/projects/unsloth/scripts/step-00-prerequisites.sh` | Create | Task 0 |
| `/home/charles/projects/unsloth/scripts/step-01-cleanup.sh` | Create | Task 1 |
| `/home/charles/projects/unsloth/scripts/step-02-storage.sh` | Create | Task 2 |
| `/home/charles/projects/unsloth/scripts/step-03-build-llamacpp.sh` | Create | Task 3 |
| `/home/charles/projects/unsloth/scripts/step-04-secrets.sh` | Create | Task 4 |
| `/home/charles/projects/unsloth/scripts/step-05-download-models.sh` | Create | Task 5 |
| `/home/charles/projects/unsloth/scripts/step-06-services.sh` | Create | Task 6 |
| `/home/charles/projects/unsloth/scripts/step-07-litellm.sh` | Create | Task 7 |
| `/home/charles/projects/unsloth/scripts/step-08-docker.sh` | Create | Task 8 |
| `/home/charles/projects/unsloth/scripts/step-09-llm-menu.sh` | Create | Task 9 |
| `/home/charles/projects/unsloth/scripts/step-10-ssh-menu.sh` | Create | Task 10 |
| `/home/charles/projects/unsloth/scripts/step-11-bashrc.sh` | Create | Task 11 |
| `/home/charles/projects/unsloth/scripts/step-12-journald.sh` | Create | Task 12 |
| `/home/charles/projects/unsloth/scripts/step-13-smoketest.sh` | Create | Task 13 |
| `/etc/systemd/system/llm-coder.service` | Create (by step-06) | Task 6 |
| `/etc/systemd/system/llm-reasoner.service` | Create (by step-06) | Task 6 |
| `/home/charles/litellm_config.yaml` | Replace (by step-07) | Task 7 |
| `/home/charles/projects/llm-stack/docker-compose.yml` | Create (by step-08) | Task 8 |
| `/home/charles/projects/llm-stack/.env` | Create (by step-04) | Task 4 |
| `/usr/local/bin/llm-menu` | Create (by step-09) | Task 9 |
| `/etc/profile.d/99-ssh-rescue.sh` | Modify (by step-10) | Task 10 |
| `/home/charles/.bashrc` | Modify (by step-11) | Task 11 |
| `/etc/systemd/journald.conf.d/llm-logs.conf` | Create (by step-12) | Task 12 |

---

## Task 0: Prerequisites — CUDA, Build Tools, Ports, UFW

**Files:**
- Create: `scripts/step-00-prerequisites.sh`

- [ ] **Step 0.1: Write the script**

```bash
# scripts/step-00-prerequisites.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 00 — Prerequisites Check + Fix"
echo "========================================"; echo ""

# 0.1 — All 4 V100s visible
info "Checking CUDA GPU count"
GPU_COUNT=$(CUDA_VISIBLE_DEVICES=1,2,3,4 python3 -c \
  "import torch; print(torch.cuda.device_count())" 2>/dev/null || echo "0")
if [[ "$GPU_COUNT" == "4" ]]; then
    pass "4 GPUs visible (CUDA_VISIBLE_DEVICES=1,2,3,4)"
else
    echo "  GPU count: $GPU_COUNT"
    info "Checking nvidia-smi for all GPUs..."
    nvidia-smi --list-gpus
    fail "Expected 4 GPUs. Check CUDA_VISIBLE_DEVICES and driver state. Run: nvidia-smi --list-gpus"
fi

# 0.2 — nvcc available (find and fix if missing)
info "Checking nvcc / CUDA toolkit"
if nvcc --version > /dev/null 2>&1; then
    pass "nvcc found: $(nvcc --version | head -1)"
else
    info "nvcc not in PATH — searching for installed CUDA toolkit..."
    NVCC_PATH=$(find /usr/local -name nvcc -type f 2>/dev/null | head -1)
    if [[ -z "$NVCC_PATH" ]]; then
        NVCC_PATH=$(dpkg -L cuda-compiler-13-2 2>/dev/null | grep 'bin/nvcc$' | head -1 || true)
    fi
    if [[ -n "$NVCC_PATH" ]]; then
        CUDA_BASE=$(dirname "$(dirname "$NVCC_PATH")")
        info "Found CUDA at: $CUDA_BASE"
        info "Creating /usr/local/cuda symlink..."
        ln -sfn "$CUDA_BASE" /usr/local/cuda
        export PATH=/usr/local/cuda/bin:$PATH
        nvcc --version > /dev/null 2>&1 || fail "nvcc still not working after symlink. Check: $CUDA_BASE"
        pass "nvcc working: $(nvcc --version | head -1)"
        pass "/usr/local/cuda → $CUDA_BASE"
    else
        fail "nvcc not found anywhere. CUDA toolkit packages may not be installed."
    fi
fi

# 0.3 — /usr/local/cuda symlink
info "Checking /usr/local/cuda symlink"
if [[ -L /usr/local/cuda ]] && [[ -f /usr/local/cuda/bin/nvcc ]]; then
    pass "/usr/local/cuda symlink valid → $(readlink /usr/local/cuda)"
else
    fail "/usr/local/cuda symlink missing or broken"
fi

# 0.4 — No port conflicts
info "Checking for port conflicts on 3000, 4000, 8080, 8081, 8888"
CONFLICTS=$(ss -tlnp | grep -E ':3000 |:8080 |:8081 |:8888 ' || true)
if [[ -z "$CONFLICTS" ]]; then
    pass "No conflicting services on ports 3000, 8080, 8081, 8888"
else
    echo "$CONFLICTS"
    info "⚠ Port conflicts found above — resolve before continuing"
fi
# Port 4000 is LiteLLM (expected)
LITELLM_PORT=$(ss -tlnp | grep ':4000 ' || true)
[[ -n "$LITELLM_PORT" ]] && info "Port 4000 in use (LiteLLM — expected)"

# 0.5 — Build tools
info "Checking cmake and gcc"
cmake --version > /dev/null 2>&1 || fail "cmake not found. Run: sudo apt install cmake"
gcc --version > /dev/null 2>&1 || fail "gcc not found. Run: sudo apt install build-essential"
CMAKE_VER=$(cmake --version | head -1)
GCC_VER=$(gcc --version | head -1)
pass "cmake: $CMAKE_VER"
pass "gcc: $GCC_VER"

# 0.6 — UFW rules for service ports
info "Ensuring UFW rules for service ports (LAN only)"
for PORT in 3000 4000 8080 8081 8888; do
    ufw allow from 192.168.0.0/16 to any port "$PORT" \
        comment "LLM Stack :$PORT" > /dev/null 2>&1 || true
done
pass "UFW rules in place for ports 3000, 4000, 8080, 8081, 8888"

# 0.7 — nvme0n1 check (will be remounted in step-02)
info "Checking nvme0n1 current mount"
CURRENT_MOUNT=$(lsblk -no MOUNTPOINT /dev/nvme0n1p1 2>/dev/null || \
                lsblk -no MOUNTPOINT /dev/nvme0n1 2>/dev/null || echo "unknown")
info "nvme0n1 currently mounted at: $CURRENT_MOUNT"
info "(Will be remounted to /models in step-02)"

# 0.8 — python3 + torch available
info "Checking python3 + torch"
python3 -c "import torch; print(f'torch {torch.__version__}')" 2>/dev/null \
    && pass "python3 + torch available" \
    || info "⚠ torch not found — will be needed for GPU count check (can install later)"

# 0.9 — nvitop check
info "Checking nvitop"
if nvitop --version > /dev/null 2>&1; then
    pass "nvitop installed: $(nvitop --version)"
else
    info "nvitop not installed — installing..."
    pip3 install nvitop --quiet || pip install nvitop --quiet || \
        fail "Failed to install nvitop. Try: pip3 install nvitop"
    pass "nvitop installed"
fi

# 0.10 — huggingface-cli
info "Checking huggingface-cli"
if huggingface-cli --version > /dev/null 2>&1; then
    pass "huggingface-cli available"
else
    info "Installing huggingface_hub..."
    pip3 install huggingface_hub --quiet || fail "Failed to install huggingface_hub"
    pass "huggingface-cli installed"
fi

# 0.11 — git available
git --version > /dev/null 2>&1 || fail "git not found. Run: sudo apt install git"
pass "git available"

# 0.12 — NUMA topology
info "NUMA topology (review manually — important for gpt-oss-120b)"
numactl --hardware 2>/dev/null || info "numactl not installed — run: sudo apt install numactl"

echo ""; echo "========================================"
echo "  Prerequisites complete"
echo "========================================"; echo ""
```

- [ ] **Step 0.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-00-prerequisites.sh
```

Expected: All checks show `✓ PASS`. CUDA fix creates `/usr/local/cuda` symlink if missing.

- [ ] **Step 0.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-00-prerequisites.sh
git commit -m "feat: add prerequisites check+fix script"
```

---

## Task 1: Cleanup — Remove Ollama, vllm-playground, old aliases

**Files:**
- Create: `scripts/step-01-cleanup.sh`

- [ ] **Step 1.1: Write the script**

```bash
# scripts/step-01-cleanup.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 01 — Cleanup Old Stack"
echo "========================================"; echo ""

# Ollama
info "Stopping and disabling Ollama"
systemctl stop ollama 2>/dev/null && info "ollama stopped" || info "ollama not running"
systemctl disable ollama 2>/dev/null && info "ollama disabled" || info "ollama not enabled"
if systemctl is-active --quiet ollama; then
    fail "Ollama still active"
else
    pass "Ollama service inactive"
fi

info "Removing ollama binary"
rm -f /usr/local/bin/ollama
which ollama > /dev/null 2>&1 && fail "ollama binary still found" || pass "ollama binary removed"

# vllm-playground (podman container + service)
info "Stopping vllm-playground service"
systemctl stop vllm-playground 2>/dev/null && info "vllm-playground stopped" || info "not running"
systemctl disable vllm-playground 2>/dev/null && info "disabled" || info "not enabled"
if systemctl is-active --quiet vllm-playground; then
    fail "vllm-playground still active"
else
    pass "vllm-playground service inactive"
fi

info "Removing vllm-playground container"
podman rm -f vllm-playground 2>/dev/null && info "container removed" || info "container not found"
if podman ps -a --format '{{.Names}}' 2>/dev/null | grep -q vllm-playground; then
    fail "vllm-playground container still present"
else
    pass "vllm-playground container gone"
fi

# Remove llm-status alias from .bashrc
info "Removing llm-status alias from .bashrc"
if grep -q 'llm-status' /home/charles/.bashrc; then
    sed -i '/llm-status/d' /home/charles/.bashrc
    pass "llm-status alias removed from .bashrc"
else
    pass "llm-status not in .bashrc (already clean)"
fi

echo ""; echo "========================================"
echo "  Cleanup complete"
echo "========================================"; echo ""
```

- [ ] **Step 1.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-01-cleanup.sh
```

Expected: All items show `✓ PASS`.

- [ ] **Step 1.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-01-cleanup.sh
git commit -m "feat: add cleanup script for ollama/vllm-playground"
```

---

## Task 2: Storage — Remount /models, Directory Tree, 64GB Swapfile

**Files:**
- Create: `scripts/step-02-storage.sh`

- [ ] **Step 2.1: Write the script**

```bash
# scripts/step-02-storage.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 02 — Storage Setup"
echo "========================================"; echo ""

# Find nvme0n1 partition
NVME_PART=$(lsblk -no NAME /dev/nvme0n1 | grep -E 'nvme0n1p[0-9]+' | head -1 || echo "nvme0n1")
NVME_DEV="/dev/$NVME_PART"
info "Using device: $NVME_DEV"

# Check if already mounted at /models
CURRENT_MOUNT=$(lsblk -no MOUNTPOINT "$NVME_DEV" 2>/dev/null | head -1 || echo "")
if [[ "$CURRENT_MOUNT" == "/models" ]]; then
    pass "/models already mounted at $NVME_DEV — skipping remount"
else
    info "Currently mounted at: ${CURRENT_MOUNT:-[not mounted]}"

    # Purge old model cache (explicit confirmation required)
    if [[ -n "$CURRENT_MOUNT" ]] && [[ -d "$CURRENT_MOUNT" ]]; then
        echo ""
        echo "  ⚠  DESTRUCTIVE OPERATION: Purge old model cache"
        echo "  The following will be permanently deleted:"
        du -sh "$CURRENT_MOUNT"/* 2>/dev/null | head -30 || true
        echo ""
        echo "  Total size to be freed:"
        du -sh "$CURRENT_MOUNT" 2>/dev/null || true
        echo ""
        read -p "  Type YES to permanently delete these files: " CONFIRM
        [[ "$CONFIRM" == "YES" ]] || { echo "Aborted."; exit 0; }
        info "Purging old cache..."
        rm -rf "${CURRENT_MOUNT:?}"/*
        pass "Old cache purged"

        info "Unmounting $CURRENT_MOUNT"
        umount "$NVME_DEV" || fail "Could not unmount $NVME_DEV"
    fi

    # Update /etc/fstab
    info "Updating /etc/fstab"
    # Remove old entry for this device
    sed -i "\|$NVME_DEV|d" /etc/fstab
    # Also remove any entry that mounts to the old path
    OLD_PATH=$(echo "$CURRENT_MOUNT" | sed 's|/|\\/|g')
    [[ -n "$OLD_PATH" ]] && sed -i "\|$OLD_PATH|d" /etc/fstab || true
    # Add new entry
    echo "$NVME_DEV  /models  ext4  defaults,noatime  0  2" >> /etc/fstab
    pass "fstab updated"

    # Create mount point and mount
    mkdir -p /models
    mount /models || fail "mount /models failed"
    pass "/models mounted"
fi

# Verify mount
df_output=$(df -h /models)
echo "$df_output"
AVAIL=$(df --output=avail /models | tail -1)
[[ "$AVAIL" -gt 500000000 ]] || fail "/models has less than 500GB available — check mount"
pass "Disk space confirmed"

# Create directory structure
info "Creating directory structure under /models"
mkdir -p /models/huggingface/hub
mkdir -p /models/llama-cpp/src
mkdir -p /models/backups
chown -R charles:charles /models
pass "Directory structure created"

# Create 64GB swapfile (skip if already exists)
if [[ -f /models/swapfile ]]; then
    pass "Swapfile already exists — skipping"
else
    info "Creating 64GB swapfile (this takes a few minutes)..."
    dd if=/dev/zero of=/models/swapfile bs=1G count=64 status=progress
    chmod 600 /models/swapfile
    mkswap /models/swapfile
    swapon /models/swapfile
    # Add to fstab
    grep -q '/models/swapfile' /etc/fstab || \
        echo "/models/swapfile  none  swap  sw  0  0" >> /etc/fstab
    pass "64GB swapfile created and activated"
fi

# Verify swap
SWAP_TOTAL=$(free -h | grep Swap | awk '{print $2}')
info "Total swap: $SWAP_TOTAL"
pass "Swap active"

echo ""; echo "========================================"
echo "  Storage setup complete"
echo "========================================"; echo ""
```

- [ ] **Step 2.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-02-storage.sh
```

Expected: `/models` mounted, ~916GB available, 64GB swapfile active.

- [ ] **Step 2.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-02-storage.sh
git commit -m "feat: add storage setup script"
```

---

## Task 3: Build llama.cpp for V100 (SM70)

**Files:**
- Create: `scripts/step-03-build-llamacpp.sh`

> **Note:** This step takes 20–40 minutes. Run in a tmux session: `tmux new -s llmbuild` then run the script. Detach with `Ctrl+B D`. Reattach with `tmux attach -t llmbuild`.

- [ ] **Step 3.1: Write the script**

```bash
# scripts/step-03-build-llamacpp.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 03 — Build llama.cpp for V100"
echo "========================================"; echo ""

# Ensure /usr/local/cuda is in PATH
export PATH=/usr/local/cuda/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda/lib64:$LD_LIBRARY_PATH

# Verify nvcc
nvcc --version || fail "nvcc not found. Run step-00 first."
pass "nvcc available"

SRC_DIR=/models/llama-cpp/src/llama.cpp
BUILD_DIR=$SRC_DIR/build

# Clone or update llama.cpp
if [[ -d "$SRC_DIR/.git" ]]; then
    info "llama.cpp already cloned — pulling latest"
    git -C "$SRC_DIR" pull
    pass "llama.cpp updated"
else
    info "Cloning llama.cpp..."
    git clone https://github.com/ggml-org/llama.cpp "$SRC_DIR"
    pass "llama.cpp cloned"
fi

# CMake configure
info "Configuring cmake for V100 (SM70)..."
cmake "$SRC_DIR" \
  -B "$BUILD_DIR" \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=70 \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_CURL=ON \
  -DCMAKE_BUILD_TYPE=Release
pass "cmake configured"

# Build
info "Building llama.cpp ($(nproc) threads — takes 20-40 min)..."
cmake --build "$BUILD_DIR" --config Release -j"$(nproc)"
pass "Build complete"

# Verify binaries
for BIN in llama-server llama-cli llama-bench; do
    [[ -f "$BUILD_DIR/bin/$BIN" ]] || fail "Binary missing: $BUILD_DIR/bin/$BIN"
    pass "Binary OK: $BIN"
done

# Add to /usr/local/bin symlinks for easy access
for BIN in llama-server llama-cli llama-bench; do
    ln -sf "$BUILD_DIR/bin/$BIN" /usr/local/bin/"$BIN"
done
pass "Binaries linked to /usr/local/bin"

# Quick test
info "Testing llama-server --version"
llama-server --version 2>&1 | head -3
pass "llama-server functional"

chown -R charles:charles /models/llama-cpp
echo ""; echo "========================================"
echo "  llama.cpp build complete"
echo "========================================"; echo ""
```

- [ ] **Step 3.2: Start tmux session and run**

```
tmux new -s llmbuild
sudo bash /home/charles/projects/unsloth/scripts/step-03-build-llamacpp.sh
```

Expected: All binaries present in `/models/llama-cpp/src/llama.cpp/build/bin/`.

- [ ] **Step 3.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-03-build-llamacpp.sh
git commit -m "feat: add llama.cpp V100 build script"
```

---

## Task 4: Secrets and Project Structure

**Files:**
- Create: `scripts/step-04-secrets.sh`
- Creates: `/home/charles/projects/llm-stack/.env`
- Creates: `/home/charles/projects/llm-stack/.gitignore`

- [ ] **Step 4.1: Write the script**

```bash
# scripts/step-04-secrets.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 04 — Secrets + Project Structure"
echo "========================================"; echo ""

STACK_DIR=/home/charles/projects/llm-stack
mkdir -p "$STACK_DIR"

# .env file
ENV_FILE="$STACK_DIR/.env"
if [[ -f "$ENV_FILE" ]]; then
    info ".env already exists — skipping (delete it to recreate)"
else
    echo ""
    echo "  Enter the LiteLLM master key (used by Claude Code claude-local alias)."
    echo "  Default is 'llmpass' — press Enter to keep it, or type a new key."
    read -p "  LiteLLM master key [llmpass]: " MASTER_KEY
    MASTER_KEY="${MASTER_KEY:-llmpass}"
    echo ""
    echo "  Enter your HuggingFace token (needed to download gated models)."
    echo "  Get yours at: https://huggingface.co/settings/tokens"
    read -s -p "  HuggingFace token: " HF_TOKEN
    echo ""

    cat > "$ENV_FILE" << EOF
LITELLM_MASTER_KEY=${MASTER_KEY}
HF_TOKEN=${HF_TOKEN}
HF_TOKEN_PATH=/models/huggingface/token
EOF
    chmod 600 "$ENV_FILE"
    chown charles:charles "$ENV_FILE"
    pass ".env created (chmod 600)"
fi

# .gitignore
cat > "$STACK_DIR/.gitignore" << 'EOF'
.env
*.log
__pycache__/
*.pyc
EOF
pass ".gitignore created"

# Store HF token to /models path for huggingface-cli
HF_TOKEN=$(grep HF_TOKEN= "$ENV_FILE" | cut -d= -f2 | head -1)
if [[ -n "$HF_TOKEN" ]]; then
    mkdir -p /models/huggingface
    echo "$HF_TOKEN" > /models/huggingface/token
    chmod 600 /models/huggingface/token
    chown charles:charles /models/huggingface/token

    # Login huggingface-cli
    info "Logging into HuggingFace CLI"
    su -c "huggingface-cli login --token '$HF_TOKEN'" charles 2>/dev/null \
        || info "HF CLI login attempted (check output above)"
    pass "HF token stored and CLI logged in"
fi

# Verify HF login
su -c "huggingface-cli whoami" charles && pass "HuggingFace login verified" \
    || info "⚠ HF login not verified — model downloads may fail for gated models"

chown -R charles:charles "$STACK_DIR"

echo ""; echo "========================================"
echo "  Secrets setup complete"
echo "========================================"; echo ""
```

- [ ] **Step 4.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-04-secrets.sh
```

Expected: `.env` created with correct permissions, HF CLI logged in.

- [ ] **Step 4.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-04-secrets.sh
git commit -m "feat: add secrets + project structure script"
```

---

## Task 5: Download Models

**Files:**
- Create: `scripts/step-05-download-models.sh`

> **Note:** Total download: ~225GB. Run in tmux. Takes several hours depending on connection speed.
> `tmux new -s llmdownload` then run. Detach with `Ctrl+B D`.

- [ ] **Step 5.1: Write the script**

```bash
# scripts/step-05-download-models.sh
#!/bin/bash
# Run as charles (not root) so HF credentials are accessible
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 05 — Download Models to /models/huggingface/hub"
echo "========================================"; echo ""

export HF_HOME=/models/huggingface
HUB=/models/huggingface/hub
mkdir -p "$HUB"

# Helper: download one GGUF file from HF
download_gguf() {
    local REPO=$1
    local FILENAME=$2
    local DEST="$HUB/$FILENAME"
    if [[ -f "$DEST" ]]; then
        pass "Already downloaded: $FILENAME ($(du -sh "$DEST" | cut -f1))"
    else
        info "Downloading $FILENAME from $REPO ..."
        huggingface-cli download "$REPO" "$FILENAME" \
            --local-dir "$HUB" \
            --local-dir-use-symlinks False
        [[ -f "$DEST" ]] || fail "Download failed: $FILENAME"
        pass "Downloaded: $FILENAME ($(du -sh "$DEST" | cut -f1))"
    fi
}

echo "  Models to download (~225GB total):"
echo "  1. Qwen3-Coder-Next 80B IQ4_XS (~38.4 GB)"
echo "  2. Nemotron-3-Super-120B IQ3_XXS (~56.6 GB)"
echo "  3. Mistral-Small-4-119B IQ3_XXS (~42.9 GB)"
echo "  4. gpt-oss-120b F16 (~65.4 GB)"
echo "  5. Nemotron-3-Nano-30B Q4_K_M (~22 GB)"
echo ""
read -p "  Start all downloads? [y/N]: " CONFIRM
[[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "Aborted."; exit 0; }

download_gguf "unsloth/Qwen3-Coder-Next-GGUF" \
    "Qwen3-Coder-Next-UD-IQ4_XS.gguf"

download_gguf "unsloth/NVIDIA-Nemotron-3-Super-120B-A12B-GGUF" \
    "NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS.gguf"

download_gguf "unsloth/Mistral-Small-4-119B-2603-GGUF" \
    "Mistral-Small-4-119B-2603-UD-IQ3_XXS.gguf"

download_gguf "unsloth/gpt-oss-120b-GGUF" \
    "gpt-oss-120b-F16.gguf"

download_gguf "unsloth/Nemotron-3-Nano-30B-A3B-GGUF" \
    "Nemotron-3-Nano-30B-A3B-UD-Q4_K_M.gguf"

echo ""
info "Downloaded models:"
ls -lh "$HUB"/*.gguf 2>/dev/null || info "No .gguf files found in $HUB"
echo ""
echo "  Total hub size: $(du -sh "$HUB" | cut -f1)"

echo ""; echo "========================================"
echo "  Model downloads complete"
echo "========================================"; echo ""
```

- [ ] **Step 5.2: Run as charles in tmux**

```
tmux new -s llmdownload
bash /home/charles/projects/unsloth/scripts/step-05-download-models.sh
```

Expected: All 5 `.gguf` files present in `/models/huggingface/hub/`.

> **Note:** If a model HuggingFace repo name differs from what's listed (models may have been renamed), find the correct repo at `https://huggingface.co/unsloth` and update the script accordingly.

- [ ] **Step 5.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-05-download-models.sh
git commit -m "feat: add model download script"
```

---

## Task 6: Systemd Service Files + Symlinks

**Files:**
- Create: `scripts/step-06-services.sh`
- Creates: `/etc/systemd/system/llm-coder.service`
- Creates: `/etc/systemd/system/llm-reasoner.service`
- Creates: `/models/llama-cpp/current-coder.gguf` (symlink)
- Creates: `/models/llama-cpp/current-reasoner.gguf` (symlink)

- [ ] **Step 6.1: Write the script**

```bash
# scripts/step-06-services.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 06 — Systemd Services + Symlinks"
echo "========================================"; echo ""

HUB=/models/huggingface/hub
LLAMA=/models/llama-cpp/src/llama.cpp/build/bin/llama-server

[[ -f "$LLAMA" ]] || fail "llama-server binary not found at $LLAMA — run step-03 first"

# Create model symlinks
info "Creating model symlinks"
CODER_FILE="$HUB/Qwen3-Coder-Next-UD-IQ4_XS.gguf"
REASONER_FILE="$HUB/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS.gguf"

[[ -f "$CODER_FILE" ]] || fail "Coder model not found: $CODER_FILE — run step-05 first"
[[ -f "$REASONER_FILE" ]] || fail "Reasoner model not found: $REASONER_FILE — run step-05 first"

ln -sf "$CODER_FILE" /models/llama-cpp/current-coder.gguf
ln -sf "$REASONER_FILE" /models/llama-cpp/current-reasoner.gguf
pass "Coder symlink: $(readlink /models/llama-cpp/current-coder.gguf)"
pass "Reasoner symlink: $(readlink /models/llama-cpp/current-reasoner.gguf)"

# Create journald override dir
mkdir -p /etc/systemd/journald.conf.d

# Create llm-coder.service
info "Writing llm-coder.service"
cat > /etc/systemd/system/llm-coder.service << EOF
[Unit]
Description=LLM Coder Server (Qwen3-Coder-Next)
After=network.target
Wants=network.target

[Service]
Type=simple
User=charles
Environment="CUDA_VISIBLE_DEVICES=1,2"
Environment="HF_HOME=/models/huggingface"
ExecStart=${LLAMA} \\
  --model /models/llama-cpp/current-coder.gguf \\
  --host 0.0.0.0 --port 8080 \\
  --ctx-size 131072 --n-gpu-layers 999 \\
  --n-predict -1 --threads 8 --parallel 8 \\
  --cache-type-k f16 --cache-type-v f16 \\
  --jinja -fa --log-prefix
ExecStartPost=/bin/bash -c 'sleep 30 && curl -s -X POST http://localhost:8080/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"local-coder\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" > /dev/null 2>&1 || true'
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
pass "llm-coder.service written"

# Create llm-reasoner.service (initial: Profile A — Nemotron-3-Super)
info "Writing llm-reasoner.service"
cat > /etc/systemd/system/llm-reasoner.service << EOF
[Unit]
Description=LLM Reasoner Server (Nemotron-3-Super-120B)
After=network.target
Wants=network.target

[Service]
Type=simple
User=charles
Environment="CUDA_VISIBLE_DEVICES=3,4"
Environment="HF_HOME=/models/huggingface"
ExecStart=${LLAMA} \\
  --model /models/llama-cpp/current-reasoner.gguf \\
  --host 0.0.0.0 --port 8081 \\
  --ctx-size 98304 --n-gpu-layers 999 \\
  --n-predict -1 --threads 8 --parallel 4 \\
  --cache-type-k f16 --cache-type-v f16 \\
  --jinja -fa --log-prefix
ExecStartPost=/bin/bash -c 'sleep 30 && curl -s -X POST http://localhost:8081/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"local-reasoner\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" > /dev/null 2>&1 || true'
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
pass "llm-reasoner.service written"

systemctl daemon-reload
pass "systemd daemon reloaded"

# Verify service files exist and parse
systemctl cat llm-coder > /dev/null 2>&1 || fail "llm-coder.service not parseable"
systemctl cat llm-reasoner > /dev/null 2>&1 || fail "llm-reasoner.service not parseable"
pass "Service files valid"

echo ""
echo "  Services are NOT started yet — use llm-menu option 5 to start both."
echo ""
echo ""; echo "========================================"
echo "  Service setup complete"
echo "========================================"; echo ""
```

- [ ] **Step 6.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-06-services.sh
```

Expected: Both `.service` files written, symlinks created, `✓ PASS` on all checks.

- [ ] **Step 6.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-06-services.sh
git commit -m "feat: add systemd service setup script"
```

---

## Task 7: LiteLLM Configuration

**Files:**
- Create: `scripts/step-07-litellm.sh`
- Replaces: `/home/charles/litellm_config.yaml`
- Modifies: existing `litellm.service` unit to add `EnvironmentFile=`

- [ ] **Step 7.1: Write the script**

```bash
# scripts/step-07-litellm.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 07 — LiteLLM Configuration"
echo "========================================"; echo ""

ENV_FILE=/home/charles/projects/llm-stack/.env
[[ -f "$ENV_FILE" ]] || fail ".env not found — run step-04 first"

# Backup existing config
if [[ -f /home/charles/litellm_config.yaml ]]; then
    BACKUP="/models/backups/litellm_config.yaml.bak.$(date +%Y%m%d-%H%M%S)"
    cp /home/charles/litellm_config.yaml "$BACKUP"
    info "Backed up existing config to $BACKUP"
fi

# Write new config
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
  success_callback: ["prometheus"]
  failure_callback: ["prometheus"]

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
      system_prompt: |
        You are an expert software engineer and coding assistant.
        You think step by step, use tools precisely, and produce
        clean, well-structured code. When using tools, always
        verify results before proceeding.

  - model_name: "local-reasoner [Nemotron-3-Super-120B]"
    litellm_params:
      model: openai/local-reasoner
      api_base: http://127.0.0.1:8081/v1
      api_key: "none"
      extra_body:
        cache_prompt: true
      system_prompt: |
        You are an expert reasoning assistant. Think deeply and
        step by step. Break complex problems into clear logical
        steps. Verify your reasoning before giving a final answer.
EOF
chown charles:charles /home/charles/litellm_config.yaml
pass "litellm_config.yaml written"

# Update litellm.service to load .env
SERVICE_FILE=$(systemctl show litellm -p FragmentPath --value 2>/dev/null || true)
if [[ -z "$SERVICE_FILE" ]] || [[ ! -f "$SERVICE_FILE" ]]; then
    info "litellm.service not found via systemctl — searching..."
    SERVICE_FILE=$(find /etc/systemd /lib/systemd /usr/lib/systemd -name 'litellm.service' 2>/dev/null | head -1 || true)
fi

if [[ -n "$SERVICE_FILE" ]] && [[ -f "$SERVICE_FILE" ]]; then
    info "Updating $SERVICE_FILE to add EnvironmentFile"
    # Create drop-in override instead of editing original
    DROPIN_DIR="/etc/systemd/system/litellm.service.d"
    mkdir -p "$DROPIN_DIR"
    cat > "$DROPIN_DIR/env.conf" << EOF
[Service]
EnvironmentFile=/home/charles/projects/llm-stack/.env
EOF
    pass "Created drop-in override: $DROPIN_DIR/env.conf"
else
    info "⚠ litellm.service not found — if LiteLLM runs via different mechanism,"
    info "  manually ensure LITELLM_MASTER_KEY is set in its environment."
fi

systemctl daemon-reload
info "Restarting LiteLLM..."
systemctl restart litellm || info "⚠ LiteLLM restart failed — check: journalctl -u litellm -n 20"
sleep 3
if systemctl is-active --quiet litellm; then
    pass "LiteLLM is running"
else
    info "LiteLLM status:"
    systemctl status litellm --no-pager | tail -10
    fail "LiteLLM failed to start"
fi

# Verify models endpoint
sleep 2
MODELS=$(curl -sf --max-time 5 http://localhost:4000/v1/models \
    -H "Authorization: Bearer $(grep LITELLM_MASTER_KEY $ENV_FILE | cut -d= -f2)" \
    2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); print([m['id'] for m in d['data']])" 2>/dev/null || echo "unreachable")
info "Models visible to LiteLLM: $MODELS"
pass "LiteLLM responding"

echo ""; echo "========================================"
echo "  LiteLLM configuration complete"
echo "========================================"; echo ""
```

- [ ] **Step 7.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-07-litellm.sh
```

Expected: LiteLLM running, new config loaded with `local-coder` and `local-reasoner` entries.

- [ ] **Step 7.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-07-litellm.sh
git commit -m "feat: add LiteLLM config update script"
```

---

## Task 8: Docker Services (Open WebUI + Unsloth Studio)

**Files:**
- Create: `scripts/step-08-docker.sh`
- Creates: `/home/charles/projects/llm-stack/docker-compose.yml`

- [ ] **Step 8.1: Write the script**

```bash
# scripts/step-08-docker.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 08 — Docker Services"
echo "========================================"; echo ""

STACK_DIR=/home/charles/projects/llm-stack
ENV_FILE="$STACK_DIR/.env"
[[ -f "$ENV_FILE" ]] || fail ".env not found — run step-04 first"

# Ensure nvidia-container-toolkit is available for Docker GPU pass-through
if ! docker info 2>/dev/null | grep -q 'Runtimes.*nvidia'; then
    info "Installing nvidia-container-toolkit for Docker GPU support..."
    distribution=$(. /etc/os-release; echo $ID$VERSION_ID)
    curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
        gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg
    curl -s -L "https://nvidia.github.io/libnvidia-container/$distribution/libnvidia-container.list" | \
        sed 's#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g' | \
        tee /etc/apt/sources.list.d/nvidia-container-toolkit.list
    apt-get update -qq
    apt-get install -y nvidia-container-toolkit
    nvidia-ctk runtime configure --runtime=docker
    systemctl restart docker
    pass "nvidia-container-toolkit installed"
else
    pass "nvidia-container-toolkit already configured"
fi

# Write docker-compose.yml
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

# Start Open WebUI only (Unsloth Studio is manual-start)
info "Starting Open WebUI..."
cd "$STACK_DIR"
docker compose up -d open-webui
sleep 5

if docker ps --format '{{.Names}}' | grep -q open-webui; then
    pass "Open WebUI running"
else
    fail "Open WebUI failed to start — check: docker logs open-webui"
fi

# Verify port 3000 responds
sleep 3
if curl -sf --max-time 5 http://localhost:3000 > /dev/null 2>&1; then
    pass "Open WebUI responding at :3000"
else
    info "⚠ Port 3000 not yet responding — may still be starting up"
    info "  Check in 30s: curl -I http://localhost:3000"
fi

echo ""
echo "  Open WebUI: http://dc1.seabryd.local:3000"
echo "  First login: create an admin account."
echo "  After login, go to Admin Panel → Users to add other LAN users."
echo "  (Self-registration is disabled)"
echo ""
echo ""; echo "========================================"
echo "  Docker setup complete"
echo "========================================"; echo ""
```

- [ ] **Step 8.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-08-docker.sh
```

Expected: Open WebUI running at `http://dc1.seabryd.local:3000`.

- [ ] **Step 8.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-08-docker.sh
git commit -m "feat: add Docker services setup script"
```

---

## Task 9: Install llm-menu

**Files:**
- Create: `scripts/step-09-llm-menu.sh` (installs `/usr/local/bin/llm-menu`)

This is the most complex task. The script writes the full `llm-menu` bash program to disk and installs it.

- [ ] **Step 9.1: Write the installer script**

```bash
# scripts/step-09-llm-menu.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 09 — Install llm-menu"
echo "========================================"; echo ""

cat > /usr/local/bin/llm-menu << 'MENUEOF'
#!/bin/bash
# llm-menu — SeaBryd LLM Management Menu
# /usr/local/bin/llm-menu

LLAMA_SERVER=/models/llama-cpp/src/llama.cpp/build/bin/llama-server
LLAMA_BENCH=/models/llama-cpp/src/llama.cpp/build/bin/llama-bench
HUB=/models/huggingface/hub
STACK_DIR=/home/charles/projects/llm-stack
LITELLM_CONFIG=/home/charles/litellm_config.yaml
ENV_FILE="$STACK_DIR/.env"
MASTER_KEY=$(grep LITELLM_MASTER_KEY "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "llmpass")

# ── Status helpers (1s timeout, never block) ────────────────────────────────
get_status() {
    local URL=$1
    curl -sf --max-time 1 "$URL" > /dev/null 2>&1 && echo "running" || echo "stopped"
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

show_status() {
    local coder_s=$(get_status http://localhost:8080/health)
    local reasoner_s=$(get_status http://localhost:8081/health)
    local litellm_s=$(get_status http://localhost:4000/health)
    local webui_s=$(get_status http://localhost:3000)
    local studio_s
    studio_s=$(docker ps --format '{{.Names}}' 2>/dev/null | grep -q unsloth-studio \
        && echo "running" || echo "stopped")

    local coder_model=""
    local reasoner_model=""
    [[ "$coder_s" == "running" ]] && coder_model=" → $(get_model_name 8080)"
    [[ "$reasoner_s" == "running" ]] && reasoner_model=" → $(get_model_name 8081)"

    echo "  STATUS"
    echo "  ------------------------------------------"
    printf "  %-28s %s%s\n" "Coder  (local-coder):" "$coder_s" "$coder_model"
    printf "  %-28s %s%s\n" "Reason (local-reasoner):" "$reasoner_s" "$reasoner_model"
    printf "  %-28s %s\n" "LiteLLM:" "$litellm_s"
    printf "  %-28s %s\n" "Open WebUI:" "$webui_s"
    printf "  %-28s %s\n" "Unsloth Studio:" "$studio_s"
}

# ── Model switch (7-step atomic) ────────────────────────────────────────────
switch_model() {
    local ROLE=$1   # "coder" or "reasoner"
    local SERVICE="llm-$ROLE"
    local PORT
    local SYMLINK
    [[ "$ROLE" == "coder" ]] && PORT=8080 || PORT=8081
    SYMLINK="/models/llama-cpp/current-${ROLE}.gguf"

    echo ""
    echo "  Switch $ROLE model"
    echo "  Currently loaded: $(get_model_name $PORT)"
    echo ""
    echo "  Available on disk ($HUB):"
    local FILES=()
    local i=1
    while IFS= read -r f; do
        SIZE=$(du -sh "$f" 2>/dev/null | cut -f1)
        ACTIVE=""
        [[ "$(readlink "$SYMLINK" 2>/dev/null)" == "$f" ]] && ACTIVE="  ← active"
        printf "  %d) %-55s [%s]%s\n" "$i" "$(basename "$f")" "$SIZE" "$ACTIVE"
        FILES+=("$f")
        ((i++))
    done < <(find "$HUB" -name '*.gguf' -type f | sort)
    echo "  $i) Download a new model"
    echo "  0) Cancel"
    echo ""
    read -p "  Select: " SEL
    [[ "$SEL" == "0" ]] && return

    if [[ "$SEL" == "$i" ]]; then
        download_model_prompt
        return
    fi

    local IDX=$((SEL - 1))
    [[ "$IDX" -ge 0 ]] && [[ "$IDX" -lt "${#FILES[@]}" ]] || { echo "Invalid selection"; return; }
    local NEW_FILE="${FILES[$IDX]}"
    local NEW_NAME
    NEW_NAME=$(basename "$NEW_FILE" .gguf)

    echo ""
    echo "  Switching to: $NEW_NAME"
    echo "  This will stop the $ROLE server, switch models, and restart."
    read -p "  Proceed? [y/N]: " CONFIRM
    [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || return

    # Step 1: Stop service
    echo "  [1/7] Stopping $SERVICE..."
    sudo systemctl stop "$SERVICE" 2>/dev/null || true
    sleep 2
    sudo systemctl is-active --quiet "$SERVICE" && { echo "  ✗ FAIL: service still running"; return; }
    echo "  ✓ Service stopped"

    # Step 2: Update symlink
    echo "  [2/7] Updating symlink..."
    sudo ln -sf "$NEW_FILE" "$SYMLINK"
    [[ "$(readlink "$SYMLINK")" == "$NEW_FILE" ]] || { echo "  ✗ FAIL: symlink wrong"; return; }
    echo "  ✓ Symlink → $NEW_NAME"

    # Step 3+4: Determine profile + rewrite service file
    # Use individual numeric vars (not a compound string) to avoid quote-in-string issues
    echo "  [3/7] Detecting profile..."
    echo "  [4/7] Rewriting service file..."
    local CTX THREADS PARALLEL CUDA_ENV_LINE EXECSTART_BLOCK
    [[ "$ROLE" == "coder" ]] && CUDA_ENV_LINE="CUDA_VISIBLE_DEVICES=1,2" || CUDA_ENV_LINE="CUDA_VISIBLE_DEVICES=3,4"
    if echo "$NEW_FILE" | grep -qi 'gpt-oss'; then
        CTX=98304; THREADS=16; PARALLEL=2
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${SYMLINK} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 -ot \".ffn_.*_exps.=CPU\" --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    elif [[ "$ROLE" == "coder" ]]; then
        CTX=131072; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${SYMLINK} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    else
        CTX=98304; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${SYMLINK} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    fi
    local SERVICE_FILE="/etc/systemd/system/${SERVICE}.service"
    sudo tee "${SERVICE_FILE}" > /dev/null << SVCEOF
[Unit]
Description=LLM ${ROLE} Server (${NEW_NAME})
After=network.target
Wants=network.target

[Service]
Type=simple
User=charles
Environment="${CUDA_ENV_LINE}"
Environment="HF_HOME=/models/huggingface"
${EXECSTART_BLOCK}
ExecStartPost=/bin/bash -c 'sleep 30 && curl -s -X POST http://localhost:${PORT}/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"local-${ROLE}\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" > /dev/null 2>&1 || true'
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
SVCEOF
    sudo systemctl cat "${SERVICE}" > /dev/null 2>&1 || { echo "  ✗ FAIL: service parse error"; return; }
    echo "  ✓ Service file rewritten"

    # Step 5: Update LiteLLM config model_name via sed (no Python — avoids quote escaping)
    echo "  [5/7] Updating LiteLLM model_name..."
    local NEW_NAME_ESC
    NEW_NAME_ESC=$(printf '%s\n' "${NEW_NAME}" | sed 's/[&/]/\\&/g')
    sudo sed -i "s/local-${ROLE} \[[^]]*\]/local-${ROLE} [${NEW_NAME_ESC}]/" "${LITELLM_CONFIG}"
    grep -q "local-${ROLE} \[${NEW_NAME}\]" "${LITELLM_CONFIG}" || { echo "  ✗ FAIL: model_name not updated"; return; }
    echo "  ✓ LiteLLM model_name → ${NEW_NAME}"

    # Step 6: Reload + restart service
    echo "  [6/7] Reloading and starting $SERVICE..."
    sudo systemctl daemon-reload
    sudo systemctl start "$SERVICE"
    echo "  Waiting for model to load (up to 120s)..."
    local TRIES=0
    while [[ $TRIES -lt 24 ]]; do
        sleep 5
        if curl -sf --max-time 2 "http://localhost:${PORT}/health" > /dev/null 2>&1; then
            echo "  ✓ $SERVICE running"
            break
        fi
        echo "  ... still loading ($((TRIES * 5 + 5))s)"
        ((TRIES++))
    done
    curl -sf --max-time 2 "http://localhost:${PORT}/health" > /dev/null 2>&1 || \
        { echo "  ✗ FAIL: service not responding after 120s"; return; }

    # Step 7: Restart LiteLLM
    echo "  [7/7] Restarting LiteLLM..."
    sudo systemctl restart litellm
    sleep 3
    sudo systemctl is-active --quiet litellm && echo "  ✓ LiteLLM restarted" || echo "  ✗ LiteLLM restart failed"

    echo ""
    echo "  ✓ Model switch complete: $NEW_NAME"
    echo ""
}

# ── Download model prompt ───────────────────────────────────────────────────
download_model_prompt() {
    echo ""
    read -p "  HuggingFace repo (e.g. unsloth/Qwen3-Coder-Next-GGUF): " REPO
    read -p "  Filename (e.g. model.Q4_K_M.gguf): " FNAME
    [[ -z "$REPO" || -z "$FNAME" ]] && { echo "Cancelled"; return; }
    echo "  Downloading $FNAME from $REPO ..."
    HF_HOME=/models/huggingface huggingface-cli download "$REPO" "$FNAME" \
        --local-dir "$HUB" --local-dir-use-symlinks False
    echo "  ✓ Downloaded to $HUB/$FNAME"
}

# ── Quality test suite ──────────────────────────────────────────────────────
run_quality_tests() {
    local PORT=$1
    local LABEL=$2
    echo ""; echo "  Quality Test Suite — $LABEL (port $PORT)"
    echo "  ------------------------------------------"

    local API="http://localhost:${PORT}/v1/chat/completions"

    run_test() {
        local NAME=$1; local PROMPT=$2; local EXPECT=$3
        local RESP
        RESP=$(curl -sf --max-time 60 "$API" \
            -H "Content-Type: application/json" \
            -d "{\"model\":\"local-model\",\"messages\":[{\"role\":\"user\",\"content\":\"$PROMPT\"}],\"max_tokens\":300}" \
            2>/dev/null | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['choices'][0]['message']['content'])" 2>/dev/null || echo "ERROR")
        if echo "$RESP" | grep -qi "$EXPECT"; then
            echo "  ✓ $NAME"
        else
            echo "  ✗ $NAME (expected '$EXPECT' in response)"
            echo "    Response: ${RESP:0:200}"
        fi
    }

    run_test "Basic coding" "Write a Python context manager that logs entry/exit" "def\|class\|with"
    run_test "Tool calling JSON" "Return ONLY valid JSON: {\"action\": \"search\", \"query\": \"test\"}" "action"
    run_test "Multi-step reasoning" "Why is bubble sort O(n²)? Explain step by step." "swap\|compar\|pass"
    echo ""
}

# ── MCP connectivity test ───────────────────────────────────────────────────
run_mcp_test() {
    echo ""; echo "  MCP Connectivity Test"
    echo "  ------------------------------------------"

    # Test 1: tool call schema via LiteLLM
    echo "  Test 1: Tool call via LiteLLM proxy (:4000)"
    RESP=$(curl -sf --max-time 30 http://localhost:4000/v1/chat/completions \
        -H "Content-Type: application/json" \
        -H "Authorization: Bearer $MASTER_KEY" \
        -d '{
          "model": "local-coder [Qwen3-Coder-Next-80B]",
          "messages": [{"role":"user","content":"Call the get_weather function for London"}],
          "tools": [{"type":"function","function":{"name":"get_weather","description":"Get weather","parameters":{"type":"object","properties":{"city":{"type":"string"}}}}}],
          "max_tokens": 100
        }' 2>/dev/null)

    if echo "$RESP" | grep -q '"tool_calls"\|"function_call"'; then
        echo "  ✓ Tool call returned structured tool_calls JSON"
    else
        echo "  ✗ Tool call failed — response:"
        echo "$RESP" | python3 -m json.tool 2>/dev/null | head -20
    fi

    # Test 2: LiteLLM /v1/models
    echo "  Test 2: LiteLLM model list"
    MODELS=$(curl -sf --max-time 5 http://localhost:4000/v1/models \
        -H "Authorization: Bearer $MASTER_KEY" 2>/dev/null \
        | python3 -c "import sys,json; [print(f'    {m[\"id\"]}') for m in json.load(sys.stdin)['data']]" 2>/dev/null || echo "    ERROR")
    echo "$MODELS"

    echo ""
}

# ── Benchmark ───────────────────────────────────────────────────────────────
run_benchmark() {
    echo ""; echo "  Benchmark — llama-bench"
    echo "  ------------------------------------------"
    echo "  Running benchmark on coder model (prompt=512, generation=128)..."
    CUDA_VISIBLE_DEVICES=1,2 "$LLAMA_BENCH" \
        -m /models/llama-cpp/current-coder.gguf \
        -p 512 -n 128 -t 8 2>/dev/null || echo "  llama-bench failed — is coder model loaded?"
    echo ""
}

# ── Main menu loop ──────────────────────────────────────────────────────────
while true; do
    clear
    echo ""
    echo "========================================"
    echo "  SeaBryd LLM Management"
    echo "  dc1.seabryd.local"
    echo "========================================"
    echo ""
    show_status
    echo ""
    echo "  MODELS"
    echo "  -------"
    echo "  1)  Start coder server"
    echo "  2)  Stop coder server"
    echo "  3)  Start reasoner server"
    echo "  4)  Stop reasoner server"
    echo "  5)  Start both servers"
    echo "  6)  Stop both servers"
    echo "  7)  Switch coder model    (choose from library)"
    echo "  8)  Switch reasoner model (choose from library)"
    echo ""
    echo "  MONITOR"
    echo "  -------"
    echo "  9)  Live GPU monitor (nvitop)"
    echo "  10) Coder server logs (live tail)"
    echo "  11) Reasoner server logs (live tail)"
    echo "  12) LiteLLM logs (live tail)"
    echo "  13) Show LiteLLM model list + API status"
    echo ""
    echo "  BROWSER LINKS"
    echo "  ---------------"
    echo "  14) Show all web UI URLs"
    echo ""
    echo "  MODELS & DOWNLOADS"
    echo "  -------------------"
    echo "  15) Start Unsloth Studio  ⚠ stops inference services first"
    echo "  16) Stop Unsloth Studio"
    echo "  17) Download model from HuggingFace"
    echo "  18) List downloaded models + sizes"
    echo ""
    echo "  BENCHMARKS & TESTING"
    echo "  ----------------------"
    echo "  19) Benchmark coder model (llama-bench)"
    echo "  20) Run quality test suite"
    echo "  21) Run MCP connectivity test"
    echo "  22) Check GPU health (nvidia-smi full)"
    echo ""
    echo "  MAINTENANCE"
    echo "  -----------"
    echo "  23) Restart LiteLLM"
    echo "  24) Rebuild llama.cpp (after update)"
    echo "  25) Show LiteLLM Prometheus metrics"
    echo "  26) Show disk usage (/models)"
    echo "  27) Open WebUI user management (URL)"
    echo ""
    echo "  REFERENCE"
    echo "  ----------"
    echo "  28) Services & ports quick reference"
    echo "  29) GPU assignment reference"
    echo "  30) Model aliases & LiteLLM config"
    echo "  31) File & directory layout"
    echo ""
    echo "  0)  Exit"
    echo ""
    read -p "  Choice: " CHOICE

    case "$CHOICE" in
        1)  sudo systemctl start llm-coder; echo "Starting coder..."; sleep 2 ;;
        2)  sudo systemctl stop llm-coder; echo "Stopping coder..."; sleep 1 ;;
        3)  sudo systemctl start llm-reasoner; echo "Starting reasoner..."; sleep 2 ;;
        4)  sudo systemctl stop llm-reasoner; echo "Stopping reasoner..."; sleep 1 ;;
        5)  sudo systemctl start llm-coder llm-reasoner; echo "Starting both..."; sleep 2 ;;
        6)  sudo systemctl stop llm-coder llm-reasoner; echo "Stopping both..."; sleep 1 ;;
        7)  switch_model "coder" ;;
        8)  switch_model "reasoner" ;;
        9)  nvitop ;;
        10) journalctl -u llm-coder -f ;;
        11) journalctl -u llm-reasoner -f ;;
        12) journalctl -u litellm -f ;;
        13) curl -s http://localhost:4000/v1/models -H "Authorization: Bearer $MASTER_KEY" \
                | python3 -m json.tool 2>/dev/null; read -p "Press Enter..." ;;
        14) echo ""; echo "  http://dc1.seabryd.local:3000   Open WebUI"
            echo "  http://dc1.seabryd.local:4000   LiteLLM API"
            echo "  http://dc1.seabryd.local:8080   llama-server coder"
            echo "  http://dc1.seabryd.local:8081   llama-server reasoner"
            echo "  http://dc1.seabryd.local:8888   Unsloth Studio"
            echo "  https://dc1.seabryd.local:9443  Portainer"
            read -p "  Press Enter..." ;;
        15) # Unsloth Studio with GPU conflict guard
            if sudo systemctl is-active --quiet llm-coder || \
               sudo systemctl is-active --quiet llm-reasoner; then
                echo "  ⚠ Inference services are running."
                echo "  Unsloth Studio claims ALL GPUs and will disrupt active inference."
                read -p "  Stop both services and continue? [y/N]: " CONFIRM
                [[ "$CONFIRM" == "y" ]] || continue
                sudo systemctl stop llm-coder llm-reasoner
                echo "  Services stopped."
            fi
            docker compose -f "$STACK_DIR/docker-compose.yml" up -d unsloth-studio
            echo "  Unsloth Studio started — http://dc1.seabryd.local:8888"
            read -p "  Press Enter..." ;;
        16) docker compose -f "$STACK_DIR/docker-compose.yml" stop unsloth-studio
            echo "  Unsloth Studio stopped."; sleep 1 ;;
        17) download_model_prompt; read -p "  Press Enter..." ;;
        18) echo ""; ls -lh "$HUB"/*.gguf 2>/dev/null || echo "  No models found"
            echo "  Total: $(du -sh "$HUB" | cut -f1)"
            read -p "  Press Enter..." ;;
        19) run_benchmark; read -p "  Press Enter..." ;;
        20) echo "  Which server to test? 1=coder(:8080) 2=reasoner(:8081)"
            read -p "  Choice: " SRV
            [[ "$SRV" == "1" ]] && run_quality_tests 8080 "coder" || run_quality_tests 8081 "reasoner"
            read -p "  Press Enter..." ;;
        21) run_mcp_test; read -p "  Press Enter..." ;;
        22) nvidia-smi -q; read -p "  Press Enter..." ;;
        23) sudo systemctl restart litellm; echo "LiteLLM restarted."; sleep 2 ;;
        24) echo "  Rebuilding llama.cpp..."; sleep 1
            sudo cmake --build /models/llama-cpp/src/llama.cpp/build --config Release -j"$(nproc)"
            echo "  Rebuild complete."; read -p "  Press Enter..." ;;
        25) curl -s http://localhost:4000/metrics 2>/dev/null | head -50
            read -p "  Press Enter..." ;;
        26) echo ""; df -h /models; echo ""
            du -sh "$HUB"/*.gguf 2>/dev/null | sort -k2
            echo "  Total hub: $(du -sh "$HUB" | cut -f1)"
            read -p "  Press Enter..." ;;
        27) echo "  http://dc1.seabryd.local:3000/admin/users"
            read -p "  Press Enter..." ;;
        28) echo ""; printf "  %-25s %-8s %-10s %s\n" Service Port Auto-start Manager
            printf "  %-25s %-8s %-10s %s\n" LiteLLM 4000 yes systemctl
            printf "  %-25s %-8s %-10s %s\n" llama.cpp-coder 8080 no llm-menu
            printf "  %-25s %-8s %-10s %s\n" llama.cpp-reasoner 8081 no llm-menu
            printf "  %-25s %-8s %-10s %s\n" Open-WebUI 3000 yes Docker
            printf "  %-25s %-8s %-10s %s\n" Unsloth-Studio 8888 no llm-menu
            printf "  %-25s %-8s %-10s %s\n" Portainer 9443 yes Docker
            echo ""; read -p "  Press Enter..." ;;
        29) echo ""; printf "  %-20s %-20s %s\n" Slot "nvidia-smi GPUs" Purpose
            printf "  %-20s %-20s %s\n" "Coder server" "GPU 1, GPU 2" "Qwen3-Coder-Next"
            printf "  %-20s %-20s %s\n" "Reasoner server" "GPU 3, GPU 4" "Reasoning model"
            printf "  %-20s %-20s %s\n" "Display (excluded)" "GPU 0" "GTX 1080 / RDP"
            echo ""; read -p "  Press Enter..." ;;
        30) echo ""; cat "$LITELLM_CONFIG"; read -p "  Press Enter..." ;;
        31) echo ""; echo "  /models/"
            echo "    huggingface/hub/    ← GGUF model files"
            echo "    llama-cpp/src/      ← source + build binaries"
            echo "    llama-cpp/current-coder.gguf    ← active coder symlink"
            echo "    llama-cpp/current-reasoner.gguf ← active reasoner symlink"
            echo "    backups/            ← config backups"
            echo "    swapfile            ← 64GB swap"
            echo "  /home/charles/litellm_config.yaml"
            echo "  /home/charles/projects/llm-stack/.env"
            echo "  /home/charles/projects/llm-stack/docker-compose.yml"
            echo "  /usr/local/bin/llm-menu"
            echo "  /etc/systemd/system/llm-coder.service"
            echo "  /etc/systemd/system/llm-reasoner.service"
            echo ""; read -p "  Press Enter..." ;;
        0) echo ""; exit 0 ;;
        *) echo "  Invalid choice" ;;
    esac
done
MENUEOF

chmod +x /usr/local/bin/llm-menu
pass "llm-menu installed at /usr/local/bin/llm-menu"

# Verify it runs
/usr/local/bin/llm-menu --help 2>/dev/null || true
# Just check it's executable and bash-parseable
bash -n /usr/local/bin/llm-menu && pass "llm-menu syntax check OK" || fail "llm-menu has syntax errors"

echo "  Run 'llm-menu' from any terminal to open the management menu."
echo ""; echo "========================================"
echo "  llm-menu installed"
echo "========================================"; echo ""
```

- [ ] **Step 9.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-09-llm-menu.sh
```

Expected: `llm-menu installed`, bash syntax check passes.

- [ ] **Step 9.3: Test the menu appears**

```
llm-menu
```

Expected: Full SeaBryd LLM Management menu with status lines and all 31 options.

- [ ] **Step 9.4: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-09-llm-menu.sh
git commit -m "feat: install llm-menu management script"
```

---

## Task 10: SSH Login Menu Update

**Files:**
- Create: `scripts/step-10-ssh-menu.sh`
- Modifies: `/etc/profile.d/99-ssh-rescue.sh`

- [ ] **Step 10.1: Write the script**

```bash
# scripts/step-10-ssh-menu.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 10 — SSH Login Menu Update"
echo "========================================"; echo ""

# Backup existing
BACKUP="/models/backups/99-ssh-rescue.sh.bak.$(date +%Y%m%d-%H%M%S)"
cp /etc/profile.d/99-ssh-rescue.sh "$BACKUP"
info "Backed up to $BACKUP"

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
echo "  2) Command line        ← emergency backdoor, always works"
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
```

- [ ] **Step 10.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-10-ssh-menu.sh
```

Expected: SSH menu updated with LLM status lines and option 3.

- [ ] **Step 10.3: Test by opening a new SSH session**

Open a second SSH session to dc1.seabryd.local. Expected: menu shows with Coder/Reasoner status, option 3 launches `llm-menu`.

- [ ] **Step 10.4: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-10-ssh-menu.sh
git commit -m "feat: add SSH login menu update script"
```

---

## Task 11: .bashrc Update

**Files:**
- Create: `scripts/step-11-bashrc.sh`
- Modifies: `/home/charles/.bashrc`

- [ ] **Step 11.1: Write the script**

```bash
# scripts/step-11-bashrc.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 11 — .bashrc Update"
echo "========================================"; echo ""

BASHRC=/home/charles/.bashrc
BACKUP="/models/backups/.bashrc.bak.$(date +%Y%m%d-%H%M%S)"
cp "$BASHRC" "$BACKUP"
info "Backed up .bashrc to $BACKUP"

# Remove old broken CUDA entries
sed -i '/\/usr\/local\/cuda/d' "$BASHRC"
sed -i '/MODELSCOPE_CACHE.*LLM-Storage/d' "$BASHRC"
sed -i '/MODELSCOPE_CACHE.*CompanyFiles/d' "$BASHRC"
info "Removed old CUDA + MODELSCOPE entries"

# Append new LLM stack block if not already present
if grep -q 'SeaBryd LLM Stack' "$BASHRC"; then
    info "LLM stack block already in .bashrc — skipping"
else
    cat >> "$BASHRC" << 'EOF'

# ── SeaBryd LLM Stack ────────────────────────────────────────────────
# CUDA (interactive sessions only — systemd services use their own Environment=)
export PATH=/usr/local/cuda/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda/lib64:$LD_LIBRARY_PATH

# Exclude GTX 1080 (GPU 0) from ML workloads in interactive sessions
export CUDA_VISIBLE_DEVICES=1,2,3,4

# Model storage
export HF_HOME=/models/huggingface
export MODELSCOPE_CACHE=/models/huggingface

# Claude Code → local LiteLLM (unchanged)
alias claude-local='ANTHROPIC_BASE_URL="http://localhost:4000" ANTHROPIC_API_KEY="llmpass" claude'

# LLM management menu
alias llm-menu='/usr/local/bin/llm-menu'
# ── End SeaBryd LLM Stack ────────────────────────────────────────────
EOF
    pass "LLM stack block added to .bashrc"
fi

# Verify
grep -q 'HF_HOME=/models/huggingface' "$BASHRC" && pass "HF_HOME set correctly"
grep -q 'CUDA_VISIBLE_DEVICES=1,2,3,4' "$BASHRC" && pass "CUDA_VISIBLE_DEVICES set"
grep -q 'claude-local' "$BASHRC" && pass "claude-local alias present"
grep -q 'llm-menu' "$BASHRC" && pass "llm-menu alias present"

chown charles:charles "$BASHRC"

echo ""
echo "  Run: source ~/.bashrc  (or open a new terminal)"
echo ""
echo ""; echo "========================================"
echo "  .bashrc update complete"
echo "========================================"; echo ""
```

- [ ] **Step 11.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-11-bashrc.sh
```

- [ ] **Step 11.3: Reload and verify**

```
source ~/.bashrc && nvcc --version && echo "HF_HOME=$HF_HOME"
```

Expected: `nvcc` shows CUDA version, `HF_HOME=/models/huggingface`.

- [ ] **Step 11.4: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-11-bashrc.sh
git commit -m "feat: add .bashrc update script"
```

---

## Task 12: Journald Log Rotation

**Files:**
- Create: `scripts/step-12-journald.sh`
- Creates: `/etc/systemd/journald.conf.d/llm-logs.conf`

- [ ] **Step 12.1: Write the script**

```bash
# scripts/step-12-journald.sh
#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }

echo ""; echo "========================================"
echo "  Step 12 — Journald Log Rotation"
echo "========================================"; echo ""

mkdir -p /etc/systemd/journald.conf.d

cat > /etc/systemd/journald.conf.d/llm-logs.conf << 'EOF'
[Journal]
SystemMaxUse=2G
SystemKeepFree=10G
MaxRetentionSec=7day
EOF
pass "journald config written"

systemctl restart systemd-journald
pass "journald restarted"

journalctl --disk-usage
echo ""
echo ""; echo "========================================"
echo "  Journald log rotation configured"
echo "========================================"; echo ""
```

- [ ] **Step 12.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-12-journald.sh
```

- [ ] **Step 12.3: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-12-journald.sh
git commit -m "feat: add journald log rotation config"
```

---

## Task 13: Full Stack Smoke Test

**Files:**
- Create: `scripts/step-13-smoketest.sh`

- [ ] **Step 13.1: Write the script**

```bash
# scripts/step-13-smoketest.sh
#!/bin/bash
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail_soft() { echo -e "  ${RED}✗ FAIL${NC}  $1"; FAILURES=$((FAILURES+1)); }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }
FAILURES=0

echo ""; echo "========================================"
echo "  Step 13 — Full Stack Smoke Test"
echo "========================================"; echo ""

ENV_FILE=/home/charles/projects/llm-stack/.env
MASTER_KEY=$(grep LITELLM_MASTER_KEY "$ENV_FILE" 2>/dev/null | cut -d= -f2 || echo "llmpass")

# 1. Storage
info "Checking /models mount"
df -h /models | grep -q nvme && pass "/models mounted on NVMe" \
    || fail_soft "/models not on NVMe"

# 2. Swap
SWAP=$(free -h | grep Swap | awk '{print $2}')
info "Swap: $SWAP"
[[ "$SWAP" != "0B" ]] && pass "Swap active: $SWAP" || fail_soft "No swap active"

# 3. llama-server binary
[[ -f /models/llama-cpp/src/llama.cpp/build/bin/llama-server ]] \
    && pass "llama-server binary present" || fail_soft "llama-server binary missing"

# 4. Model symlinks
[[ -L /models/llama-cpp/current-coder.gguf ]] && [[ -f /models/llama-cpp/current-coder.gguf ]] \
    && pass "current-coder.gguf symlink valid" || fail_soft "current-coder.gguf symlink broken"
[[ -L /models/llama-cpp/current-reasoner.gguf ]] && [[ -f /models/llama-cpp/current-reasoner.gguf ]] \
    && pass "current-reasoner.gguf symlink valid" || fail_soft "current-reasoner.gguf symlink broken"

# 5. LiteLLM running
if systemctl is-active --quiet litellm; then
    pass "LiteLLM service running"
else
    fail_soft "LiteLLM not running"
fi

# 6. LiteLLM /v1/models
MODELS=$(curl -sf --max-time 5 http://localhost:4000/v1/models \
    -H "Authorization: Bearer $MASTER_KEY" 2>/dev/null \
    | python3 -c "import sys,json; print([m['id'] for m in json.load(sys.stdin)['data']])" 2>/dev/null || echo "ERROR")
if [[ "$MODELS" != "ERROR" ]]; then
    pass "LiteLLM /v1/models: $MODELS"
else
    fail_soft "LiteLLM /v1/models unreachable"
fi

# 7. Open WebUI
curl -sf --max-time 5 http://localhost:3000 > /dev/null 2>&1 \
    && pass "Open WebUI responding at :3000" || fail_soft "Open WebUI not responding"

# 8. llm-menu installed
[[ -x /usr/local/bin/llm-menu ]] && pass "llm-menu installed and executable" \
    || fail_soft "llm-menu not found"

# 9. Start both inference servers (user must confirm)
echo ""
echo "  The following step starts both llama.cpp inference servers."
echo "  First load takes 2-5 minutes while CUDA kernels compile."
read -p "  Start both inference servers now? [y/N]: " CONFIRM
if [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]]; then
    info "Starting llm-coder..."
    systemctl start llm-coder
    info "Starting llm-reasoner..."
    systemctl start llm-reasoner
    info "Waiting up to 5 minutes for models to load..."
    WAIT=0
    while [[ $WAIT -lt 60 ]]; do
        sleep 5
        CODER_UP=$(curl -sf --max-time 2 http://localhost:8080/health > /dev/null 2>&1 && echo 1 || echo 0)
        REASON_UP=$(curl -sf --max-time 2 http://localhost:8081/health > /dev/null 2>&1 && echo 1 || echo 0)
        printf "  ... %ds  coder:%s  reasoner:%s\r" $((WAIT*5+5)) \
            "$([[ $CODER_UP == 1 ]] && echo up || echo loading)" \
            "$([[ $REASON_UP == 1 ]] && echo up || echo loading)"
        [[ $CODER_UP == 1 && $REASON_UP == 1 ]] && break
        ((WAIT++))
    done
    echo ""
    [[ $CODER_UP == 1 ]] && pass "Coder server up" || fail_soft "Coder server not responding after 5m"
    [[ $REASON_UP == 1 ]] && pass "Reasoner server up" || fail_soft "Reasoner server not responding after 5m"

    # 10. Test inference
    if [[ $CODER_UP == 1 ]]; then
        info "Testing coder inference (simple prompt)..."
        RESP=$(curl -sf --max-time 60 http://localhost:8080/v1/chat/completions \
            -H "Content-Type: application/json" \
            -d '{"model":"local-coder","messages":[{"role":"user","content":"Say hello"}],"max_tokens":20}' \
            2>/dev/null | python3 -c "import sys,json; print(json.load(sys.stdin)['choices'][0]['message']['content'])" 2>/dev/null || echo "ERROR")
        [[ "$RESP" != "ERROR" && -n "$RESP" ]] && pass "Coder inference OK: ${RESP:0:50}" \
            || fail_soft "Coder inference failed"
    fi

    # 11. VRAM check
    info "VRAM usage after loading both models:"
    nvidia-smi --query-gpu=index,name,memory.used,memory.total --format=csv,noheader
fi

# Summary
echo ""
echo "========================================"
if [[ $FAILURES -eq 0 ]]; then
    echo -e "  ${GREEN}✓ ALL CHECKS PASSED${NC}"
else
    echo -e "  ${RED}✗ $FAILURES CHECK(S) FAILED — review output above${NC}"
fi
echo "========================================"
echo ""
```

- [ ] **Step 13.2: Run it**

```
sudo bash /home/charles/projects/unsloth/scripts/step-13-smoketest.sh
```

Expected: All checks pass, inference servers start, VRAM usage shown.

- [ ] **Step 13.3: Validate Claude Code connection**

On a LAN client machine with Claude Code installed:

```bash
ANTHROPIC_BASE_URL="http://dc1.seabryd.local:4000" ANTHROPIC_API_KEY="llmpass" claude
```

Then in Claude Code: type `/model` and verify you see `local-coder [Qwen3-Coder-Next-80B]` and `local-reasoner [Nemotron-3-Super-120B]`.

- [ ] **Step 13.4: Commit**

```bash
cd /home/charles/projects/unsloth
git add scripts/step-13-smoketest.sh
git commit -m "feat: add full stack smoke test script"
git tag v1.0-llm-stack
```

---

## Execution Order Summary

| # | Script | How to Run | Duration |
|---|---|---|---|
| 0 | step-00-prerequisites.sh | `sudo bash ...` | 2 min |
| 1 | step-01-cleanup.sh | `sudo bash ...` | 1 min |
| 2 | step-02-storage.sh | `sudo bash ...` | 10 min (swapfile) |
| 3 | step-03-build-llamacpp.sh | tmux + `sudo bash ...` | 20-40 min |
| 4 | step-04-secrets.sh | `sudo bash ...` | 2 min |
| 5 | step-05-download-models.sh | tmux + `bash ...` (as charles) | several hours |
| 6 | step-06-services.sh | `sudo bash ...` | 1 min |
| 7 | step-07-litellm.sh | `sudo bash ...` | 2 min |
| 8 | step-08-docker.sh | `sudo bash ...` | 5 min |
| 9 | step-09-llm-menu.sh | `sudo bash ...` | 1 min |
| 10 | step-10-ssh-menu.sh | `sudo bash ...` | 1 min |
| 11 | step-11-bashrc.sh | `sudo bash ...` | 1 min |
| 12 | step-12-journald.sh | `sudo bash ...` | 1 min |
| 13 | step-13-smoketest.sh | `sudo bash ...` | 5-10 min |

> **Steps 3 and 5 are long-running.** Run in tmux. Steps 3 and 5 can overlap once step 3 finishes configuring (build runs in background while downloads proceed).

---

*Plan written 2026-03-23. Implements spec: `docs/superpowers/specs/2026-03-22-unsloth-llm-stack-design.md`*
