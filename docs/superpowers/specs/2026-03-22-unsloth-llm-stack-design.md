# SeaBryd Private LLM Stack — Design Specification
**Date:** 2026-03-22
**Status:** Approved — Rev 2 (post spec-review)
**Author:** Charles (SeaBryd) + Claude Code

---

## Revision Notes (Rev 2)

Addresses 4 blocking, 6 important, and 7 minor issues identified in spec review:
- B-1: Clarified CUDA_VISIBLE_DEVICES scope (bashrc vs. systemd)
- B-2: Corrected gpt-oss-120b VRAM accounting with source citations
- B-3: Added llm-menu config rewrite skeleton for model switching
- B-4: Fixed reasoner service default ctx-size to 96K
- I-1: Added Unsloth Studio GPU conflict guard
- I-2: Moved master key to .env file
- I-3: Added port 4000 to UFW and port conflict checks
- I-4: Added CPU offload flag selection logic to model switch
- I-5: Added explicit KV cache type flags
- I-6: Documented LiteLLM cold-start behaviour
- M-1: Flagged CPU model for field verification
- M-2: Fixed menu option cross-reference (MCP test = option 21)
- M-3: Removed deprecated docker-compose version key
- M-4: Fixed warm-up model name to canonical identifiers
- M-5: Added VRAM validation caveat for gpt-oss-120b
- M-6: Added set_verbose: false to LiteLLM config
- M-7: Noted CUDA 13.2 is installed on this machine; verify nvcc during build

---

## 1. Executive Summary

Replace the existing broken Ollama + vLLM-playground inference stack with a lean, reliable, V100-optimised private LLM server providing two simultaneously running models — a fast coding model and a deep reasoning model — accessible to all LAN clients through an OpenAI-compatible API, a visual web UI, and natively through Claude Code CLI's `/model` picker.

**Primary goal:** A fully private, local equivalent of Claude Code's agentic coding capabilities, running 100% on-premises with no cloud dependency.

---

## 2. Hardware Profile

| Component | Spec |
|---|---|
| Hostname | dc1.seabryd.local |
| OS | Ubuntu 24.04 |
| Motherboard | Gigabyte X399 Aorus Pro (TR4 socket) |
| CPU | AMD Ryzen Threadripper 2990WX (32 cores / 64 threads, Zen+ architecture) |
| RAM | 94GB usable (128GB installed) |
| GPUs | 4× NVIDIA Tesla V100 (1× PCIE 32GB + 3× SXM2 32GB) = 128GB VRAM |
| Display GPU | GTX 1080 8GB (nvidia-smi GPU 0 — excluded from all ML workloads) |
| Root SSD | XPG SPECTRIX S40G NVMe 938GB (nvme1n1) — OS drive |
| Model SSD | Samsung 990 EVO Plus 1TB NVMe 916GB (nvme0n1) — remounted as /models |
| Backup HDD | WDC 2TB (sda) — /home/charles/Backups, untouched |

**Key V100 constraints:**
- Compute Capability 7.0 (Volta) — no BF16 hardware support
- No FP8, no Marlin kernels, no NVFP4
- Flash attention supported via FP16 tensor cores
- llama.cpp must be compiled with `-DCMAKE_CUDA_ARCHITECTURES=70`

**GPU assignment:**

| Slot | nvidia-smi GPUs | CUDA scope | Purpose |
|---|---|---|---|
| Coder server | GPU 1, GPU 2 | `CUDA_VISIBLE_DEVICES=1,2` | Qwen3-Coder-Next |
| Reasoner server | GPU 3, GPU 4 | `CUDA_VISIBLE_DEVICES=3,4` | Reasoner model |
| Display | GPU 0 | Excluded from all CUDA | GTX 1080 / remote desktop |

> **Important (B-1):** `CUDA_VISIBLE_DEVICES=1,2,3,4` in `.bashrc` applies **only to interactive terminal sessions** (SSH, local terminal). Systemd services do NOT inherit `.bashrc` and are governed exclusively by the `Environment=` lines in their unit files. The two values (global `.bashrc` and per-service systemd `Environment=`) serve different scopes and do not conflict — but this distinction must be understood during debugging.

---

## 3. Architecture Overview

```
LAN Clients (laptops, desktops, workstations)
        │
        │  HTTP :4000  (OpenAI-compatible API)
        ▼
┌─────────────────────────────────────────┐
│            LiteLLM Proxy                │  systemd, always-on
│   local-coder     → :8080              │
│   local-reasoner  → :8081              │
└──────────────┬──────────────────────────┘
               │
        ┌──────┴───────┐
        ▼               ▼
┌──────────────┐  ┌──────────────┐
│ llama.cpp    │  │ llama.cpp    │  native binaries, systemd
│ coder :8080  │  │ reasoner     │  manual start
│ V100 #1,#2   │  │ :8081        │
│              │  │ V100 #3,#4   │
└──────────────┘  └──────────────┘
        │               │
        └───────┬────────┘
                │  OpenAI-compatible API
                ▼
┌───────────────────────────────┐
│     Open WebUI :3000          │  Docker, always-on
│   visual chat / test / monitor│
└───────────────────────────────┘

┌───────────────────────────────┐
│   Unsloth Studio :8888        │  Docker, manual start
│   model download / management │
└───────────────────────────────┘

┌───────────────────────────────┐
│     Portainer :9443           │  Docker, always-on (existing)
│   container management        │
└───────────────────────────────┘
```

