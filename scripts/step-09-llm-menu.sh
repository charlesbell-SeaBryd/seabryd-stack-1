#!/bin/bash
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 09 — Install llm-menu"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

cat > /usr/local/bin/llm-menu << 'MENUEOF'
#!/bin/bash
# llm-menu — SeaBryd LLM Management Menu
# /usr/local/bin/llm-menu

LLAMA_SERVER=/models/llama-cpp/src/llama.cpp/build/bin/llama-server
LLAMA_BENCH=/models/llama-cpp/src/llama.cpp/build/bin/llama-bench
HUB=/models/huggingface/hub
HF_CLI=/home/charles/.local/bin/hf
STACK_DIR=/home/charles/projects/llm-stack
LITELLM_CONFIG=/home/charles/litellm_config.yaml
ENV_FILE="$STACK_DIR/.env"
MASTER_KEY=$(grep '^LITELLM_MASTER_KEY=' "$ENV_FILE" 2>/dev/null | cut -d= -f2- || echo "llmpass")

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
    printf "  %-28s %s%s\n" "Coder  (local-coder):"    "$coder_s"    "$coder_model"
    printf "  %-28s %s%s\n" "Reason (local-reasoner):" "$reasoner_s" "$reasoner_model"
    printf "  %-28s %s\n"   "LiteLLM:"                 "$litellm_s"
    printf "  %-28s %s\n"   "Open WebUI:"              "$webui_s"
    printf "  %-28s %s\n"   "Unsloth Studio:"          "$studio_s"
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
    read -rp "  Select: " SEL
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
    read -rp "  Proceed? [y/N]: " CONFIRM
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
    echo "  [3/7] Detecting profile..."
    echo "  [4/7] Rewriting service file..."
    # Resolve real path so llama-server can locate sibling shards by index
    local MODEL_PATH
    MODEL_PATH=$(readlink -f "$SYMLINK")
    local CTX THREADS PARALLEL CUDA_ENV_LINE EXECSTART_BLOCK
    [[ "$ROLE" == "coder" ]] && CUDA_ENV_LINE='CUDA_VISIBLE_DEVICES=1,2' || CUDA_ENV_LINE='CUDA_VISIBLE_DEVICES=3,4'
    if echo "$NEW_FILE" | grep -qi 'gpt-oss'; then
        CTX=98304; THREADS=16; PARALLEL=2
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 -ot \".ffn_.*_exps.=CPU\" --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --flash-attn=on --log-prefix"
    elif [[ "$ROLE" == "coder" ]]; then
        CTX=131072; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --flash-attn=on --log-prefix"
    else
        CTX=98304; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --flash-attn=on --log-prefix"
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
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
SVCEOF
    sudo systemctl cat "${SERVICE}" > /dev/null 2>&1 || { echo "  ✗ FAIL: service parse error"; return; }
    echo "  ✓ Service file rewritten"

    # Step 5: Update LiteLLM config model_name via sed
    echo "  [5/7] Updating LiteLLM model_name..."
    local NEW_NAME_ESC
    NEW_NAME_ESC=$(printf '%s\n' "${NEW_NAME}" | sed 's/[&/\]/\\&/g')
    sudo sed -i "s/local-${ROLE} \[[^]]*\]/local-${ROLE} [${NEW_NAME_ESC}]/" "${LITELLM_CONFIG}"
    local NEW_NAME_GREP
    NEW_NAME_GREP=$(printf '%s\n' "${NEW_NAME}" | sed 's/[.[\*^$]/\\&/g')
    grep -q "local-${ROLE} \[${NEW_NAME_GREP}\]" "${LITELLM_CONFIG}" \
        || { echo "  ✗ FAIL: model_name not updated in LiteLLM config"; return; }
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
    curl -sf --max-time 2 "http://localhost:${PORT}/health" > /dev/null 2>&1 \
        || { echo "  ✗ FAIL: service not responding after 120s"; return; }

    # Step 7: Restart LiteLLM
    echo "  [7/7] Restarting LiteLLM..."
    sudo systemctl restart litellm
    sleep 3
    sudo systemctl is-active --quiet litellm \
        && echo "  ✓ LiteLLM restarted" || echo "  ✗ LiteLLM restart failed"

    echo ""
    echo "  ✓ Model switch complete: $NEW_NAME"
    echo ""
}

