# V100 4×32GB LLM Deployment Guide
## SeaBryd Private Inference — March 2026

---

## Hardware Summary

| Component | Spec |
|-----------|------|
| GPUs | 4× NVIDIA Tesla V100 32GB (Volta, SM 7.0) |
| Total VRAM | 128GB |
| System RAM | 128GB |
| CPU | AMD EPYC 2950 |
| Runtime | vLLM inside Podman container |

**Key constraints:**
- V100 = Compute Capability 7.0 (Volta)
- No BF16 support — must use FP16 (`--dtype float16`)
- vLLM V1 engine requires CC 8.0+ — V100 falls back to V0 engine automatically
- No FP8, no NVFP4, no Marlin kernels (all require SM 7.5+)

---

## Part 1: Hardware & Software Compatibility (Read This First)

### CUDA Version
Use **CUDA 12.4** or **12.8**. Both work with V100. The 1Cat-vLLM fork (see below) validates against CUDA 12.8.

### Quantization Methods That Work on V100

| Method | V100 Support | Notes |
|--------|-------------|-------|
| **GPTQ (Int4/Int8)** | ✅ Works | Use default ExLlamaV2 kernel in vLLM. Best-supported option. |
| **AWQ (Int4)** | ⚠️ Requires patched vLLM | Upstream vLLM AWQ kernels need SM 7.5+. See 1Cat-vLLM fork below. |
| **bitsandbytes (NF4)** | ✅ Works | Slower than GPTQ, but no special build needed |
| **FP16 (no quant)** | ✅ Works | Highest quality, biggest VRAM cost |
| **FP8** | ❌ No | Requires SM 8.9+ (Ada/Hopper) |
| **NVFP4/MXFP4** | ❌ No | Requires SM 9.0+ (Hopper) |
| **Marlin kernels** | ❌ No | Requires SM 8.0+ (Ampere) |
| **EXL2** | ❌ No | Not supported in vLLM; ExLlamaV2 standalone only |

### ⭐ The 1Cat-vLLM Fork (Important for AWQ)

**Repo:** `github.com/1CatAI/1Cat-vLLM`

This is a community vLLM fork specifically for V100 that integrates TurboMind SM70 WMMA kernels to enable AWQ on Volta. It has been validated with **Qwen3.5-27B-AWQ** and **Qwen3.5-35B-A3B-AWQ** on 4×V100. If you want AWQ models, use this fork. Otherwise, stick with **GPTQ** on stock vLLM.

### Recommended Search Terms on Hugging Face

- `[model name] GPTQ-Int4` — e.g., `Qwen3-32B GPTQ-Int4`
- Quantizer authors: **Qwen** (official), **bartowski**, **TheBloke** (older models), **unsloth** (GGUF)
- For stock vLLM on V100: always search for **GPTQ** variants
- For 1Cat-vLLM fork: **AWQ** variants are also viable

### Essential vLLM Launch Flags for 4×V100

```bash
VLLM_USE_V1=0 vllm serve [model] \
  --dtype float16 \
  --tensor-parallel-size 4 \
  --enforce-eager \
  --gpu-memory-utilization 0.85 \
  --max-model-len [context_length] \
  --max-num-seqs 32 \
  --swap-space 4 \
  --trust-remote-code
```

**Key flags explained:**
- `VLLM_USE_V1=0` — Force V0 engine (V1 will auto-fallback anyway, but explicit is safer)
- `--dtype float16` — V100 doesn't support BF16
- `--tensor-parallel-size 4` — Shard across all 4 GPUs
- `--enforce-eager` — Disables CUDA graph capture, more stable on Volta
- `--gpu-memory-utilization 0.85` — Benchmarks show 0.85 outperforms 0.90/0.95 on V100
- `--swap-space 4` — Uses system RAM for KV cache overflow

---

## Part 2: Best Models for General Reasoning

### Top Pick: Qwen3-32B (GPTQ-Int4)

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `Qwen/Qwen3-32B-GPTQ-Int4` |
| **Size** | 32B dense, ~18GB quantized |
| **Context** | 32,768 tokens (extendable to 128K with RoPE) |
| **License** | Apache 2.0 (fully ungated) |
| **Quant** | GPTQ-Int4 (official Qwen release) |
| **Why it fits** | 4-bit quant easily fits single V100; with TP=4 you have headroom for large context KV cache |
| **Expected perf** | ~20-25 tok/s decode (single user, based on E2E Networks V100 benchmarks) |

Qwen3-32B is a dense model that outperforms the previous QwQ-32B on reasoning tasks. It supports thinking/non-thinking modes. This is your **most stable, best-supported option** for V100 with stock vLLM.

### Runner-Up: DeepSeek-R1-Distill-Qwen-32B (FP16)

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `deepseek-ai/DeepSeek-R1-Distill-Qwen-32B` |
| **Size** | 32B dense, ~64GB in FP16 |
| **Context** | 128K tokens |
| **License** | MIT (fully ungated) |
| **Quant** | Run FP16 across 4×V100 (fits in 128GB VRAM) or use GPTQ-Int4 |
| **Why it fits** | Full precision 32B model fits across 4×V100 32GB; distilled from DeepSeek-R1's reasoning |
| **Expected perf** | ~22 tok/s at FP16 TP=4 (validated by TokenPeak benchmarks on 4×V100) |