**LiteLLM cold-start behaviour (I-6):** LiteLLM starts automatically at boot and advertises both model endpoints. When the llama.cpp services are stopped (manual-start, not yet running), LiteLLM returns an immediate 503 to clients with `num_retries: 0`. This is expected. The `/model` picker in Claude Code will show the aliases but requests will fail with a clear error until the services are manually started via `llm-menu`. This is intentional: fast failure is preferable to a hung 10-minute retry chain during a debugging session.

**Client access:**

| Client | How it connects | Model selection |
|---|---|---|
| Claude Code CLI | `claude-local` alias → LiteLLM :4000 | `/model` picker shows `local-coder [ModelName]` and `local-reasoner [ModelName]` |
| OpenCode CLI | Points to LiteLLM :4000 | Same aliases |
| Antigravity / other agents | Points to LiteLLM :4000 | Same aliases |
| Browser (visual) | `http://dc1.seabryd.local:3000` | Open WebUI |
| Model management | `http://dc1.seabryd.local:8888` | Unsloth Studio |
| Container health | `https://dc1.seabryd.local:9443` | Portainer |

---

## 4. Model Strategy

### 4.1 Coder Slot — Fixed

| Attribute | Value |
|---|---|
| Model | Qwen3-Coder-Next 80B |
| HuggingFace repo | `unsloth/Qwen3-Coder-Next-GGUF` |
| File | `Qwen3-Coder-Next-UD-IQ4_XS.gguf` |
| Size | 38.4 GB |
| Context | 256K native, configured at 128K |
| Architecture | MoE — 80B total, 3B active per token |
| License | Apache 2.0 |
| LiteLLM alias | `local-coder [Qwen3-Coder-Next-80B]` |
| Frontends | Explicitly listed as compatible: Claude Code, Cline, OpenCode |

### 4.2 Reasoner Slot — Fallback Order

Try each model in order. Keep all downloaded simultaneously (total ~225GB, well within 916GB).

| Priority | Model | File | Size | Notes |
|---|---|---|---|---|
| 1st | Nemotron-3-Super-120B | `NVIDIA-Nemotron-3-Super-120B-A12B-UD-IQ3_XXS.gguf` | 56.6 GB | Unproven on V100; highest SWE-bench score |
| 2nd | Mistral-Small-4-119B | `Mistral-Small-4-119B-2603-UD-IQ3_XXS.gguf` | ~42.9 GB | Brand new, Apache 2.0, has vision |
| 3rd | gpt-oss-120b | `gpt-oss-120b-F16.gguf` | 65.4 GB | CPU expert offload required; **VRAM validation required before declaring working** (see Section 7.3) |
| 4th | Nemotron-3-Nano-30B | `Nemotron-3-Nano-30B-A3B-UD-Q4_K_M.gguf` | ~22 GB | Safe harbour, always works |

### 4.3 Model Switching

Switching a loaded model is a 7-step atomic operation performed entirely by `llm-menu`. The user selects a model from the library list — the menu handles everything.

**Step sequence:**

```
1. Stop llama.cpp service
   → VERIFY: service stopped

2. Update GGUF symlink
   e.g. /models/llama-cpp/current-reasoner.gguf → Mistral-Small-4-119B.gguf
   → VERIFY: readlink shows correct target

3. Determine launch profile for new model
   → if model filename contains "gpt-oss": use CPU-offload profile
   → else: use standard profile
   (see Section 7.2 for profile definitions)

4. Rewrite /etc/systemd/system/llm-reasoner.service ExecStart line
   using the correct profile flags for the new model
   → VERIFY: systemctl cat llm-reasoner shows new ExecStart

5. Update LiteLLM config model_name field
   Template (only model_name changes — all other fields stay identical):
   ┌─────────────────────────────────────────────────────┐
   │ - model_name: "local-reasoner [NEW-MODEL-NAME]"     │
   │   litellm_params:                                   │
   │     model: openai/local-reasoner                   │
   │     api_base: http://127.0.0.1:8081/v1             │
   │     api_key: "none"                                 │
   │     extra_body:                                     │
   │       cache_prompt: true                            │
   │     system_prompt: |                                │
   │       [unchanged system prompt text]                │
   └─────────────────────────────────────────────────────┘
   → VERIFY: grep model_name /home/charles/litellm_config.yaml
             shows new name

6. systemctl daemon-reload && systemctl restart llm-reasoner
   → VERIFY: service running, model loaded (check /health endpoint)

7. systemctl restart litellm
   → VERIFY: curl /v1/models shows updated model_name in response
```

