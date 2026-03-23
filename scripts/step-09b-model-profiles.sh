#!/bin/bash
# step-09b-model-profiles.sh — Patch llm-menu with per-model launch profiles
# for Mistral-Small-4 (MoE), Nemotron-3-Nano (small MoE), and fix model listing.
set -e
GREEN='\033[0;32m'; RED='\033[0;31m'; YELLOW='\033[1;33m'; NC='\033[0m'
pass() { echo -e "  ${GREEN}✓ PASS${NC}  $1"; }
fail() { echo -e "  ${RED}✗ FAIL${NC}  $1"; exit 1; }
info() { echo -e "  ${YELLOW}→${NC}      $1"; }

echo ""; echo "========================================"
echo "  Step 09b — Patch llm-menu Model Profiles"
echo "========================================"; echo ""

[[ $EUID -ne 0 ]] && fail "Run as root (sudo)"

MENU=/usr/local/bin/llm-menu
[[ -f "$MENU" ]] || fail "llm-menu not found at $MENU — run step-09 first"

# ── Backup ────────────────────────────────────────────────────────────────────
BACKUP="/models/backups/llm-menu.$(date +%Y%m%d-%H%M%S)"
mkdir -p /models/backups
cp "$MENU" "$BACKUP"
info "Backed up to $BACKUP"

# ── Patch using Python (handles multi-line replacement cleanly) ───────────────
info "Patching model profile detection..."

python3 << 'PYEOF'
import re, sys

with open('/usr/local/bin/llm-menu', 'r') as f:
    content = f.read()

# ── Patch 1: Replace profile detection block ─────────────────────────────────
OLD_PROFILE = r'''    if echo "\$NEW_FILE" \| grep -qi 'gpt-oss'; then
        CTX=98304; THREADS=16; PARALLEL=2
        EXECSTART_BLOCK="ExecStart=\$\{LLAMA_SERVER\} --model \$\{MODEL_PATH\} --host 0\.0\.0\.0 --port \$\{PORT\} --ctx-size \$\{CTX\} --n-gpu-layers 999 -ot \\\\\"\.ffn_\.\*_exps\.=CPU\\\\\" --n-predict -1 --threads \$\{THREADS\} --parallel \$\{PARALLEL\} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    elif \[\[ "\$ROLE" == "coder" \]\]; then
        CTX=131072; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=\$\{LLAMA_SERVER\} --model \$\{MODEL_PATH\} --host 0\.0\.0\.0 --port \$\{PORT\} --ctx-size \$\{CTX\} --n-gpu-layers 999 --n-predict -1 --threads \$\{THREADS\} --parallel \$\{PARALLEL\} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    else
        CTX=98304; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=\$\{LLAMA_SERVER\} --model \$\{MODEL_PATH\} --host 0\.0\.0\.0 --port \$\{PORT\} --ctx-size \$\{CTX\} --n-gpu-layers 999 --n-predict -1 --threads \$\{THREADS\} --parallel \$\{PARALLEL\} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    fi'''

NEW_PROFILE = '''    if echo "$NEW_FILE" | grep -qi 'gpt-oss'; then
        # gpt-oss-120b F16: dense MoE, experts offloaded to CPU
        CTX=98304; THREADS=16; PARALLEL=2
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 -ot \\".ffn_.*_exps.=CPU\\" --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    elif echo "$NEW_FILE" | grep -qi 'mistral'; then
        # Mistral-Small-4-119B MoE: expert layers to CPU, conservative context
        CTX=32768; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 -ot \\".ffn_.*_exps.=CPU\\" --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    elif echo "$NEW_FILE" | grep -qi 'nano'; then
        # Nemotron-3-Nano-30B MoE: small active params, high concurrency
        CTX=32768; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    elif [[ "$ROLE" == "coder" ]]; then
        # Default coder profile: large context, high parallel
        CTX=131072; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    else
        # Default reasoner profile
        CTX=98304; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    fi'''

# Find the profile block by looking for the exact literal text
OLD_LITERAL = """    if echo "$NEW_FILE" | grep -qi 'gpt-oss'; then
        CTX=98304; THREADS=16; PARALLEL=2
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 -ot \\".ffn_.*_exps.=CPU\\" --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    elif [[ "$ROLE" == "coder" ]]; then
        CTX=131072; THREADS=8; PARALLEL=8
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    else
        CTX=98304; THREADS=8; PARALLEL=4
        EXECSTART_BLOCK="ExecStart=${LLAMA_SERVER} --model ${MODEL_PATH} --host 0.0.0.0 --port ${PORT} --ctx-size ${CTX} --n-gpu-layers 999 --n-predict -1 --threads ${THREADS} --parallel ${PARALLEL} --cache-type-k f16 --cache-type-v f16 --jinja -fa --log-prefix"
    fi"""

if OLD_LITERAL not in content:
    print("ERROR: profile block not found — may already be patched or content differs")
    sys.exit(1)

content = content.replace(OLD_LITERAL, NEW_PROFILE, 1)
print("  profile block patched")

# ── Patch 2: Fix option 18 model listing (misses subdirectory shards) ─────────
OLD_LIST = '        18) echo ""; ls -lh "$HUB"/*.gguf 2>/dev/null || echo "  No models found"\n            echo "  Total: $(du -sh "$HUB" | cut -f1)"\n            read -rp "  Press Enter..." ;;'

NEW_LIST = '''        18) echo ""
            find "$HUB" -name '*.gguf' -type f | sort | while read -r f; do
                REL=$(realpath --relative-to="$HUB" "$f")
                SZ=$(du -sh "$f" | cut -f1)
                printf "  %-70s %s\\n" "$REL" "$SZ"
            done
            echo "  Total: $(du -sh "$HUB" | cut -f1)"
            read -rp "  Press Enter..." ;;'''

if OLD_LIST not in content:
    print("ERROR: option 18 list block not found — may already be patched")
    sys.exit(1)

content = content.replace(OLD_LIST, NEW_LIST, 1)
print("  option 18 model listing patched")

with open('/usr/local/bin/llm-menu', 'w') as f:
    f.write(content)

print("  done")
PYEOF

pass "Patches applied"

# ── Verify syntax ─────────────────────────────────────────────────────────────
bash -n "$MENU" && pass "llm-menu syntax check OK" || fail "llm-menu has syntax errors after patch"

echo ""
echo "  Model profiles now in llm-menu:"
echo "    gpt-oss          → MoE expert offload, ctx=98304, parallel=2"
echo "    mistral          → MoE expert offload, ctx=32768, parallel=4"
echo "    nano             → small MoE, ctx=32768, parallel=8"
echo "    coder (default)  → large ctx=131072, parallel=8"
echo "    reasoner (default) → ctx=98304, parallel=4"
echo ""
echo "  Use llm-menu → 7 (switch coder) or 8 (switch reasoner) to load any model."
echo ""
echo ""; echo "========================================"
echo "  Model profiles patched"
echo "========================================"; echo ""
