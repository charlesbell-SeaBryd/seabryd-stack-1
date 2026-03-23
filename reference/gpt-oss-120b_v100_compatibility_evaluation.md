# Compatibility Evaluation: gpt-oss-120B via Unsloth on 4×V100 32GB

## SeaBryd Systems — March 22, 2026

---

## Executive Summary

**Verdict: YES, it can run — but with important caveats and trade-offs.**

The Unsloth GGUF approach via llama.cpp is actually **the most viable path** to running gpt-oss-120b on your V100 hardware. It sidesteps the vLLM quantization kernel compatibility issues entirely by using llama.cpp's GGUF format instead. However, your experience will be defined by an MoE expert offloading strategy that splits work between GPU and CPU, and inference speed will be moderate rather than fast.

---

## 1. Why Unsloth's Approach Changes the Equation

In the previous analysis, I flagged gpt-oss-120b as problematic for your hardware because:
- The native MXFP4 weights require Hopper (SM 9.0) hardware
- vLLM's AWQ kernels don't work on V100 without a custom fork
- 117B total parameters seemed too large

**Unsloth changes this** by providing GGUF-format quantized models that run through **llama.cpp**, not vLLM. This is a fundamentally different inference path:

- **llama.cpp has full V100/CUDA support** — no SM version restrictions for GGUF inference
- **Partial GPU offloading** — you can put some layers on GPU and others on CPU/RAM
- **MoE-aware offloading** (`-ot` regex flags) — the MoE expert layers (which are the vast majority of the 117B parameters) can live on CPU while attention and routing layers stay on GPU
- **No quantization kernel compatibility issues** — GGUF dequantization is handled by llama.cpp's own kernels, which support Volta

---

## 2. Memory Analysis: Can gpt-oss-120b Fit?

### Your Available Resources
| Resource | Amount |
|----------|--------|
| GPU VRAM | 4 × 32GB = **128GB total** |
| System RAM | **128GB** |
| Combined | **256GB** |

### Model File Sizes (from Unsloth HF repo)

This is where gpt-oss-120b's MoE architecture creates a unique situation. Because only 5.1B of the 117B parameters are active per token, and the model was trained with native MXFP4 for the MoE layers, **the quantized GGUF files are remarkably small:**

| Quant | File Size | Quality Notes |
|-------|-----------|---------------|
| F16 | 65.4 GB | Full precision (of MXFP4 base) |
| Q8_0 | 63.4 GB | Near-lossless |
| Q6_K | 63.3 GB | Excellent quality |
| Q4_K_M | 62.8 GB | Good quality, recommended sweet spot |
| Q3_K_M | 62.6 GB | Acceptable quality |
| Q2_K | 62.6 GB | Minimal quality loss per Unsloth |

**Critical insight from Unsloth's documentation:** Because most of the model (the MoE expert weights) is already stored in MXFP4 precision natively, lower-bit GGUF quantization only compresses the non-MoE layers (attention, routing, etc. — roughly 5B parameters). This is why the file sizes barely change between F16 and Q2_K. Unsloth explicitly notes: "Any quant smaller than F16, including 2-bit has minimal accuracy loss, since only some parts (e.g., attention layers) are lower bit while most remain full-precision."

**This means the F16 GGUF at 65.4GB gives you essentially the full model quality, and it fits comfortably within your 128GB VRAM alone — before even considering CPU offloading.**

---

## 3. The Offloading Strategy: How It Actually Works

Unsloth recommends this llama.cpp launch command:

```bash
./llama.cpp/llama-cli \
    --model unsloth/gpt-oss-120b-GGUF/gpt-oss-120b-F16.gguf \
    --ctx-size 16384 \
    --n-gpu-layers 99 \
    -ot ".ffn_.*_exps.=CPU" \
    --temp 1.0 \
    --min-p 0.0 \
    --top-p 1.0 \
    --top-k 0.0
```