# ── Download model prompt ───────────────────────────────────────────────────
download_model_prompt() {
    echo ""
    read -rp "  HuggingFace repo (e.g. unsloth/Qwen3-Coder-Next-GGUF): " REPO
    read -rp "  Filename (e.g. model.Q4_K_M.gguf): " FNAME
    [[ -z "$REPO" || -z "$FNAME" ]] && { echo "Cancelled"; return; }
    echo "  Downloading $FNAME from $REPO ..."
    sudo -u charles HF_HOME=/models/huggingface "$HF_CLI" download "$REPO" "$FNAME" \
        --local-dir "$HUB"
    [[ -f "$HUB/$FNAME" ]] && echo "  ✓ Downloaded to $HUB/$FNAME" \
        || echo "  ✗ Download may have failed — check $HUB"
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
            2>/dev/null \
            | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['choices'][0]['message']['content'])" \
            2>/dev/null || echo "ERROR")
        if echo "$RESP" | grep -qi "$EXPECT"; then
            echo "  ✓ $NAME"
        else
            echo "  ✗ $NAME (expected '$EXPECT' in response)"
            echo "    Response: ${RESP:0:200}"
        fi
    }

    run_test "Basic coding"        "Write a Python context manager that logs entry/exit" "def\|class\|with"
    run_test "Tool calling JSON"   "Return ONLY valid JSON: {\"action\": \"search\", \"query\": \"test\"}" "action"
    run_test "Multi-step reasoning" "Why is bubble sort O(n²)? Explain step by step." "swap\|compar\|pass"
    echo ""
}

# ── MCP connectivity test ───────────────────────────────────────────────────
run_mcp_test() {
    echo ""; echo "  MCP Connectivity Test"
    echo "  ------------------------------------------"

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

    echo "  Test 2: LiteLLM model list"
    curl -sf --max-time 5 http://localhost:4000/v1/models \
        -H "Authorization: Bearer $MASTER_KEY" 2>/dev/null \
        | python3 -c "import sys,json; [print(f'    {m[\"id\"]}') for m in json.load(sys.stdin)['data']]" \
        2>/dev/null || echo "    ERROR"
    echo ""
}

