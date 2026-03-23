#!/bin/bash
set -eo pipefail
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""
echo "========================================"
echo "  Step 00d — Install CUDA 12 Toolkit"
echo "========================================"
echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

# Cleanup temp file on exit
trap 'rm -f /tmp/cuda-keyring.deb' EXIT

# ── Detect NVIDIA repo slug ───────────────────────────────────────────────────
# Mint, Pop!_OS, etc. set UBUNTU_CODENAME; plain Ubuntu sets ID=ubuntu.
. /etc/os-release
DISTRO=""
if [[ "$ID" == "ubuntu" ]]; then
    DISTRO="ubuntu$(echo "$VERSION_ID" | tr -d '.')"
elif [[ -n "${UBUNTU_CODENAME:-}" ]]; then
    case "$UBUNTU_CODENAME" in
        noble)   DISTRO="ubuntu2404" ;;
        jammy)   DISTRO="ubuntu2204" ;;
        focal)   DISTRO="ubuntu2004" ;;
        *) fail "Unknown Ubuntu base codename '$UBUNTU_CODENAME'. Set DISTRO manually." ;;
    esac
else
    fail "Cannot determine NVIDIA repo slug for distro '$ID $VERSION_ID'. Set DISTRO manually."
fi
info "Detected OS: $PRETTY_NAME"
info "Using NVIDIA repo slug: $DISTRO"

# ── Download and install cuda-keyring ────────────────────────────────────────
KEYRING_URL="https://developer.download.nvidia.com/compute/cuda/repos/${DISTRO}/x86_64/cuda-keyring_1.1-1_all.deb"
info "Downloading cuda-keyring for $DISTRO..."
wget -O /tmp/cuda-keyring.deb "$KEYRING_URL" \
    || fail "wget failed (URL: $KEYRING_URL). Check connectivity."
dpkg -i /tmp/cuda-keyring.deb \
    || fail "dpkg failed to install cuda-keyring — the .deb may be corrupt or wrong architecture"
pass "cuda-keyring installed (repo: $DISTRO)"

# Remove stale source lists from any previously installed keyring (any slug)
EXPECTED="/etc/apt/sources.list.d/cuda-${DISTRO}-x86_64.list"
STALE_REMOVED=0
for OLD_LIST in /etc/apt/sources.list.d/cuda-*.list; do
    if [[ -f "$OLD_LIST" && "$OLD_LIST" != "$EXPECTED" ]]; then
        info "Removing stale source list: $OLD_LIST"
        rm -f "$OLD_LIST"
        STALE_REMOVED=1
    fi
done
[[ "$STALE_REMOVED" -eq 1 ]] && pass "Stale source lists cleaned up" || info "No stale source lists found"

# ── Fix any broken dpkg state from phantom 13.2 packages ─────────────────────
info "Running apt-get install -f to reconcile dpkg state..."
apt-get install -f -y -q \
    || fail "apt-get install -f failed — dpkg state could not be reconciled (check dpkg output above)"

# ── Update apt cache ──────────────────────────────────────────────────────────
info "Running apt-get update..."
apt-get update -q \
    || fail "apt-get update failed — check NVIDIA repo connectivity and keyring"
pass "apt cache updated"

# ── Install first available CUDA 12.x (newest-first) ─────────────────────────
INSTALLED=""
for VER in 12-8 12-7 12-6 12-5 12-4 12-3 12-2 12-1 12-0; do
    if ! apt-cache show "cuda-nvcc-${VER}" > /dev/null 2>&1; then
        continue
    fi
    info "Found cuda-nvcc-${VER} — installing..."
    if apt-get install -y \
            "cuda-nvcc-${VER}" \
            "cuda-cudart-dev-${VER}"; then
        INSTALLED="$VER"
        break
    else
        info "Install of cuda-${VER} failed (possible conflict) — trying next version..."
    fi
done

[[ -z "$INSTALLED" ]] && fail "No CUDA 12.x packages could be installed. Check apt output above."
pass "Installed CUDA ${INSTALLED} toolkit"

# ── Locate nvcc via dpkg (authoritative) ─────────────────────────────────────
info "Locating nvcc from installed package..."
NVCC_PATH=$(dpkg -L "cuda-nvcc-${INSTALLED}" 2>/dev/null | grep '/bin/nvcc$' | head -1 || true)
[[ -z "$NVCC_PATH" ]] && fail "nvcc not found in dpkg -L output for cuda-nvcc-${INSTALLED}"
[[ -f "$NVCC_PATH" ]] || fail "dpkg claims nvcc at '$NVCC_PATH' but file not on disk"
pass "nvcc at: $NVCC_PATH"

CUDA_BASE=$(dirname "$(dirname "$NVCC_PATH")")
info "CUDA base: $CUDA_BASE"

# ── Create /usr/local/cuda symlink ────────────────────────────────────────────
ln -sfn "$CUDA_BASE" /usr/local/cuda
pass "/usr/local/cuda → $(readlink /usr/local/cuda)"

# ── Verify nvcc works ─────────────────────────────────────────────────────────
export PATH=/usr/local/cuda/bin:$PATH
NVCC_VER=$(nvcc --version | grep -oP 'release \K[0-9.]+' || true)
[[ -n "$NVCC_VER" ]] || fail "nvcc ran but version string not found — check output"
pass "nvcc working — version $NVCC_VER"

echo ""
echo "  /usr/local/cuda/bin is ready for llama.cpp build."
echo "  Continue with:"
echo "    sudo bash /home/charles/projects/unsloth/scripts/step-00-prerequisites.sh"
echo ""
echo "========================================"
echo "  CUDA 12 install complete"
echo "========================================"
echo ""