The key flag is `-ot ".ffn_.*_exps.=CPU"` which uses a regex to selectively offload **only the MoE expert layers** to CPU while keeping everything else on GPU.

### What stays on GPU (fast):
- Attention layers (self-attention, cross-attention)
- Router/gating networks (decides which experts to use)
- Embedding layers
- Layer norms
- The ~5.1B "active" parameters per token

### What goes to CPU RAM (slower, but accessed sparsely):
- The 128 expert FFN weight matrices per MoE layer
- This is the bulk of the 117B total parameters
- But only 4 experts (out of 128) are activated per token

### Memory split estimate for your hardware:
| Component | Location | Approx Size |
|-----------|----------|-------------|
| Non-MoE layers (attention, routing, etc.) | GPU VRAM | ~8-12 GB |
| KV cache (16K context) | GPU VRAM | ~4-8 GB |
| MoE expert weights | System RAM | ~50-55 GB |
| **Total GPU** | | **~12-20 GB** |
| **Total RAM** | | **~50-55 GB** |

**Verdict: Fits easily.** You'd only use a fraction of your 128GB VRAM and about half your system RAM. You could potentially fit even more on GPU using Unsloth's tiered offloading:

- `-ot ".ffn_(up|down)_exps.=CPU"` — offloads only up/down projections, keeps gate on GPU
- `-ot ".ffn_(up)_exps.=CPU"` — offloads only up projections (more GPU, faster)
- Custom regex for partial layer offloading (e.g., experts from layer 6+ only)

With 128GB VRAM across 4 GPUs, you could experiment with keeping significantly more expert weights on GPU for faster inference.

---

## 4. The V100-Specific Precision Problem (And Unsloth's Fix)

This is the most critical technical finding from the Unsloth documentation:

**Problem:** gpt-oss was trained in BF16. V100 does NOT support BF16 natively. When running in FP16 mode, Unsloth found that "outliers and overflows existed" — the model produces infinities after some time.

**Unsloth's fix:** They implemented precision workarounds:
- MoE computations are done in BF16 where supported, or **float32** on hardware without BF16 (like V100)
- Router operations are forced to float32 on FP16 machines
- MXFP4 matrix multiplication uses Triton's `tl.dot_scaled` which upcasts to BF16 internally

**For your V100s specifically:** llama.cpp handles this differently than the Triton/PyTorch path. llama.cpp's GGUF inference uses its own dequantization kernels that work in FP16/FP32 natively on V100. The GGUF format stores weights in a way that avoids the BF16 overflow issue because the dequant happens at inference time in the appropriate precision for the hardware.

**However**, there is a subtle concern: llama.cpp's CUDA kernels for V100 may not use the most optimized code paths available on newer architectures. Specifically:
- No tensor cores for INT4/INT8 matrix multiply (V100 tensor cores only support FP16)
- GGUF dequantization will use FP16 tensor cores where possible, FP32 CUDA cores otherwise
- This means decode speed will be lower than on Ampere/Hopper, but it will be **correct**

---

## 5. Multi-GPU Considerations

### llama.cpp multi-GPU support
llama.cpp supports multi-GPU via layer splitting (`--n-gpu-layers` distributes across available GPUs). However, its multi-GPU support is **not as sophisticated as vLLM's tensor parallelism**:

- llama.cpp splits by **layers**, not by tensor sharding
- With 4 GPUs, it will distribute sequential layers across GPUs
- This means GPU utilization may be uneven (one GPU computes while others wait)
- For MoE models with expert offloading, the GPU work is primarily on the non-expert layers

### Practical implication
With the expert offload strategy, most of the model's heavy weights are on CPU RAM anyway. Your 4 GPUs would primarily hold the attention/routing layers and KV cache. You might find that **2 GPUs are sufficient** for the GPU-resident layers, freeing the other 2 for other tasks or future models.