# ── Benchmark ───────────────────────────────────────────────────────────────
run_benchmark() {
    echo ""; echo "  Benchmark — llama-bench"
    echo "  ------------------------------------------"
    echo "  Running benchmark on coder model (prompt=512, generation=128)..."
    CUDA_VISIBLE_DEVICES=1,2 "$LLAMA_BENCH" \
        -m /models/llama-cpp/current-coder.gguf \
        -p 512 -n 128 -t 8 2>/dev/null \
        || echo "  llama-bench failed — is coder model loaded?"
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
    read -rp "  Choice: " CHOICE

    case "$CHOICE" in
        1)  sudo systemctl start llm-coder;   echo "Starting coder...";   sleep 2 ;;
        2)  sudo systemctl stop  llm-coder;   echo "Stopping coder...";   sleep 1 ;;
        3)  sudo systemctl start llm-reasoner; echo "Starting reasoner..."; sleep 2 ;;
        4)  sudo systemctl stop  llm-reasoner; echo "Stopping reasoner..."; sleep 1 ;;
        5)  sudo systemctl start llm-coder llm-reasoner; echo "Starting both..."; sleep 2 ;;
        6)  sudo systemctl stop  llm-coder llm-reasoner; echo "Stopping both..."; sleep 1 ;;
        7)  switch_model "coder" ;;
        8)  switch_model "reasoner" ;;
        9)  nvitop ;;
        10) journalctl -u llm-coder    -f ;;
        11) journalctl -u llm-reasoner -f ;;
        12) journalctl -u litellm      -f ;;
        13) curl -s http://localhost:4000/v1/models \
                -H "Authorization: Bearer $MASTER_KEY" \
                | python3 -m json.tool 2>/dev/null
            read -rp "Press Enter..." ;;
        14) echo ""
            echo "  http://dc1.seabryd.local:3000   Open WebUI"
            echo "  http://dc1.seabryd.local:4000   LiteLLM API"
            echo "  http://dc1.seabryd.local:8080   llama-server coder"
            echo "  http://dc1.seabryd.local:8081   llama-server reasoner"
            echo "  http://dc1.seabryd.local:8888   Unsloth Studio"
            read -rp "  Press Enter..." ;;
        15) if sudo systemctl is-active --quiet llm-coder || \
               sudo systemctl is-active --quiet llm-reasoner; then
                echo "  ⚠ Inference services are running."
                echo "  Unsloth Studio claims ALL GPUs and will disrupt active inference."
                read -rp "  Stop both services and continue? [y/N]: " CONFIRM
                [[ "$CONFIRM" == "y" ]] || continue
                sudo systemctl stop llm-coder llm-reasoner
                echo "  Services stopped."
            fi
            docker compose -f "$STACK_DIR/docker-compose.yml" up -d unsloth-studio
            echo "  Unsloth Studio started — http://dc1.seabryd.local:8888"
            read -rp "  Press Enter..." ;;
        16) docker compose -f "$STACK_DIR/docker-compose.yml" stop unsloth-studio
            echo "  Unsloth Studio stopped."; sleep 1 ;;
        17) download_model_prompt; read -rp "  Press Enter..." ;;
        18) echo ""; ls -lh "$HUB"/*.gguf 2>/dev/null || echo "  No models found"
            echo "  Total: $(du -sh "$HUB" | cut -f1)"
            read -rp "  Press Enter..." ;;
        19) run_benchmark; read -rp "  Press Enter..." ;;
        20) echo "  Which server? 1=coder(:8080) 2=reasoner(:8081)"
            read -rp "  Choice: " SRV
            [[ "$SRV" == "1" ]] && run_quality_tests 8080 "coder" \
                                 || run_quality_tests 8081 "reasoner"
            read -rp "  Press Enter..." ;;
        21) run_mcp_test; read -rp "  Press Enter..." ;;
        22) nvidia-smi -q; read -rp "  Press Enter..." ;;
        23) sudo systemctl restart litellm; echo "LiteLLM restarted."; sleep 2 ;;
        24) echo "  Rebuilding llama.cpp..."; sleep 1
            sudo cmake --build /models/llama-cpp/src/llama.cpp/build \
                --config Release -j"$(nproc)"
            echo "  Rebuild complete."; read -rp "  Press Enter..." ;;
        25) curl -s http://localhost:4000/metrics 2>/dev/null | head -50
            read -rp "  Press Enter..." ;;
        26) echo ""; df -h /models; echo ""
            du -sh "$HUB"/*.gguf 2>/dev/null | sort -k2
            echo "  Total hub: $(du -sh "$HUB" | cut -f1)"
            read -rp "  Press Enter..." ;;
        27) echo "  http://dc1.seabryd.local:3000/admin/users"
            read -rp "  Press Enter..." ;;
        28) echo ""
            printf "  %-25s %-8s %-10s %s\n" Service Port Auto-start Manager
            printf "  %-25s %-8s %-10s %s\n" LiteLLM           4000 yes systemctl
            printf "  %-25s %-8s %-10s %s\n" llama.cpp-coder   8080 no  llm-menu
            printf "  %-25s %-8s %-10s %s\n" llama.cpp-reasoner 8081 no  llm-menu
            printf "  %-25s %-8s %-10s %s\n" Open-WebUI        3000 yes Docker
            printf "  %-25s %-8s %-10s %s\n" Unsloth-Studio    8888 no  llm-menu
            echo ""; read -rp "  Press Enter..." ;;
        29) echo ""
            printf "  %-20s %-22s %s\n" Slot "nvidia-smi GPUs" Purpose
            printf "  %-20s %-22s %s\n" "Coder server"     "GPU 1, GPU 2 (PCIE)" "Qwen3-Coder-Next"
            printf "  %-20s %-22s %s\n" "Reasoner server"  "GPU 3, GPU 4 (SXM2)" "Reasoning model"
            printf "  %-20s %-22s %s\n" "Excluded"         "GPU 0 (GTX 1080)"    "Display only"
            echo ""; read -rp "  Press Enter..." ;;
        30) echo ""; cat "$LITELLM_CONFIG"; read -rp "  Press Enter..." ;;
        31) echo ""
            echo "  /models/"
            echo "    huggingface/hub/                ← GGUF model files"
            echo "    llama-cpp/src/                  ← source + build"
            echo "    llama-cpp/current-coder.gguf    ← active coder symlink"
            echo "    llama-cpp/current-reasoner.gguf ← active reasoner symlink"
            echo "    backups/                        ← config backups"
            echo "    swapfile                        ← 64GB swap"
            echo "  /home/charles/litellm_config.yaml"
            echo "  /home/charles/projects/llm-stack/.env"
            echo "  /home/charles/projects/llm-stack/docker-compose.yml"
            echo "  /usr/local/bin/llm-menu"
            echo "  /etc/systemd/system/llm-coder.service"
            echo "  /etc/systemd/system/llm-reasoner.service"
            echo ""; read -rp "  Press Enter..." ;;
        0)  echo ""; exit 0 ;;
        *)  echo "  Invalid choice" ;;
    esac
done
MENUEOF

chmod +x /usr/local/bin/llm-menu
pass "llm-menu installed at /usr/local/bin/llm-menu"

bash -n /usr/local/bin/llm-menu \
    && pass "llm-menu syntax check OK" \
    || fail "llm-menu has syntax errors"

echo "  Run 'llm-menu' from any terminal."
echo ""; echo "========================================"
echo "  llm-menu installed"
echo "========================================"; echo ""
