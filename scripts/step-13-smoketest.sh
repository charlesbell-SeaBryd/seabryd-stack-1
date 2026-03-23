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
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' "$ENV_FILE" 2>/dev/null | cut -d= -f2- || echo "llmpass")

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
read -rp "  Start both inference servers now? [y/N]: " CONFIRM
if [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]]; then
    info "Starting llm-coder..."
    systemctl start llm-coder
    info "Starting llm-reasoner..."
    systemctl start llm-reasoner
    info "Waiting up to 5 minutes for models to load..."
    WAIT=0
    CODER_UP=0
    REASON_UP=0
    while [[ $WAIT -lt 60 ]]; do
        sleep 5
        curl -sf --max-time 2 http://localhost:8080/health > /dev/null 2>&1 && CODER_UP=1 || CODER_UP=0
        curl -sf --max-time 2 http://localhost:8081/health > /dev/null 2>&1 && REASON_UP=1 || REASON_UP=0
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
