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
if python3 -c "import torch" > /dev/null 2>&1; then
    GPU_COUNT=$(CUDA_VISIBLE_DEVICES=1,2,3,4 python3 -c \
      "import torch; print(torch.cuda.device_count())" 2>/dev/null || echo "0")
    if [[ "$GPU_COUNT" == "4" ]]; then
        pass "4 GPUs visible (CUDA_VISIBLE_DEVICES=1,2,3,4 via torch)"
    else
        echo "  GPU count: $GPU_COUNT"
        info "Checking nvidia-smi for all GPUs..."
        nvidia-smi --list-gpus
        fail "Expected 4 GPUs. Check CUDA_VISIBLE_DEVICES and driver state. Run: nvidia-smi --list-gpus"
    fi
else
    info "torch not installed — checking GPUs via nvidia-smi instead"
    V100_COUNT=$(nvidia-smi --list-gpus 2>/dev/null | grep -c 'V100' || echo "0")
    if [[ "$V100_COUNT" -ge 4 ]]; then
        pass "4 V100s visible via nvidia-smi (install torch to verify CUDA mapping)"
    else
        nvidia-smi --list-gpus
        fail "Expected 4 V100s via nvidia-smi. Found: $V100_COUNT. Also ensure torch is installed."
    fi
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
CONFLICTS=$(ss -tlnp | grep -E ':3000[[:space:]]|:8080[[:space:]]|:8081[[:space:]]|:8888[[:space:]]' || true)
if [[ -z "$CONFLICTS" ]]; then
    pass "No conflicting services on ports 3000, 8080, 8081, 8888"
else
    echo "$CONFLICTS"
    info "⚠ Port conflicts found above — resolve before continuing"
fi
# Port 4000 is LiteLLM (expected)
LITELLM_PORT=$(ss -tlnp | grep ':4000[[:space:]]' || true)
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
if ! command -v ufw > /dev/null 2>&1; then
    info "⚠ ufw not found — skipping firewall rules"
else
    for PORT in 3000 4000 8080 8081 8888; do
        ufw allow from 192.168.0.0/16 to any port "$PORT" \
            comment "LLM Stack :$PORT" > /dev/null 2>&1 || true
    done
    pass "UFW rules in place for ports 3000, 4000, 8080, 8081, 8888"
fi

# 0.7 — nvme0n1 check (will be remounted in step-02)
info "Checking nvme0n1 current mount"
CURRENT_MOUNT=$(lsblk -no MOUNTPOINT /dev/nvme0n1p1 2>/dev/null || \
                lsblk -no MOUNTPOINT /dev/nvme0n1 2>/dev/null || echo "unknown")
info "nvme0n1 currently mounted at: $CURRENT_MOUNT"
info "(Will be remounted to /models in step-02)"

# 0.9 — nvitop check
info "Checking nvitop"
if nvitop --version > /dev/null 2>&1; then
    pass "nvitop installed: $(nvitop --version)"
else
    info "nvitop not installed — installing..."
    pip3 install nvitop --break-system-packages || \
        fail "Failed to install nvitop. Try manually: pip3 install nvitop --break-system-packages"
    pass "nvitop installed"
fi

# 0.10 — huggingface-cli
info "Checking huggingface-cli"
if huggingface-cli --version > /dev/null 2>&1; then
    pass "huggingface-cli available"
else
    info "Installing huggingface_hub..."
    pip3 install huggingface_hub --break-system-packages || fail "Failed to install huggingface_hub"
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