This is a strong reasoning model distilled from DeepSeek-R1. The MIT license is maximally permissive. Can run full FP16 across your 4 GPUs with no quantization loss.

### Honorable Mention: gpt-oss-20b (OpenAI's open model)

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `openai/gpt-oss-20b` |
| **Size** | 21B total, 3.6B active (MoE) |
| **Context** | 128K tokens |
| **License** | Apache 2.0 (fully ungated) |
| **Quant** | Native MXFP4, but also available in GPTQ/GGUF from community |
| **Why it fits** | Only 3.6B active params = very fast. Fits comfortably on a single V100. |
| **Caveat** | Native MXFP4 weights need Hopper; for V100, use community GPTQ quants or GGUF via llama.cpp |
| **Expected perf** | Very fast due to small active param count; exact V100 numbers TBD |

OpenAI's first open-weight model since GPT-2. Strong reasoning with configurable depth (low/medium/high). The 20B version matches o3-mini on many benchmarks. **Note:** The native weights use MXFP4 (Hopper-only), so for V100 you need community-quantized versions like `unsloth/gpt-oss-20b-GGUF` or a GPTQ conversion.

---

## Part 3: Context Length Upgrade (Replacing Qwen2.5-32B-Instruct)

Your current Qwen2.5-32B-Instruct at 32K context is being replaced. Here are the best options:

### Top Pick: Qwen3.5-35B-A3B (GPTQ-Int4) — 262K Native Context

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `Qwen/Qwen3.5-35B-A3B-GPTQ-Int4` |
| **Size** | 35B total, 3B active (MoE) |
| **Context** | **262,144 tokens native**, extensible to 1,010,000 |
| **License** | Apache 2.0 (fully ungated) |
| **Quant** | GPTQ-Int4 (official) |
| **Release** | February 2026 |

**Why this is your upgrade:**
- 8× the context of your current model (262K vs 32K)
- Only 3B active parameters per token = fast inference despite large context
- MoE architecture means the 35B total fits comfortably quantized across your GPUs
- Cutting-edge: Qwen3.5 is from February 2026, includes hybrid thinking mode
- Unified vision-language capability (can process images too)
- The 1Cat-vLLM fork has validated the AWQ variant on 4×V100

**Launch command:**
```bash
VLLM_USE_V1=0 vllm serve Qwen/Qwen3.5-35B-A3B-GPTQ-Int4 \
  --dtype float16 \
  --tensor-parallel-size 4 \
  --enforce-eager \
  --gpu-memory-utilization 0.85 \
  --max-model-len 131072 \
  --max-num-seqs 16 \
  --swap-space 8 \
  --trust-remote-code \
  --quantization gptq
```

**Context length tradeoff:** Start with `--max-model-len 131072` (128K). Going to full 262K will use substantially more KV cache memory. With 4×32GB and GPTQ-Int4, 128K is practical; 262K may require reducing `--gpu-memory-utilization` or accepting fewer concurrent requests.

### Alternative: Qwen3.5-27B (GPTQ-Int4) — Dense, 262K Context

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `Qwen/Qwen3.5-27B-GPTQ-Int4` |
| **Size** | 27B dense |
| **Context** | 262,144 tokens |

If you prefer a dense model (simpler, more predictable memory usage), the 27B variant is also excellent and fits quantized across your GPUs.

---

## Part 4: Best Models for Coding / Programming

### Top Pick: Qwen3-32B (GPTQ-Int4) in Thinking Mode

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `Qwen/Qwen3-32B-GPTQ-Int4` |
| **Why for coding** | Qwen3's thinking mode enables step-by-step code reasoning. The 32B model is specifically optimized for coding and agentic capabilities with MCP support. |

This is the same model recommended for general reasoning — it doubles as an excellent coder. Qwen3 was trained on 36 trillion tokens including substantial code data.

### Specialized Coder: Qwen2.5-Coder-32B-Instruct (GPTQ-Int4)

| Attribute | Value |
|-----------|-------|
| **HF Repo** | `Qwen/Qwen2.5-Coder-32B-Instruct-GPTQ-Int4` |
| **Size** | 32B dense |
| **Context** | 131,072 tokens |
| **License** | Apache 2.0 |
| **Specialty** | Purpose-built for code generation, 300+ languages |

This is a dedicated coding model. Multiple sources recommend it as the highest-quality open-source coder at the 32B scale. If you want a model exclusively for code tasks, this is it.

### For Lighter/Faster Coding: gpt-oss-20b

The OpenAI gpt-oss-20b model has strong coding benchmarks (HumanEval 89+) with only 3.6B active params, making it extremely fast for code completion and agentic loops where speed matters more than depth.

---

## Part 5: Claude-Like Coding Performance (Agentic Programming)

**The honest reality:** No open model currently matches Claude Opus 4.5/4.6's 80.9% SWE-bench Verified score for agentic coding. But several come close enough to be very useful:

### Closest Open-Source Alternatives (ranked by coding ability)