Claude Code's `/model` picker reflects the updated name after step 7. No manual user action required.

### 4.4 Model Library

All models stored in `/models/huggingface/hub/`. The `llm-menu` model switcher reads this directory and presents available models as a numbered list. Adding a new model = download it = it appears in the list automatically.

---

## 5. Storage Layout

**Drive:** nvme0n1 (Samsung 990 EVO Plus 1TB) — remounted from `/home/charles/CompanyFiles` to `/models`

```
/models/                              916 GB total
├── huggingface/
│   ├── hub/                          model GGUF files (~225 GB for full library)
│   │   ├── Qwen3-Coder-Next-UD-IQ4_XS.gguf                  (38.4 GB)
│   │   ├── Nemotron-3-Super-120B-UD-IQ3_XXS.gguf             (56.6 GB)
│   │   ├── Mistral-Small-4-119B-UD-IQ3_XXS.gguf              (~42.9 GB)
│   │   ├── gpt-oss-120b-F16.gguf                             (65.4 GB)
│   │   └── Nemotron-3-Nano-30B-UD-Q4_K_M.gguf                (~22 GB)
│   └── token                         HF token (chmod 600)
├── llama-cpp/
│   ├── src/llama.cpp/                git source + build/
│   │   └── build/bin/
│   │       ├── llama-server
│   │       ├── llama-cli
│   │       └── llama-bench
│   ├── current-coder.gguf            symlink → active coder model
│   └── current-reasoner.gguf        symlink → active reasoner model
├── backups/                          config backups with datestamps
└── swapfile                          64 GB swap file
```

**Swap:** 64GB swap file on `/models` NVMe. Provides safety buffer for:
- gpt-oss-120b MoE CPU offloading (~55GB in RAM)
- 128K KV cache under multi-user load
- OS overhead during peak concurrent requests

**`.env` file for secrets** — `/home/charles/projects/llm-stack/.env` (chmod 600, git-ignored):
```bash
LITELLM_MASTER_KEY=llmpass
HF_TOKEN_PATH=/models/huggingface/token
```

**Environment variables updated in `/home/charles/.bashrc`:**
```bash
# CUDA — corrected to actual installed path (verify with: dpkg -L cuda-compiler-XX-X)
export PATH=/usr/local/cuda/bin:$PATH
export LD_LIBRARY_PATH=/usr/local/cuda/lib64:$LD_LIBRARY_PATH

# GPU assignment — GTX 1080 excluded — applies to INTERACTIVE SESSIONS ONLY
# Systemd services use their own Environment= directives, not this value
export CUDA_VISIBLE_DEVICES=1,2,3,4

# Model storage
export HF_HOME=/models/huggingface
export MODELSCOPE_CACHE=/models/huggingface

# LLM shortcut (existing — unchanged)
alias claude-local='ANTHROPIC_BASE_URL="http://localhost:4000" ANTHROPIC_API_KEY="llmpass" claude'

# Menu shortcut (replaces llm-status)
alias llm-menu='/usr/local/bin/llm-menu'
```

---

## 6. Services and Ports Reference

| Service | Type | Port | Auto-start | Managed by |
|---|---|---|---|---|
| LiteLLM proxy | systemd | 4000 | Yes | systemctl |
| llama.cpp coder | systemd | 8080 | No — manual | llm-menu / systemctl |
| llama.cpp reasoner | systemd | 8081 | No — manual | llm-menu / systemctl |
| Open WebUI | Docker | 3000 | Yes | Docker / Portainer |
| Unsloth Studio | Docker | 8888 | No — manual | llm-menu / Portainer |
| Portainer | Docker | 9443 | Yes (existing) | Docker |

---

## 7. llama.cpp Build Configuration

### 7.1 CUDA Version Note

The machine has CUDA toolkit packages labelled `13-2` (e.g. `cuda-compiler-13-2`) and `nvidia-smi` reports driver support for CUDA 13.0. This appears to be a pre-release or early-access CUDA 13.x build. During the build, run `nvcc --version` to confirm the exact installed version. The cmake flag `DCMAKE_CUDA_ARCHITECTURES=70` is correct regardless of CUDA version as it targets the V100 (SM 7.0) architecture.

### 7.2 Compile Flags

```bash
cmake /models/llama-cpp/src/llama.cpp \
  -B /models/llama-cpp/src/llama.cpp/build \
  -DGGML_CUDA=ON \
  -DCMAKE_CUDA_ARCHITECTURES=70 \
  -DBUILD_SHARED_LIBS=OFF \
  -DLLAMA_CURL=ON \
  -DCMAKE_BUILD_TYPE=Release

cmake --build /models/llama-cpp/src/llama.cpp/build \
  --config Release -j$(nproc)
```

| Flag | Purpose |
|---|---|
| `DGGML_CUDA=ON` | Enable CUDA GPU acceleration |
| `DCMAKE_CUDA_ARCHITECTURES=70` | Target V100 (Volta SM 7.0) specifically |
| `DBUILD_SHARED_LIBS=OFF` | Static binary, no runtime library path issues |
| `DLLAMA_CURL=ON` | Enable direct HuggingFace model download capability |

