#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""
echo "========================================"
echo "  Step 00c — Fix CUDA PATH"
echo "========================================"
echo ""

if [[ $EUID -ne 0 ]]; then
    fail "This script must be run as root (sudo)."
fi

# Find where dpkg installed nvcc
info "Locating nvcc from cuda-nvcc-13-2 package..."
NVCC_PATH=$(dpkg -L cuda-nvcc-13-2 2>/dev/null | grep 'bin/nvcc$' | head -1 || true)

if [[ -z "$NVCC_PATH" ]]; then
    info "dpkg -L didn't find nvcc — searching all known CUDA paths..."
    NVCC_PATH=$(find /usr/local /usr/bin /usr/lib -name nvcc -type f 2>/dev/null | head -1 || true)
fi

if [[ -z "$NVCC_PATH" ]]; then
    info "nvcc not found in any standard location."
    info "Full dpkg -L cuda-nvcc-13-2 output:"
    dpkg -L cuda-nvcc-13-2 2>/dev/null | head -30
    fail "Cannot locate nvcc. CUDA toolkit may need reinstall: sudo apt install --reinstall cuda-nvcc-13-2"
fi

pass "nvcc found at: $NVCC_PATH"

# Derive CUDA base dir (parent of bin/)
CUDA_BIN=$(dirname "$NVCC_PATH")
CUDA_BASE=$(dirname "$CUDA_BIN")
info "CUDA base directory: $CUDA_BASE"

# Guard: make sure CUDA_BASE actually looks like a CUDA root
if [[ ! -d "$CUDA_BASE/include" && ! -d "$CUDA_BASE/lib64" ]]; then
    fail "Derived CUDA base '$CUDA_BASE' does not look like a CUDA root (missing include/ and lib64/). Inspect manually: dpkg -L cuda-nvcc-13-2"
fi

# Create /usr/local/cuda symlink
info "Creating /usr/local/cuda → $CUDA_BASE"
ln -sfn "$CUDA_BASE" /usr/local/cuda
pass "/usr/local/cuda → $(readlink /usr/local/cuda)"

# Verify nvcc works with symlink
export PATH=/usr/local/cuda/bin:$PATH
nvcc --version || fail "nvcc binary found but failed to execute — check CUDA installation integrity"
pass "nvcc version: $(nvcc --version | grep -oP 'release \K[0-9.]+')"

# Show CUDA lib path for LD_LIBRARY_PATH
CUDA_LIB="$CUDA_BASE/lib64"
if [[ -d "$CUDA_LIB" ]]; then
    pass "CUDA lib64 at: $CUDA_LIB"
else
    info "⚠ $CUDA_LIB not found — check LD_LIBRARY_PATH manually"
fi

echo ""
echo "  Add to your shell (step-11-bashrc.sh will handle this):"
echo "    export PATH=/usr/local/cuda/bin:\$PATH"
echo "    export LD_LIBRARY_PATH=/usr/local/cuda/lib64:\$LD_LIBRARY_PATH"
echo ""
echo "========================================"
echo "  CUDA PATH fix complete"
echo "========================================"
echo ""