1. **GLM-4.7** — 73.8% SWE-bench Verified, 94.2% HumanEval, 200K context, MIT license
   - This is arguably the best open-source coding model as of early 2026
   - **Problem:** 357B total params (32B active MoE) — may be too large for 4×V100 even quantized
   - HF Repo: `THUDM/GLM-4.7-Chat` (check for GPTQ variants)

2. **Qwen3-32B** (thinking mode) — Strong coding with step-by-step reasoning
   - **Best practical choice for your hardware**
   - Fits comfortably on 4×V100

3. **gpt-oss-120b** — Matches o4-mini on coding benchmarks, Apache 2.0
   - **Problem:** 117B total params, designed for single H100. Even with MoE (5.1B active), the full model weights likely won't fit on 4×V100 32GB
   - HF Repo: `openai/gpt-oss-120b`

4. **gpt-oss-20b** — Matches o3-mini, runs on 16GB
   - **Practical for your hardware** — very fast, good for agentic loops
   - HF Repo: `openai/gpt-oss-20b`

5. **DeepSeek-R1-Distill-Qwen-32B** — MIT license, 128K context, strong reasoning
   - Excellent for code reasoning tasks where thinking depth matters
   - Fits on your hardware at FP16

### The Scaffold Matters More Than the Model

Current research shows that the agent framework (scaffold) accounts for a ~22-point swing on SWE-bench, while swapping between frontier models only accounts for ~1 point. This means:

- **Qwen3-32B + a good agentic scaffold (Aider, Cline, OpenCode)** will outperform a frontier model with a bad scaffold
- Focus on your tooling integration as much as model selection
- For agentic coding, consider tools like **Aider** (BYOK, works with any model via OpenAI-compatible API) or **Cline** (VS Code extension)

---

## Part 6: Recommended Setup Summary

### "Daily Driver" Configuration

**Model:** `Qwen/Qwen3.5-35B-A3B-GPTQ-Int4`
**Purpose:** General reasoning + long context (262K)
**Performance:** Fast (only 3B active params), good quality

### "Deep Coding" Configuration

**Model:** `Qwen/Qwen3-32B-GPTQ-Int4` (thinking mode enabled)
**Purpose:** Complex coding and reasoning tasks
**Performance:** ~20-25 tok/s, strong code quality

### "Fast Agent" Configuration

**Model:** `openai/gpt-oss-20b` (GPTQ community quant)
**Purpose:** Fast agentic loops, code completion, quick tasks
**Performance:** Very fast due to 3.6B active params

### "Maximum Quality Reasoning" Configuration

**Model:** `deepseek-ai/DeepSeek-R1-Distill-Qwen-32B`
**Purpose:** Deep reasoning, complex analysis
**Quant:** FP16 (no quantization needed, fits across 4×V100)
**Performance:** ~22 tok/s, highest quality (no quantization loss)

---

## Part 7: Practical Deployment Checklist

1. **Start with GPTQ models** on stock vLLM — most reliable on V100
2. **If you want AWQ**, build the 1Cat-vLLM fork with CUDA 12.8
3. **Always use** `--dtype float16` and `--enforce-eager` on V100
4. **Test with** `--gpu-memory-utilization 0.85` first, not 0.95
5. **For long context**, start at 32K and gradually increase `--max-model-len`
6. **Monitor VRAM** — KV cache grows linearly with context length
7. **First request will be slow** (1-3 min kernel compilation on V100) — this is normal
8. **Use `--swap-space`** to offload KV cache to system RAM when VRAM is tight
9. **Consider LMDeploy TurboMind** as an alternative to vLLM — it has native V100 AWQ/GPTQ support

---

## Quick Reference: Model Links

| Model | HF Repo | Params | Context | License |
|-------|---------|--------|---------|---------|
| Qwen3.5-35B-A3B GPTQ | `Qwen/Qwen3.5-35B-A3B-GPTQ-Int4` | 35B (3B active) | 262K | Apache 2.0 |
| Qwen3.5-27B GPTQ | `Qwen/Qwen3.5-27B-GPTQ-Int4` | 27B dense | 262K | Apache 2.0 |
| Qwen3-32B GPTQ | `Qwen/Qwen3-32B-GPTQ-Int4` | 32B dense | 32K+ | Apache 2.0 |
| Qwen2.5-Coder-32B GPTQ | `Qwen/Qwen2.5-Coder-32B-Instruct-GPTQ-Int4` | 32B dense | 128K | Apache 2.0 |
| DeepSeek-R1-Distill-Qwen-32B | `deepseek-ai/DeepSeek-R1-Distill-Qwen-32B` | 32B dense | 128K | MIT |
| gpt-oss-20b | `openai/gpt-oss-20b` | 21B (3.6B active) | 128K | Apache 2.0 |
| gpt-oss-120b | `openai/gpt-oss-120b` | 117B (5.1B active) | 128K | Apache 2.0 |
| GLM-4.7 | `THUDM/GLM-4.7-Chat` | 357B (32B active) | 200K | MIT |

---

*Generated March 22, 2026 — Model landscape evolves rapidly. Verify HF repos before downloading.*