### 7.3 Launch Profiles

Three named profiles are used by `llm-menu` when switching models. The correct profile is selected automatically based on model filename (see Section 4.3, step 3).

**Profile A — Standard (Nemotron, Mistral, Nemotron-Nano):**
```bash
CUDA_VISIBLE_DEVICES=3,4 llama-server \
  --model /models/llama-cpp/current-reasoner.gguf \
  --host 0.0.0.0 --port 8081 \
  --ctx-size 98304 \
  --n-gpu-layers 999 \
  --n-predict -1 \
  --threads 8 \
  --parallel 4 \
  --cache-type-k f16 --cache-type-v f16 \
  --jinja \
  -fa \
  --log-prefix
```

**Profile B — CPU Expert Offload (gpt-oss-120b only):**
```bash
CUDA_VISIBLE_DEVICES=3,4 llama-server \
  --model /models/llama-cpp/current-reasoner.gguf \
  --host 0.0.0.0 --port 8081 \
  --ctx-size 98304 \
  --n-gpu-layers 999 \
  -ot ".ffn_.*_exps.=CPU" \
  --n-predict -1 \
  --threads 16 \
  --parallel 2 \
  --cache-type-k f16 --cache-type-v f16 \
  --jinja \
  -fa \
  --log-prefix
```

**Profile C — Coder (fixed, Qwen3-Coder-Next only):**
```bash
CUDA_VISIBLE_DEVICES=1,2 llama-server \
  --model /models/llama-cpp/current-coder.gguf \
  --host 0.0.0.0 --port 8080 \
  --ctx-size 131072 \
  --n-gpu-layers 999 \
  --n-predict -1 \
  --threads 8 \
  --parallel 8 \
  --cache-type-k f16 --cache-type-v f16 \
  --jinja \
  -fa \
  --log-prefix
```

| Flag | Purpose |
|---|---|
| `--jinja` | Use model's native Jinja2 chat template — critical for MCP tool call formatting |
| `-fa` | Flash attention via V100 FP16 tensor cores |
| `--cache-type-k f16 --cache-type-v f16` | Explicit F16 KV cache — required for correctness with `-fa`; makes VRAM calculations unambiguous |
| `--parallel 8/4/2` | Concurrent request slots — sized for multi-user LAN |
| `-ot ".ffn_.*_exps.=CPU"` | gpt-oss-120b only — offloads MoE expert layers to CPU RAM |
| `--host 0.0.0.0` | Binds to all interfaces for LAN access |
| `--ctx-size 98304` | 96K default on reasoner — fits within VRAM for Nemotron-3-Super (see VRAM table) |
| `--ctx-size 131072` | 128K on coder — fits with headroom |

### 7.4 KV Cache Sizing

**KV cache is F16 in all configurations** (`--cache-type-k f16 --cache-type-v f16`). This is the safe default with `-fa` and makes calculations unambiguous.

**Coder on 2×V100 (64GB VRAM):**

| Component | VRAM |
|---|---|
| Weights (UD-IQ4_XS) | 38.4 GB |
| KV cache @ 128K, 8 slots, F16 | ~12–16 GB |
| CUDA overhead | ~1 GB |
| **Total** | **~52–55 GB ✅ (9–12 GB headroom)** |

**Reasoner — Nemotron-3-Super on 2×V100 (64GB VRAM):**

| Component | VRAM |
|---|---|
| Weights (UD-IQ3_XXS) | 56.6 GB |
| KV cache @ 96K, 4 slots, F16 | ~5–6 GB |
| CUDA overhead | ~1 GB |
| **Total** | **~63–64 GB ✅ (tight but fits at 96K)** |

> Default context is **96K** for reasoner. If headroom is confirmed after loading, context can be increased to 128K by reducing `--parallel` to 2 and updating the service.

**Reasoner — gpt-oss-120b (CPU expert offload):**

> **VRAM validation required.** The VRAM estimates below are based on Unsloth's published documentation for gpt-oss-120b, which states the model was trained with native MXFP4 quantisation for MoE expert layers. This means expert weights are already in a highly compressed format; the non-expert GPU-resident layers (attention, routing, embeddings) are substantially smaller than a standard 120B dense model. The figures below must be verified by actually loading the model and running `nvidia-smi` — do not assume correctness.

| Component | Location | Estimated Size | Source |
|---|---|---|---|
| Non-MoE layers (attention, routing, embeddings) | GPU VRAM | ~12–20 GB | Unsloth gpt-oss-120b documentation |
| KV cache @ 96K, 2 slots, F16 | GPU VRAM | ~4–6 GB | Calculated |
| MoE expert weights | System RAM | ~50–55 GB | Unsloth gpt-oss-120b documentation |
| **GPU total** | | **~18–26 GB ✅ (if estimates are correct)** | |
| **RAM total** | | **~55 GB of 94 GB usable** | |

