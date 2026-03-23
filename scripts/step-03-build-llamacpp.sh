#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 03 — Build llama.cpp for V100"
echo "========================================"; echo ""

# ── CUDA path ─────────────────────────────────────────────────────────────────
export PATH=/usr/local/cuda/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda/lib64:${LD_LIBRARY_PATH:-}

nvcc --version || fail "nvcc not found. Run step-00d first."
pass "nvcc available"

# CURL dev headers required for -DLLAMA_CURL=ON
dpkg -s libcurl4-openssl-dev &>/dev/null \
    || fail "libcurl4-openssl-dev not installed. Run: apt install libcurl4-openssl-dev"
pass "libcurl4-openssl-dev present"

SRC_DIR=/models/llama-cpp/src/llama.cpp
BUILD_DIR=$SRC_DIR/build

# ── Clone or update llama.cpp ─────────────────────────────────────────────────
if [[ -d "$SRC_DIR/.git" ]]; then
    info "llama.cpp already cloned — pulling latest"
    BRANCH=$(git -C "$SRC_DIR" symbolic-ref --short HEAD 2>/dev/null || true)
    if [[ -n "$BRANCH" ]]; then
        git -C "$SRC_DIR" pull || fail "git pull failed"
        pass "llama.cpp updated (branch: $BRANCH)"
    else
        info "Repo is in detached HEAD state — skipping pull (pinned build)"
        pass "llama.cpp at pinned commit"
    fi
else
    info "Cloning llama.cpp..."
    git clone https://github.com/ggml-org/llama.cpp "$SRC_DIR" \
        || fail "git clone failed — check network connectivity"
    pass "llama.cpp cloned"
fi

# ── CMake configure ───────────────────────────────────────────────────────────
# Remove stale cache so re-runs pick up clean flags (prevents wrong config on retry)
[[ -f "$BUILD_DIR/CMakeCache.txt" ]] && { info "Removing stale CMakeCache.txt"; rm -f "$BUILD_DIR/CMakeCache.txt"; }
info "Configuring cmake for V100 (SM70)..."
cmake "$SRC_DIR" \
  -B "$BUILD_DIR" \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=70 \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_CURL=ON \
  -DCMAKE_BUILD_TYPE=Release \
  || fail "cmake configure failed"
pass "cmake configured"

# ── Build ─────────────────────────────────────────────────────────────────────
NPROC=$(nproc)
info "Building llama.cpp ($NPROC threads — takes 20-40 min)..."
cmake --build "$BUILD_DIR" --config Release -j"$NPROC" \
  || fail "cmake build failed"
pass "Build complete"

# ── Verify binaries ───────────────────────────────────────────────────────────
for BIN in llama-server llama-cli llama-bench; do
    [[ -f "$BUILD_DIR/bin/$BIN" ]] || fail "Binary missing: $BUILD_DIR/bin/$BIN"
    pass "Binary OK: $BIN"
done

# ── Symlink to /usr/local/bin ─────────────────────────────────────────────────
for BIN in llama-server llama-cli llama-bench; do
    ln -sf "$BUILD_DIR/bin/$BIN" /usr/local/bin/"$BIN"
done
pass "Binaries linked to /usr/local/bin"

# ── Quick smoke test ──────────────────────────────────────────────────────────
info "Testing llama-server --version"
llama-server --version 2>&1 | head -3
# Confirm CUDA was linked in (V100 won't appear until a model loads, but libcuda must be present)
if ldd "$BUILD_DIR/bin/llama-server" 2>/dev/null | grep -q libcuda; then
    pass "llama-server linked against libcuda (CUDA build confirmed)"
else
    info "WARNING: llama-server does not appear linked against libcuda — check cmake output"
fi
pass "llama-server functional"

chown -R charles:charles /models/llama-cpp

echo ""; echo "========================================"
echo "  llama.cpp build complete"
echo "========================================"
echo ""
echo "  Continue with:"
echo "    sudo bash /home/charles/projects/unsloth/scripts/step-04-secrets.sh"
echo ""