You can control GPU assignment with:
```bash
CUDA_VISIBLE_DEVICES=0,1,2,3 ./llama.cpp/llama-cli ...
```

Or limit to fewer GPUs if the non-expert layers fit:
```bash
CUDA_VISIBLE_DEVICES=0,1 ./llama.cpp/llama-cli --n-gpu-layers 99 -ot ".ffn_.*_exps.=CPU" ...
```

---

## 6. Expected Performance

### Speed estimates for gpt-oss-120b on 4×V100 32GB

| Scenario | Estimated Decode Speed | Notes |
|----------|----------------------|-------|
| F16 GGUF, expert offload to CPU | **3-8 tok/s** | CPU RAM bandwidth is the bottleneck for expert lookups |
| F16 GGUF, partial expert on GPU | **6-12 tok/s** | More experts on GPU = less CPU round-tripping |
| Q4_K_M GGUF, expert offload | **3-8 tok/s** | Minimal size difference, similar speed |
| KV cache quantized (Q4) | +10-20% improvement | Reduces memory movement |

**Context:** Unsloth says 66GB of memory is needed for "6+ tok/s for our 1-bit quant." You have 256GB total (128 VRAM + 128 RAM). You far exceed their minimum. The bottleneck will be CPU memory bandwidth when experts are fetched from RAM.

**Your AMD EPYC 2950's memory bandwidth** (~40-50 GB/s for DDR4) will be the primary limiting factor. Each token generation requires fetching 4 expert weight matrices from RAM, processing them, and returning results. The V100's HBM2 bandwidth (900 GB/s) is excellent but only helps for the GPU-resident layers.

### Comparison to your current Qwen2.5-32B setup
| Metric | Qwen2.5-32B (current) | gpt-oss-120b (projected) |
|--------|----------------------|-------------------------|
| Decode speed | ~20-25 tok/s | ~4-10 tok/s |
| Context window | 32K | 128K |
| Reasoning quality | Good | Excellent (o4-mini class) |
| Active params/token | 32B | 5.1B |
| Total params | 32B | 117B |

You'd be trading speed for significantly better reasoning capability.

---

## 7. Deployment Path: Unsloth Studio vs. Raw llama.cpp

### Option A: Unsloth Studio (Recommended for ease)
- Web UI at localhost:8888
- Auto-downloads models, sets inference parameters
- Built-in tool calling, code execution, web search
- Handles chat template (Harmony format) correctly — this is important because gpt-oss uses a non-standard template
- **Works on Linux** (your Podman environment)

Installation:
```bash
curl -fsSL https://unsloth.ai/install.sh | sh
source unsloth_studio/bin/activate
unsloth studio -H 0.0.0.0 -p 8888
```

### Option B: Raw llama.cpp (More control)
- Build with CUDA support for V100
- Full control over offloading strategy
- Can integrate with OpenAI-compatible API via `llama-server`
- You manage the Harmony chat template yourself

Build:
```bash
cmake llama.cpp -B llama.cpp/build \
    -DBUILD_SHARED_LIBS=OFF -DGGML_CUDA=ON -DLLAMA_CURL=ON \
    -DCMAKE_CUDA_ARCHITECTURES=70  # Explicitly target V100
cmake --build llama.cpp/build --config Release -j
```

### Option C: Hybrid (vLLM-playground + llama.cpp)
Keep your existing vLLM setup for Qwen models, add llama.cpp alongside for gpt-oss. Run them as separate services on different ports.

---

## 8. What About Fine-Tuning?

Unsloth's fine-tuning numbers:
- **gpt-oss-120b QLoRA: 65GB VRAM required**
- **gpt-oss-120b BF16 LoRA: 210GB VRAM required**

**Your 128GB total VRAM exceeds the 65GB QLoRA requirement.** In theory, you could QLoRA fine-tune gpt-oss-120b on your hardware. However:

- Unsloth's training code uses BitsandBytes NF4 quantization (which works on V100)
- But training requires BF16 mixed precision for stability, and **V100 doesn't support BF16**
- Unsloth's precision fix (float32 fallback) would increase VRAM usage significantly
- Training would be substantially slower than on Ampere/Hopper hardware

**Practical recommendation:** Use your V100s for inference. If you want to fine-tune gpt-oss, use a cloud GPU (single H100 or A100) for the training step, then deploy the GGUF result locally.

---

## 9. Comparison: vLLM Path vs. Unsloth/llama.cpp Path

| Factor | vLLM (GPTQ/AWQ) | Unsloth/llama.cpp (GGUF) |
|--------|-----------------|--------------------------|
| V100 compatibility | GPTQ only (AWQ needs fork) | Full support, no restrictions |
| gpt-oss-120b support | Requires special vLLM build (`vllm==0.10.1+gptoss`) | Works out of the box |
| MoE offloading | No CPU offloading | Expert-aware CPU offloading |
| Multi-GPU | Tensor parallelism (efficient) | Layer splitting (less efficient) |
| API compatibility | Full OpenAI API | OpenAI API via llama-server |
| Chat template | Manual | Unsloth fixes included in GGUF |
| Continuous batching | Yes (high throughput) | Limited (llama-parallel) |
| Max context | Depends on VRAM | Up to 128K with KV cache quant |
| Ease of setup | Complex on V100 | Straightforward |

---

## 10. Risks and Unknowns

1. **Precision stability on V100:** While Unsloth documented fixes for T4 (which also lacks BF16), llama.cpp's CUDA path on V100 with this specific model hasn't been extensively benchmarked by the community. You may encounter edge-case numerical issues.

2. **CPU memory bandwidth bottleneck:** Your EPYC 2950 DDR4 bandwidth will cap expert-fetch speed. This is the fundamental performance limiter for MoE models with CPU offloading.

3. **Harmony chat template:** gpt-oss uses a completely non-standard chat format. Unsloth's GGUFs include corrected templates, but if you use raw llama.cpp with the `-hf` flag to pull from their repo, make sure you're getting the Unsloth version (which has the fixes), not the upstream OpenAI version (which Unsloth documented as having multiple template bugs).

4. **Podman integration:** Unsloth Studio and llama.cpp both expect direct GPU access. In your Podman container, ensure NVIDIA Container Toolkit is configured for GPU passthrough. This should already be working if you're running vLLM in Podman today.

5. **No vLLM V1 engine on V100:** The Unsloth docs mention a special vLLM build (`vllm==0.10.1+gptoss`) for serving gpt-oss. This build likely requires Hopper features. The GGUF/llama.cpp path avoids this entirely.

---

## 11. Final Recommendation

**Go for it, using this approach:**

1. **Start with Unsloth Studio** — it handles the Harmony template, model download, and inference parameter auto-configuration. Install it alongside your existing vLLM Podman setup.

2. **Use the F16 GGUF** (`unsloth/gpt-oss-120b-GGUF:F16` at 65.4GB) — since the file size barely changes across quantization levels due to native MXFP4, you lose nothing by using full precision.

3. **Use expert offloading** with `-ot ".ffn_.*_exps.=CPU"` as a starting point, then experiment with keeping more experts on GPU since you have ample VRAM.

4. **Expect 4-10 tok/s** for single-user inference, which is usable for interactive work and agentic tasks, though not as snappy as your Qwen setup.

5. **Keep Qwen3-32B or Qwen3.5-35B-A3B on vLLM** for fast daily tasks, and use gpt-oss-120b via llama.cpp when you need maximum reasoning depth.

This gives you an o4-mini-class reasoning model running privately on your own hardware, with Apache 2.0 licensing, for zero ongoing cost.

---

*Evaluation prepared March 22, 2026. Based on Unsloth documentation, llama.cpp capabilities, and V100 hardware specifications.*