If actual VRAM load exceeds 64GB on the 2 reasoner V100s, reduce `--ctx-size` to 65536 (64K) or reduce `--parallel` to 1 as first mitigations.

### 7.5 Warm-up Strategy

Both systemd services fire a silent warm-up request 30 seconds after start, triggering CUDA kernel compilation before any real user connects:

```ini
ExecStartPost=/bin/bash -c 'sleep 30 && \
  curl -s -X POST http://localhost:8080/v1/chat/completions \
  -H "Content-Type: application/json" \
  -d "{\"model\":\"local-coder\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" \
  > /dev/null 2>&1 || true'
```

(Replace `local-coder` with `local-reasoner` in the reasoner service file.)

### 7.6 Systemd Service Files

**`/etc/systemd/system/llm-coder.service`**
```ini
[Unit]
Description=LLM Coder Server
After=network.target
Wants=network.target

[Service]
Type=simple
User=charles
Environment="CUDA_VISIBLE_DEVICES=1,2"
Environment="HF_HOME=/models/huggingface"
ExecStart=/models/llama-cpp/src/llama.cpp/build/bin/llama-server \
  --model /models/llama-cpp/current-coder.gguf \
  --host 0.0.0.0 --port 8080 \
  --ctx-size 131072 --n-gpu-layers 999 \
  --n-predict -1 --threads 8 --parallel 8 \
  --cache-type-k f16 --cache-type-v f16 \
  --jinja -fa --log-prefix
ExecStartPost=/bin/bash -c 'sleep 30 && curl -s -X POST http://localhost:8080/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"local-coder\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" > /dev/null 2>&1 || true'
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
```

**`/etc/systemd/system/llm-reasoner.service`** (initial — Profile A, updated by llm-menu on model switch)
```ini
[Unit]
Description=LLM Reasoner Server
After=network.target
Wants=network.target

[Service]
Type=simple
User=charles
Environment="CUDA_VISIBLE_DEVICES=3,4"
Environment="HF_HOME=/models/huggingface"
ExecStart=/models/llama-cpp/src/llama.cpp/build/bin/llama-server \
  --model /models/llama-cpp/current-reasoner.gguf \
  --host 0.0.0.0 --port 8081 \
  --ctx-size 98304 --n-gpu-layers 999 \
  --n-predict -1 --threads 8 --parallel 4 \
  --cache-type-k f16 --cache-type-v f16 \
  --jinja -fa --log-prefix
ExecStartPost=/bin/bash -c 'sleep 30 && curl -s -X POST http://localhost:8081/v1/chat/completions -H "Content-Type: application/json" -d "{\"model\":\"local-reasoner\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}],\"max_tokens\":5}" > /dev/null 2>&1 || true'
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
```

### 7.7 Log Rotation

```ini
# /etc/systemd/journald.conf.d/llm-logs.conf
[Journal]
SystemMaxUse=2G
SystemKeepFree=10G
MaxRetentionSec=7day
```

---

## 8. LiteLLM Configuration

**File:** `/home/charles/litellm_config.yaml`
**Secrets:** Loaded from `/home/charles/projects/llm-stack/.env` — not hardcoded.

```yaml
general_settings:
  master_key: "os.environ/LITELLM_MASTER_KEY"

litellm_settings:
  drop_params: true
  request_timeout: 600
  num_retries: 0
  modify_params: true
  convert_input_to_openai_tool_format: true
  set_verbose: false

  # Multi-user rate limiting
  max_parallel_requests: 16
  rpm_limit: 120
  tpm_limit: 500000

  # Prometheus metrics at :4000/metrics
  success_callback: ["prometheus"]
  failure_callback: ["prometheus"]

router_settings:
  routing_strategy: least-busy

model_list:

  - model_name: "local-coder [Qwen3-Coder-Next-80B]"
    litellm_params:
      model: openai/local-coder
      api_base: http://127.0.0.1:8080/v1
      api_key: "none"
      extra_body:
        cache_prompt: true
      system_prompt: |
        You are an expert software engineer and coding assistant.
        You think step by step, use tools precisely, and produce
        clean, well-structured code. When using tools, always
        verify results before proceeding.

  - model_name: "local-reasoner [Nemotron-3-Super-120B]"
    litellm_params:
      model: openai/local-reasoner
      api_base: http://127.0.0.1:8081/v1
      api_key: "none"
      extra_body:
        cache_prompt: true
      system_prompt: |
        You are an expert reasoning assistant. Think deeply and
        step by step. Break complex problems into clear logical
        steps. Verify your reasoning before giving a final answer.
```

The `model_name` field (in quotes) is exactly what appears in Claude Code's `/model` picker. When switching models, only this field and the corresponding symlink + service flags change.

**LiteLLM systemd service update:** The existing `litellm.service` unit file must be updated to load the `.env` file:
```ini
[Service]
EnvironmentFile=/home/charles/projects/llm-stack/.env
ExecStart=...existing launch command...
```

---

## 9. MCP Server and Skills Support

### 9.1 Tool Calling Chain

