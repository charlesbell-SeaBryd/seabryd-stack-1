# dc1-portal Phase 3: Panels, Model Switching & Branding — Design Spec

**Date:** 2026-03-24
**Status:** Implemented
**Builds on:** Phase 2 (dc1-portal FastAPI app at `/opt/dc1-portal`)

---

## Goal

Port key capabilities from the `dc1-menu` text interface into the web portal: GPU monitoring, model switching with progress feedback, disk/drive/system/NFS/Samba info panels, a "Run Backup Now" button for Kopia, and the SeaBryd Inc. company logo.

---

## Scope

### In scope
- **SeaBryd Inc. logo** — hero splash on dashboard, compact logo in nav on all pages
- **Panel framework** — shared `panels.js` utility for load-once + click-to-refresh panels
- **GPU panel** (LLM tab) — full nvidia-smi style: name, temp, power draw/limit, utilization, VRAM used/total per GPU
- **LiteLLM model list panel** (LLM tab) — read `/home/charles/litellm_config.yaml`, list configured models, click to refresh
- **Model switching UI** (LLM tab) — dropdown of available `.gguf` files from `/models`, step-by-step SSE progress modal, per LLM service card
- **Disk usage panel** (Storage tab) — `df -h` for `/home`, `/models`, `/var`
- **Drive health panel** (Storage tab) — `smartctl -H` PASSED/FAILED per drive
- **NFS/Samba status panel** (System tab) — exports + connected clients (NFS/Samba service cards live on the System tab; panel placed there for consistency)
- **System resources panel** (System tab) — CPU%, RAM, load average, uptime
- **Kopia "Run Backup Now" button** (Storage tab) — triggers `kopia-backup.service`

### Out of scope
- HuggingFace model downloads (text menu only)
- Compound start/stop both LLM services simultaneously
- Rebuild llama.cpp
- Auto-refreshing panels (all panels are load-once + explicit refresh)

---

## Architecture

### New files
| File | Purpose |
|---|---|
| `static/panels.js` | Panel framework: auto-load on page load, refresh button wiring, spinner/error states (~50 lines) |
| `static/model-switch.js` | Model switch UI: dropdown population, SSE progress modal (~80 lines) |

### Modified files
| File | Changes |
|---|---|
| `main.py` | 9 new API endpoints (see below) |
| `templates/base.html` | Add `panels.js` + `model-switch.js`; replace text nav-brand with logo image |
| `templates/dashboard.html` | Add hero banner section with logo + company name |
| `templates/domain.html` | Add panel divs per domain using `data-src` attributes; add model switch controls to LLM service cards |
| `static/style.css` | Panel, hero, model-switch modal styles |
| `static/logo.png` | Copied from `reference/seabryd_systems_logo.png` |

---

## Logo Integration

### Dashboard (hero splash)
A hero banner at the top of `/` above the service cards:
```html
<div class="hero">
  <img src="/static/logo.png" class="hero-logo" alt="SeaBryd Inc.">
  <div class="hero-text">
    <h1 class="hero-company">SeaBryd Inc.</h1>
    <p class="hero-subtitle">DC1 Server Management Portal</p>
  </div>
</div>
```
Logo rendered at ~180px height, company name in accent color, subtitle in muted.

### All other pages (nav bar)
The `.nav-brand` text is replaced with a small logo + text:
```html
<a href="/" class="nav-brand">
  <img src="/static/logo.png" class="nav-logo" alt="SeaBryd">
  SeaBryd Inc.
</a>
```
Logo at 32px height in the nav bar, always visible, links to home.

---

## Panel Framework

### HTML pattern (same for every panel)
```html
<div class="panel" data-src="/api/panel/gpu">
  <div class="panel-header">
    <span class="panel-title">GPU Status</span>
    <button class="btn-refresh">↺ Refresh</button>
  </div>
  <div class="panel-body">Loading...</div>
</div>
```

### `panels.js` behavior
1. On `DOMContentLoaded`, find all `div.panel[data-src]`
2. For each panel: `fetch(data-src)` → call `renderPanel(panel, data)` → populate `.panel-body`
3. Wire `btn-refresh` click: show spinner in button, re-fetch, re-render, restore button
4. On fetch error: show error message in panel-body with retry option

### Per-panel renderer functions
Each panel type has a dedicated `render*` function in `panels.js` that receives the JSON response and returns an HTML string. The framework calls the right renderer based on `data-src` path.

---

## Model Switching UI

### Per-service card additions (LLM domain tab)
Each LLM service card (llm-coder, llm-reasoner) gains:
- A `<select>` dropdown populated from `GET /api/models/available`
- A `Switch Model` button that opens the progress modal
- Currently active model highlighted in the dropdown

### Progress modal (`model-switch.js`)
- Full-screen overlay, centered dark box
- Step list (7 steps), each with: pending (grey dot) / in-progress (spinner) / done (green ✓) / error (red ✗)
- Steps light up as SSE events arrive
- On terminal `{"done": true}` event: "Model loaded successfully" + auto-close after 3 seconds
- On error: step highlighted red, "Switch failed" message, close button

### Step sequence (SSE events)
Matches the 7-step `switch_model()` function in `dc1-menu` exactly:
```json
{"step": 1, "msg": "Stopping service..."}
{"step": 2, "msg": "Updating symlink..."}
{"step": 3, "msg": "Detecting model profile..."}
{"step": 4, "msg": "Rewriting service file..."}
{"step": 5, "msg": "Updating LiteLLM config..."}
{"step": 6, "msg": "Reloading systemd and starting service..."}
{"step": 7, "msg": "Restarting LiteLLM..."}
{"done": true}
```

