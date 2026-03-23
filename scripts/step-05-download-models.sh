#!/bin/bash
# Run as charles (not root) — HF credentials are in charles's home
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 05 — Download Models (~225GB total)"
echo "========================================"; echo ""

[[ $EUID -eq 0 ]] && fail "Run as charles, not root: bash $0"

export HF_HOME=/models/huggingface
HUB=/models/huggingface/hub
HF_CLI=/home/charles/.local/bin/hf
mkdir -p "$HUB"

[[ -x "$HF_CLI" ]] || fail "hf CLI not found at $HF_CLI — run step-04-secrets.sh first"

# Verify HF login before starting
"$HF_CLI" auth whoami > /dev/null 2>&1 \
    || fail "Not logged into HuggingFace. Run step-04-secrets.sh first."
pass "HuggingFace login verified"

# ── Download helper ───────────────────────────────────────────────────────────
# No -f pre-check: let the CLI manage idempotency and resumption.
# hf download skips complete files and resumes partial ones automatically.
download_gguf() {
    local REPO=$1
    local FILENAME=$2
    local DEST="$HUB/$FILENAME"
    info "Downloading $FILENAME from $REPO (CLI skips if already complete)..."
    "$HF_CLI" download "$REPO" "$FILENAME" \
        --local-dir "$HUB" \
        || fail "Download failed: $FILENAME"
    [[ -f "$DEST" ]] || fail "File not found after download: $DEST"
    pass "OK: $FILENAME ($(du -sh "$DEST" | cut -f1))"
}

# ── Confirmation ──────────────────────────────────────────────────────────────
echo "  Models to download (~225GB total):"
echo "  1. Qwen3-Coder-Next        IQ4_XS  ~38.4 GB  (coder)           single file"
echo "  2. Nemotron-3-Super-120B   IQ3_XXS ~56.6 GB  (reasoner)        3 shards"
echo "  3. Mistral-Small-4-119B    IQ3_XXS ~42.9 GB  (reasoner alt)    single file"
echo "  4. gpt-oss-120b            F16     ~65.4 GB  (reasoning)       single file"
echo "  5. Nemotron-3-Nano-30B     Q4_K_M  ~22 GB    (fast coder alt)  single file"
echo ""
echo "  Destination: $HUB"
echo "  Space available: $(df -h /models | awk 'NR==2{print $4}') free on /models"
echo ""
read -rp "  Start all downloads? [y/N]: " CONFIRM
[[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || { echo "Aborted."; exit 0; }
echo ""

# ── Downloads ─────────────────────────────────────────────────────────────────
# Note: if a repo name has changed, find current name at https://huggingface.co/unsloth
download_gguf "unsloth/Qwen3-Coder-Next-GGUF" \
    "Qwen3-Coder-Next-UD-IQ4_XS.gguf"

# Nemotron-3-Super IQ3_XXS is split into 3 shards in a subdirectory.
# All 3 must be in the same directory for llama-server to load them.
download_gguf "unsloth/NVIDIA-Nemotron-3-Super-120B-A12B-GGUF" \
    "UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00001-of-00003.gguf"
download_gguf "unsloth/NVIDIA-Nemotron-3-Super-120B-A12B-GGUF" \
    "UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00002-of-00003.gguf"
download_gguf "unsloth/NVIDIA-Nemotron-3-Super-120B-A12B-GGUF" \
    "UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00003-of-00003.gguf"

download_gguf "unsloth/Mistral-Small-4-119B-2603-GGUF" \
    "Mistral-Small-4-119B-2603-UD-IQ3_XXS.gguf"

download_gguf "unsloth/gpt-oss-120b-GGUF" \
    "gpt-oss-120b-F16.gguf"

download_gguf "unsloth/Nemotron-3-Nano-30B-A3B-GGUF" \
    "Nemotron-3-Nano-30B-A3B-Q4_K_M.gguf"

# ── Summary ───────────────────────────────────────────────────────────────────
echo ""
info "Downloaded models:"
find "$HUB" -name '*.gguf' -exec ls -lh {} \; 2>/dev/null || info "No .gguf files found in $HUB"
echo ""
echo "  Total hub size: $(du -sh "$HUB" | cut -f1)"

echo ""; echo "========================================"
echo "  Model downloads complete"
echo "========================================"
echo ""
echo "  Continue with (as root):"
echo "    sudo bash /home/charles/projects/unsloth/scripts/step-06-services.sh"
echo ""