```
Claude Code CLI + MCP servers (jCodeMunch, GitNexus, Context7...)
    ↓  Anthropic API format (tool_use / tool_result)
LiteLLM  (convert_input_to_openai_tool_format: true)
    ↓  OpenAI API format (function / tool_calls)
llama-server  (--jinja flag uses model's native Jinja2 chat template)
    ↓  correct tool call formatting per model spec
Local model
```

### 9.2 Critical Configuration for MCP

- `--jinja` flag on llama-server: uses the model's built-in Jinja2 template for correct tool call / tool result formatting
- `convert_input_to_openai_tool_format: true` in LiteLLM: translates Anthropic-format tool schemas to OpenAI format
- `drop_params: true` in LiteLLM: drops unsupported parameters silently rather than erroring

### 9.3 MCP Verification Test (llm-menu option 21)

After every model load, run the full MCP chain test:
1. Basic tool call: send a function schema, verify structured `tool_call` JSON response
2. Tool result handling: send a tool result, verify model incorporates it correctly
3. jCodeMunch round-trip: query a known file via Claude Code, verify model uses result
4. Skills test: run `/brainstorm` from Claude Code, verify structured prompt execution

### 9.4 Skills Compatibility

Skills (brainstorm, write-plans, code-review, etc.) rely on strong instruction following. All selected models support this. Monitor these specific skills as early indicators of model quality:
- `/brainstorm` — structured multi-turn reasoning
- `/commit` — tool use + file reading
- Code review skill — long context + structured JSON output

---

## 10. Docker Services

**File:** `/home/charles/projects/llm-stack/docker-compose.yml`

```yaml
services:

  open-webui:
    image: ghcr.io/open-webui/open-webui:main
    container_name: open-webui
    ports:
      - "3000:8080"
    environment:
      - OPENAI_API_BASE_URL=http://host-gateway:4000/v1
      - OPENAI_API_KEY=${LITELLM_MASTER_KEY}
    env_file:
      - .env
    volumes:
      - open-webui-data:/app/backend/data
    extra_hosts:
      - "host-gateway:host-gateway"
    restart: unless-stopped
    environment:
      - WEBUI_NAME=SeaBryd LLM
      - ENABLE_SIGNUP=false
      - DEFAULT_USER_ROLE=user
      - WEBUI_AUTH=true

  unsloth-studio:
    image: unslothai/studio:latest
    container_name: unsloth-studio
    ports:
      - "8888:8888"
    volumes:
      - /models/huggingface:/root/.cache/huggingface
    environment:
      - HF_HOME=/root/.cache/huggingface
    deploy:
      resources:
        reservations:
          devices:
            - driver: nvidia
              count: all
              capabilities: [gpu]
    restart: "no"

volumes:
  open-webui-data:
```

> **Unsloth Studio GPU conflict (I-1):** Unsloth Studio claims ALL GPUs (`count: all`) when started. Starting it while llama.cpp inference services are running will interrupt active inference. `llm-menu` option 15 includes a guard that checks whether the coder or reasoner services are active and warns before starting Unsloth Studio. The user must stop both inference services first.

**Multi-user Open WebUI setup:** Admin creates accounts manually for each LAN user via the admin panel at `http://dc1.seabryd.local:3000`. Self-registration is disabled (`ENABLE_SIGNUP=false`).

---

## 11. llm-menu Specification

**Location:** `/usr/local/bin/llm-menu`
**Access:** Type `llm-menu` from any terminal (SSH or local). Also accessible as option 3 from the SSH login menu.

### 11.1 Menu Layout

```
========================================
  SeaBryd LLM Management
  dc1.seabryd.local
========================================

  STATUS (live — 1s timeout, never blocks)
  ------------------------------------------
  Coder  (local-coder):     running  → Qwen3-Coder-Next-80B
  Reason (local-reasoner):  stopped
  LiteLLM:                  running
  Open WebUI:               running
  Unsloth Studio:           stopped

  MODELS
  -------
  1)  Start coder server
  2)  Stop coder server
  3)  Start reasoner server
  4)  Stop reasoner server
  5)  Start both servers
  6)  Stop both servers
  7)  Switch coder model    (choose from library)
  8)  Switch reasoner model (choose from library)

  MONITOR
  -------
  9)  Live GPU monitor (nvitop)
  10) Coder server logs (live tail)
  11) Reasoner server logs (live tail)
  12) LiteLLM logs (live tail)
  13) Show active connections to LiteLLM

  BROWSER LINKS
  ---------------
  14) Show all web UI URLs

  MODELS & DOWNLOADS
  -------------------
  15) Start Unsloth Studio  ⚠ stops inference services first
  16) Stop Unsloth Studio
  17) Download model from HuggingFace
  18) List downloaded models + sizes

  BENCHMARKS & TESTING
  ----------------------
  19) Benchmark loaded models (tok/s via llama-bench)
  20) Run quality test suite
  21) Run MCP connectivity test
  22) Check GPU health + temps + power (nvidia-smi full)

  MAINTENANCE
  -----------
  23) Restart LiteLLM
  24) Rebuild llama.cpp (after update)
  25) Show LiteLLM request statistics (:4000/metrics)
  26) Show disk usage (/models)
  27) Open WebUI user management (URL)

  REFERENCE
  ----------
  28) Services & ports quick reference
  29) GPU assignment reference
  30) Model aliases & LiteLLM config
  31) File & directory layout

  0)  Exit
```