**Step 4 detail:** The rewritten service file's `ExecStart` must use the **direct model path** `/models/huggingface/hub/<model>.gguf`, not the symlink `/models/llama-cpp/current-coder.gguf`. The symlink (step 2) and the service file rewrite (step 4) are separate operations: the symlink is for human reference; the service file drives what actually loads.

**Step 6 detail:** Can take 60–120 seconds (polls `http://localhost:{port}/health` until the model is loaded, max 24 × 5s). During this wait the SSE stream emits keepalive comments every 5 seconds (`: keepalive`) to prevent proxy/browser timeout. The client modal updates the step 6 message with elapsed time: "Starting service... (30s)".

Error events include `"error": true, "step": N, "detail": "..."`.

---

## API Endpoints

All panel endpoints require authentication (401 if not logged in). All run subprocesses with `asyncio.create_subprocess_exec`.

| Method | Path | Backend command | Response shape |
|---|---|---|---|
| GET | `/api/panel/gpu` | `nvidia-smi --query-gpu=name,temperature.gpu,power.draw,power.limit,utilization.gpu,memory.used,memory.total --format=csv,noheader,nounits` | `{"gpus": [{name, temp_c, power_draw_w, power_limit_w, util_pct, vram_used_mb, vram_total_mb}]}` |
| GET | `/api/panel/litellm-models` | Read `/home/charles/litellm_config.yaml` | `{"models": ["local-coder [Qwen3-Coder...]", ...]}` — raw `model_name` strings from YAML as-is |
| GET | `/api/panel/disk` | `df -h /home /models /var` | `{"mounts": [{mount, size, used, avail, use_pct}]}` |
| GET | `/api/panel/drives` | `sudo smartctl -H /dev/sdX` and `sudo smartctl -H /dev/nvmeX` per device | `{"drives": [{device, health}]}` — health = "PASSED" or "FAILED" |
| GET | `/api/panel/nfs-samba` | `showmount -e localhost` + `smbstatus -S` (shares only, portable flag) | `{"nfs_exports": [...], "samba_shares": [...], "samba_clients": [...]}` |
| GET | `/api/panel/system` | `psutil` — `cpu_percent(interval=0.5)`, `virtual_memory()`, `getloadavg()`, `boot_time()` | `{"cpu_pct": 12, "ram_used_gb": 45, "ram_total_gb": 128, "load_1m": 2.3, "uptime_human": "3d 2h"}` |
| GET | `/api/models/available` | `glob /models/huggingface/hub/*.gguf` + `readlink /models/llama-cpp/current-coder.gguf` + `readlink /models/llama-cpp/current-reasoner.gguf` | `{"models": ["Qwen3-Coder...gguf", ...], "active": {"coder": "...", "reasoner": "..."}}` |
| POST | `/api/kopia/backup-now` | `sudo systemctl start kopia-backup.service` | `{"status": "started"}` |
| POST | `/api/service/{id}/switch-model` | 7-step sequence (SSE stream) | SSE: `data: {"step": N, "msg": "..."}` per step |

---

## Sudoers additions required

```
# Drive health — SATA drives
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sda
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdb
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdc
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdd
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sde
# Drive health — NVMe drives (note: smartctl uses /dev/nvme0, /dev/nvme1 not /dev/nvme0n1)
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/nvme0
charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/nvme1
# Kopia one-shot backup
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start kopia-backup.service
# Model switching
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl daemon-reload
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/sed -i * /home/charles/litellm_config.yaml
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf * /models/llama-cpp/current-coder.gguf
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf * /models/llama-cpp/current-reasoner.gguf
```

Note: The following rules are **already present** in the Phase 2 sudoers file at `/etc/sudoers.d/dc1-portal` and must **not** be duplicated:
- `systemctl start/stop/restart llm-coder.service` and `llm-reasoner.service` (needed for model switch steps 1 and 6)
- `systemctl restart litellm.service` (needed for model switch step 7)

Only the rules listed in the block above are new additions required for Phase 3.

---

## Dependencies

- `psutil` — add to `requirements.txt` (system resource panel: CPU%, RAM, load average, uptime via `psutil.cpu_percent(interval=0.5)` etc.)
- `pyyaml` — already in `requirements.txt` (v6.0.2); no change needed
- All other commands (`nvidia-smi`, `smartctl`, `showmount`, `smbstatus`, `df`) assumed present on dc1

---

## Domain Tab → Panel Mapping

| Tab (domain) | Panels added |
|---|---|
| LLM (`/domain/llm`) | GPU Status, LiteLLM Models, Model Switch controls on each LLM card |
| Storage (`/domain/storage`) | Disk Usage, Drive Health, Kopia "Run Backup Now" button |
| System (`/domain/system`) | System Resources, NFS/Samba Status (NFS/Samba service cards live on this tab) |

---

## Error Handling

- Panel fetch fails: show "Failed to load — click Refresh to retry" in panel body
- Model switch step fails: SSE `error` event, modal shows failed step in red, close button appears
- `smartctl` unavailable: drive health panel shows "smartctl not available"
- `showmount`/`smbstatus` unavailable: NFS/Samba panel shows "Service unavailable"
- `/models` directory empty: model dropdown shows "No models found"

---

## Testing

- Unit tests for all new `/api/panel/*` endpoints: mock subprocess output, assert JSON shape
- Unit test for `/api/models/available`: mock glob output + symlink reads
- Unit test for `/api/kopia/backup-now`: assert `systemctl start kopia-backup.service` called
- Model switch endpoint: SSE event sequence tested with streaming client
- Auth required: all new endpoints return 401 without session cookie
- Logo: assert `/static/logo.png` returns 200
