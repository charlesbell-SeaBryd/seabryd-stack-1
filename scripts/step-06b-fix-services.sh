#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 06b — Fix Service Files"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

LLAMA=/models/llama-cpp/src/llama.cpp/build/bin/llama-server
CODER_MODEL=/models/huggingface/hub/Qwen3-Coder-Next-UD-IQ4_XS.gguf
REASONER_MODEL=/models/huggingface/hub/UD-IQ3_XXS/NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS-00001-of-00003.gguf

[[ -f "$LLAMA" ]]          || fail "llama-server not found"
[[ -f "$CODER_MODEL" ]]    || fail "Coder model not found"
[[ -f "$REASONER_MODEL" ]] || fail "Reasoner model not found"

systemctl stop llm-coder llm-reasoner 2>/dev/null || true
info "Services stopped"

# ── llm-coder.service ─────────────────────────────────────────────────────────
info "Writing llm-coder.service"
tee /etc/systemd/system/llm-coder.service > /dev/null << EOF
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
  --model ${CODER_MODEL} \\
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
info "Writing llm-reasoner.service"
tee /etc/systemd/system/llm-reasoner.service > /dev/null << EOF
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
  --model ${REASONER_MODEL} \\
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

systemctl start llm-coder llm-reasoner
pass "Services started — watch with: journalctl -u llm-coder -f"

echo ""
echo "  Loading takes 2-5 minutes (CUDA kernel compile on first run)."
echo "  Watch: journalctl -u llm-coder -f"
echo "  Check: curl http://localhost:8080/health"
echo ""
echo ""; echo "========================================"
echo "  Service fix complete"
echo "========================================"; echo ""