### 11.2 Status Line Implementation

Status lines query live endpoints with 1-second timeouts. Menu never hangs if services are down — SSH emergency access always works.

```bash
coder_status=$(curl -sf --max-time 1 http://localhost:8080/health \
  > /dev/null && echo "running" || echo "stopped")
coder_model=$(curl -sf --max-time 1 http://localhost:8080/v1/models \
  | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print(d['data'][0]['id'])
except:
    print('unknown')" 2>/dev/null)
```

### 11.3 Model Switch Flow (options 7 and 8)

```
Switch Reasoner Model
Currently loaded: Nemotron-3-Super-120B

Available on disk (/models/huggingface/hub/):
  1) Nemotron-3-Super-120B    [56.6 GB]  ← active
  2) Mistral-Small-4-119B     [42.9 GB]
  3) gpt-oss-120b              [65.4 GB]
  4) Nemotron-3-Nano-30B      [22.0 GB]
  5) Download a new model

  0) Cancel
```

On selection: atomic 7-step switch with PASS/FAIL at each step (see Section 4.3).

### 11.4 Unsloth Studio Guard (option 15)

```bash
# Before starting Unsloth Studio
if systemctl is-active --quiet llm-coder || \
   systemctl is-active --quiet llm-reasoner; then
  echo "⚠  Inference services are running."
  echo "   Unsloth Studio claims ALL GPUs and will disrupt active inference."
  echo "   Stop both services first (option 6), then retry."
  read -p "Stop both services and continue? [y/N]: " confirm
  [[ "$confirm" == "y" ]] || return
  systemctl stop llm-coder llm-reasoner
fi
docker compose -f /home/charles/projects/llm-stack/docker-compose.yml \
  up -d unsloth-studio
```

---

## 12. SSH Login Menu Integration

**File:** `/etc/profile.d/99-ssh-rescue.sh` (updated — adds LLM status + option 3)

```bash
echo ""
echo "========================================="
echo "  dc1.seabryd.local — SSH Admin Menu"
echo "========================================="
echo ""
printf "  %-22s" "RDP:";      systemctl is-active xrdp 2>/dev/null
printf "  %-22s" "SSH:";      systemctl is-active ssh 2>/dev/null
printf "  %-22s" "GTX-1080:"; nvidia-smi -i 0 --query-gpu=memory.used \
                                --format=csv,noheader,nounits 2>/dev/null \
                                && true || echo "error"
printf "  %-22s" "Coder:";    curl -sf --max-time 1 \
                                http://localhost:8080/health \
                                > /dev/null && echo "running" || echo "stopped"
printf "  %-22s" "Reasoner:"; curl -sf --max-time 1 \
                                http://localhost:8081/health \
                                > /dev/null && echo "running" || echo "stopped"
echo ""
echo "  1) Run rescue script"
echo "  2) Command line        ← emergency backdoor, always works"
echo "  3) LLM Management Menu"
echo ""
read -t 10 -p "Choice [2]: " choice

case "${choice:-2}" in
    1) sudo bash /home/charles/projects/RDP-Fix/rescue.sh ;;
    2|"") echo "" ;;
    3) /usr/local/bin/llm-menu ;;
esac
```

Option 2 is the default. 10-second timeout unchanged. All LLM checks use 1-second curl timeouts — SSH never blocks.

---

## 13. Cleanup — What Gets Removed

Everything verified as gone before moving on.

| Item | Action | Verify command | Expected result |
|---|---|---|---|
| Ollama service | `systemctl stop && disable` | `systemctl is-active ollama` | inactive |
| Ollama binary | `rm /usr/local/bin/ollama` | `which ollama` | not found |
| vllm-playground service | `systemctl stop && disable` | `systemctl is-active vllm-playground` | inactive |
| vllm-playground container | `podman rm` | `podman ps -a` | not listed |
| Old LiteLLM config | Replace with new | `grep -i ollama litellm_config.yaml` | no matches |
| `llm-status` alias | Remove from .bashrc | `grep llm-status ~/.bashrc` | no match |
| Old model cache | `rm -rf /models/huggingface/hub/*` | `du -sh /models/huggingface/hub` | ~0 |

**The 682GB purge requires explicit confirmation.** The build script will print a full listing of what will be deleted and prompt: `Type YES to permanently delete these files:` before running the rm command.

---

## 14. Section 0 — Prerequisites Checklist

Must all pass before build begins. All diagnostics and fixes are executed via numbered scripts in `/home/charles/projects/unsloth/scripts/`.

