#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 06 — Systemd Services + Symlinks"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

HUB=/models/huggingface/hub
LLAMA=/models/llama-cpp/src/llama.cpp/build/bin/llama-server

[[ -f "$LLAMA" ]] || fail "llama-server binary not found at $LLAMA — run step-03 first"

# ── Model symlinks ────────────────────────────────────────────────────────────
info "Creating model symlinks"
CODER_FILE="$HUB/Qwen3-Coder-Next-UD-IQ4_XS.gguf"
# Nemotron IQ3_XXS is split — point to shard 1; llama-server finds the rest by index
REASONER_FILE="$HUB/UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00001-of-00003.gguf"
REASONER_SHARD2="$HUB/UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00002-of-00003.gguf"
REASONER_SHARD3="$HUB/UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00003-of-00003.gguf"

[[ -f "$CODER_FILE" ]]    || fail "Coder model not found: $CODER_FILE — run step-05 first"
[[ -f "$REASONER_FILE" ]] || fail "Reasoner shard 1 not found: $REASONER_FILE — run step-05 first"
[[ -f "$REASONER_SHARD2" ]] || fail "Reasoner shard 2 not found — run step-05 first"
[[ -f "$REASONER_SHARD3" ]] || fail "Reasoner shard 3 not found — run step-05 first"

ln -sf "$CODER_FILE"    /models/llama-cpp/current-coder.gguf
ln -sf "$REASONER_FILE" /models/llama-cpp/current-reasoner.gguf
pass "Coder symlink: $(readlink /models/llama-cpp/current-coder.gguf)"
pass "Reasoner symlink: $(readlink /models/llama-cpp/current-reasoner.gguf)"

# Resolve real paths for ExecStart — llama-server needs the actual filename
# to locate sibling shards (it looks for 00002, 00003 in the same directory)
CODER_REAL=$(readlink -f /models/llama-cpp/current-coder.gguf)
REASONER_REAL=$(readlink -f /models/llama-cpp/current-reasoner.gguf)

# ── llm-coder.service ─────────────────────────────────────────────────────────
# GPU assignment: V100 PCIE pair (devices 1,2) = 64GB VRAM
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
Environment="CUDA_DEVICE_ORDER=PCI_BUS_ID"
Environment="HF_HOME=/models/huggingface"
ExecStart=${LLAMA} \\
  --model ${CODER_REAL} \\
  --host 0.0.0.0 --port 8080 \\
  --ctx-size 131072 --n-gpu-layers 999 \\
  --n-predict -1 --threads 8 --parallel 8 \\
  --cache-type-k f16 --cache-type-v f16 \\
  --jinja --flash-attn=on --log-prefix
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
pass "llm-coder.service written"

# ── llm-reasoner.service ──────────────────────────────────────────────────────
# GPU assignment: V100 SXM2 pair (devices 3,4) = 64GB VRAM, higher bandwidth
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
Environment="CUDA_DEVICE_ORDER=PCI_BUS_ID"
Environment="HF_HOME=/models/huggingface"
ExecStart=${LLAMA} \\
  --model ${REASONER_REAL} \\
  --host 0.0.0.0 --port 8081 \\
  --ctx-size 98304 --n-gpu-layers 999 \\
  --n-predict -1 --threads 8 --parallel 4 \\
  --cache-type-k f16 --cache-type-v f16 \\
  --jinja --flash-attn=on --log-prefix
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
pass "llm-reasoner.service written"

systemctl daemon-reload && pass "systemd daemon reloaded"

# ── Verify service files parse ────────────────────────────────────────────────
systemctl cat llm-coder   > /dev/null 2>&1 || fail "llm-coder.service not parseable"
systemctl cat llm-reasoner > /dev/null 2>&1 || fail "llm-reasoner.service not parseable"
pass "Service files valid"

# ── Enable (but do NOT start) ────────────────────────────────────────────────
systemctl enable llm-coder llm-reasoner
pass "Services enabled (will start on next boot or via llm-menu)"

echo ""
echo "  Services are NOT started yet — models must be downloaded first."
echo "  After step-05 completes, start via: llm-menu → option 5"
echo ""
echo ""; echo "========================================"
echo "  Service setup complete"
echo "========================================"; echo ""