| # | Check | Pass Condition |
|---|---|---|
| 0.1 | All 4 V100s visible to CUDA | `CUDA_VISIBLE_DEVICES=1,2,3,4 python3 -c "import torch; print(torch.cuda.device_count())"` → 4, all V100s |
| 0.2 | nvcc available | `nvcc --version` → shows CUDA version (confirm it matches installed toolkit) |
| 0.3 | `/usr/local/cuda` symlink exists | `ls /usr/local/cuda/bin/nvcc` → file exists |
| 0.4 | No port conflicts | `ss -tlnp \| grep -E ":3000\|:4000\|:8080\|:8081\|:8888"` → only :4000 (LiteLLM) |
| 0.5 | Build tools installed | `cmake --version && gcc --version` → both ≥ required minimums |
| 0.6 | UFW rules for all service ports | `ufw status` → rules present for 3000, 4000, 8080, 8081, 8888 |
| 0.7 | nvme0n1 remounted as /models | `df -h /models` → shows nvme0n1, ~916GB |
| 0.8 | 64GB swapfile active | `free -h` → ~66GB swap shown |
| 0.9 | HF token stored securely | `huggingface-cli whoami` → your HF username |
| 0.10 | nvitop installed | `nvitop --version` → version number |
| 0.11 | NUMA topology reviewed | `numactl --hardware` → output reviewed, NUMA nodes noted |
| 0.12 | CPU and NUMA topology confirmed | `lscpu | grep "Model name"` → Threadripper 2990WX; `numactl --hardware` → 4 NUMA nodes noted |
| 0.13 | `.env` file created | `cat /home/charles/projects/llm-stack/.env` → LITELLM_MASTER_KEY present |
| 0.14 | `.env` in `.gitignore` | `cat /home/charles/projects/llm-stack/.gitignore` → `.env` listed |

---

## 15. Script Execution Policy

**All multi-step operations are executed via scripts, never by copy-pasting commands.**

- Every build plan step involving more than one command is written as a numbered bash script
- Scripts live at `/home/charles/projects/unsloth/scripts/`
- Naming: `step-00-prerequisites.sh`, `step-01-cleanup.sh`, `step-02-storage.sh`, etc.
- Each script: `set -e` (fail on first error), progress echo statements, PASS ✓ / FAIL ✗ after each verification
- User runs a single command: `sudo bash /home/charles/projects/unsloth/scripts/step-XX-name.sh`
- Scripts are idempotent where possible — safe to re-run if interrupted

---

## 16. Benchmarking and Monitoring Tools

| Tool | Purpose | Access |
|---|---|---|
| `nvitop` | Live GPU monitor (utilisation, VRAM, temp, power) | llm-menu option 9 |
| `llama-bench` | Token throughput benchmark | llm-menu option 19 |
| LiteLLM Prometheus metrics | Request counts, latency, errors | `http://dc1.seabryd.local:4000/metrics` |
| llama.cpp `/health` | Service liveness (used by menu status) | `http://dc1.seabryd.local:8080/health` |
| llama.cpp `/metrics` | Per-model Prometheus metrics | `http://dc1.seabryd.local:8080/metrics` |
| Quality test suite | 5-prompt standardised evaluation | llm-menu option 20 |
| MCP connectivity test | Full tool-call chain verification | llm-menu option 21 |

### Quality Test Suite (option 20)

| Test | Prompt Summary | Pass Condition |
|---|---|---|
| 1. Basic coding | Python context manager with error handling | Valid, runnable Python returned |
| 2. Tool calling | Function schema sent, tool_call expected | Returns structured `tool_call` JSON |
| 3. Long context | 500-line file sent, question about line 347 | Correctly identifies that function |
| 4. Multi-step reasoning | FastAPI 200 but no DB writes — diagnose | Logical, ordered diagnostic steps |
| 5. MCP round-trip | jCodeMunch query via Claude Code | MCP result in context, model uses it |

---

## 17. Open Questions / Future Work

| Item | Notes |
|---|---|
| NUMA optimisation | **High priority for gpt-oss-120b.** The Threadripper 2990WX is a quad-die CPU where only 2 of 4 dies have direct memory controller access. The other 2 dies must route memory requests through the direct dies — significantly reducing effective bandwidth. For MoE expert fetching from RAM, bind to NUMA nodes 0 and 2 (the direct-access dies): `numactl --cpunodebind=0,2 --membind=0,2 llama-server ...`. Run `numactl --hardware` to confirm node layout before tuning. |
| gpt-oss-120b VRAM validation | Must be confirmed by loading and running `nvidia-smi` — cannot be assumed from documentation alone |
| Grafana dashboard | LiteLLM + llama.cpp Prometheus metrics can feed a Grafana container for historical monitoring |
| Model update workflow | New model version → download → switch via menu → test → done |
| Additional models | ~691GB free on /models supports ~10 more large GGUF models |
| CoolerControl | Monitor thermal performance under sustained 4×V100 inference load |
| Mistral-Small-4 vision | Test image analysis capability after model is confirmed working for text |

---

*Specification Rev 2 — 2026-03-22. All blocking and important review issues resolved. Approved for implementation planning.*
