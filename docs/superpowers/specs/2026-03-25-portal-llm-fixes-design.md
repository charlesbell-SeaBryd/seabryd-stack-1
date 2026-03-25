# Portal & Menu LLM Fixes — Design Spec

**Date:** 2026-03-25
**Status:** Draft
**Scope:** 5 targeted fixes across dc1-portal (web UI) and dc1-menu (text menu)

---

## Problem Statement

Five issues with the LLM management interfaces need fixing:

1. The web UI model selector dropdown is too small to read full model names and may not show all available models
2. Model switching via the web UI fails because sudoers rules are incomplete for the commands the switch endpoint uses
3. The text menu LLM submenu has 29 items and scrolls off screen
4. The text menu LLM status header doesn't show which model is currently loaded
5. All times in the portal display in UTC instead of EST

---

## Fix 1: Model Selector Modal

**Current:** A `<select>` dropdown populated by `model-switch.js` via `/api/models/available`. Long GGUF filenames are truncated. No file size info. Hard to identify the active model.

**Change:** Replace the `<select>` with a button that opens a full-screen modal. The modal contains:

- A text filter input at the top for quick searching
- A scrollable list of all `.gguf` files from `/models/huggingface/hub`
- Each row shows: model name (sans `.gguf`), file size, and an "active" badge if it's the currently loaded model for that role
- Clicking a row selects it (highlighted). A "Switch to [model]" button at the bottom confirms and triggers the existing 7-step SSE progress modal.
- A "Cancel" button closes the modal without action.

**Files changed:**
- `/opt/dc1-portal/templates/domain.html` — replace `<select>` with button, add model-picker modal HTML
- `/opt/dc1-portal/static/model-switch.js` — new `openModelPicker()` function, filter logic, selection state
- `/opt/dc1-portal/static/style.css` — modal styling for model picker
- `/opt/dc1-portal/main.py` — extend `/api/models/available` to include file sizes

**API change — `/api/models/available` response:**
```json
{
  "models": [
    {"name": "Qwen3-Coder-Next-80B-Q4_K_M.gguf", "size_gb": 48.2},
    {"name": "Nemotron-3-Super-120B-Q4_K_M.gguf", "size_gb": 67.1}
  ],
  "active": {
    "coder": "Qwen3-Coder-Next-80B-Q4_K_M.gguf",
    "reasoner": "Nemotron-3-Super-120B-Q4_K_M.gguf"
  }
}
```

The `models` field changes from a flat string array to an array of objects with `name` and `size_gb`. This is an internal-only API with no external consumers — only `model-switch.js` calls it. The JS will be updated in the same change.

**Size computation:** Use `p.stat().st_size` (cheap filesystem call) and convert: `round(p.stat().st_size / (1024**3), 1)`.

---

## Fix 2: Sudoers Rules for Model Switching

**Current:** The switch endpoint in `main.py` uses these sudo commands:
- `sudo systemctl stop llm-coder.service` / `llm-reasoner.service`
- `sudo systemctl start llm-coder.service` / `llm-reasoner.service`
- `sudo systemctl daemon-reload`
- `sudo systemctl restart litellm.service`
- `sudo ln -sf <model_path> /models/llama-cpp/current-{coder,reasoner}.gguf`
- `sudo tee /etc/systemd/system/llm-{coder,reasoner}.service`
- `sudo sed -i <pattern> /home/charles/litellm_config.yaml`

The existing sudoers file likely only covers `systemctl start/stop/restart` for the service units but is missing `daemon-reload`, `ln`, `tee`, and `sed`.

**Change:** Add precise NOPASSWD rules to `/etc/sudoers.d/dc1-portal`:

```
# Model switching — symlink management
# Note: GGUF files are stored flat in /models/huggingface/hub/ (no subdirectories).
# The portal validates model existence before calling ln, so the glob is safe.
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf /models/huggingface/hub/* /models/llama-cpp/current-coder.gguf
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf /models/huggingface/hub/* /models/llama-cpp/current-reasoner.gguf

# Model switching — service file rewrite
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-reasoner.service

# Model switching — LiteLLM config update
# Accepted risk: allows any sed -i expression against this one file.
# The file is not security-sensitive (model aliases only) and the portal
# constructs the sed pattern programmatically from validated model names.
charles ALL=(ALL) NOPASSWD: /usr/bin/sed -i * /home/charles/litellm_config.yaml

# Systemd control
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl daemon-reload
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start kopia-backup.service

# Drive health checks (used by /api/panel/drives)
charles ALL=(ALL) NOPASSWD: /usr/sbin/smartctl -H *
```

**Note:** The existing sudoers file must be read first (requires root) to avoid duplicating rules. The implementation step will `sudo cat` it, diff, and append only what's missing. If the file does not exist, create it fresh.

**Validation:** After updating, run `sudo visudo -c -f /etc/sudoers.d/dc1-portal` to syntax-check, then `sudo -l -U charles` to verify all commands are listed as NOPASSWD.

---

## Fix 3: LLM Submenu Split

**Current:** `menu_llm()` in `/usr/local/bin/dc1-menu` is a single loop with 29 menu items across 6 labeled sections (Control, Monitor, Models, Testing, Maintenance, Reference).

**Change:** Extract each section into its own function and make `menu_llm()` a navigation screen:

```
menu_llm()  — LLM Stack main screen
  Status header (service status + loaded model names)
  1) Control        → menu_llm_control()
  2) Monitor        → menu_llm_monitor()
  3) Models         → menu_llm_models()
  4) Testing        → menu_llm_testing()
  5) Maintenance    → menu_llm_maintenance()
  6) Reference      → menu_llm_reference()
  0) Back

menu_llm_control()
  1) Start coder        5) Start both
  2) Stop coder         6) Stop both
  3) Start reasoner     7) Switch coder model
  4) Stop reasoner      8) Switch reasoner model
  9) Start Unsloth Studio
  10) Stop Unsloth Studio
  0) Back

menu_llm_monitor()
  1) Live GPU monitor
  2) Tail coder logs
  3) Tail reasoner logs
  4) Tail LiteLLM logs
  5) Show LiteLLM model list
  0) Back

menu_llm_models()
  1) Download model from HuggingFace
  2) List downloaded models + sizes
  0) Back

menu_llm_testing()
  1) Run quality test suite
  2) Run MCP connectivity test
  3) Benchmark coder model
  4) GPU health
  0) Back

menu_llm_maintenance()
  1) Restart LiteLLM
  2) Rebuild llama.cpp
  3) Show LiteLLM Prometheus metrics
  4) Disk usage /models
  0) Back

menu_llm_reference()
  1) Services & ports reference
  2) GPU assignment reference
  3) LiteLLM config
  4) File & directory layout
  0) Back
```

Each sub-submenu follows the same pattern: clear screen, header, numbered options, `read` prompt, `case` dispatch, `while true` loop with `0) return`.

**File changed:** `/usr/local/bin/dc1-menu`

---

## Fix 4: Model Name in Text Menu Status Header

**Current:** The `menu_llm()` status header shows:
```
  Coder  (llm-coder):          active
  Reasoner (llm-reasoner):     inactive
```

**Change:** When the service is active, append the loaded model name queried via `get_model_name`:
```
  Coder  (llm-coder):          active → Qwen3-Coder-Next-80B-Q4_K_M
  Reasoner (llm-reasoner):     inactive
```

Implementation: After getting `coder_s`/`reasoner_s`, if status is "active", call `get_model_name` with the appropriate port and append to the display line.

**Note:** The existing `get_model_name` bash function returns the raw model `id` from llama.cpp's `/v1/models` endpoint, which may be a full file path. The function must be updated to strip the path prefix and `.gguf` suffix using `basename` and parameter expansion so the display is clean (e.g., `Qwen3-Coder-Next-80B-Q4_K_M` not `/models/huggingface/hub/Qwen3-Coder-Next-80B-Q4_K_M.gguf`).

**Note:** `show_dashboard_status()` (the main menu's status display) already has this model-name-on-active behavior. Fix 4 adds the same to the LLM submenu's own status header.

The `switch_model()` function already shows "Currently loaded" via `get_model_name` — no change needed there beyond the output cleanup above.

**File changed:** `/usr/local/bin/dc1-menu` (within the new `menu_llm()` status header)

---

## Fix 5: EST Time Conversion

**Current:**
- `_kopia_last_backup()` parses UTC timestamps from log files and appends " UTC"
- `panel_system` uses `psutil.boot_time()` and `time.time()` (system local time, likely UTC on this server)
- No explicit timezone handling anywhere in the portal

**Change:** Use `zoneinfo.ZoneInfo("America/New_York")` to convert all displayed timestamps to Eastern time.

**`_kopia_last_backup()`:**
```python
from datetime import datetime, timezone
from zoneinfo import ZoneInfo

# Parse the UTC timestamp from the log
dt_utc = datetime.strptime(ts_raw, "%Y-%m-%dT%H:%M:%S").replace(tzinfo=timezone.utc)
dt_est = dt_utc.astimezone(ZoneInfo("America/New_York"))
tz_label = dt_est.strftime("%Z")  # "EST" or "EDT"
return dt_est.strftime("%Y-%m-%d %H:%M:%S") + f" {tz_label}"
```

**`panel_system`:** The uptime display is relative (e.g., "3d 2h 15m") and doesn't need timezone conversion. No change needed there.

If any future endpoints return absolute timestamps, they should follow the same pattern: parse as UTC, convert to `America/New_York`, include the timezone label.

**File changed:** `/opt/dc1-portal/main.py`

---

## Files Changed (Summary)

| File | Fixes |
|------|-------|
| `/opt/dc1-portal/main.py` | 1 (API response), 5 (EST conversion) |
| `/opt/dc1-portal/templates/domain.html` | 1 (model picker modal HTML) |
| `/opt/dc1-portal/static/model-switch.js` | 1 (modal logic, filter, selection) |
| `/opt/dc1-portal/static/style.css` | 1 (modal styling) |
| `/etc/sudoers.d/dc1-portal` | 2 (NOPASSWD rules) |
| `/usr/local/bin/dc1-menu` | 3 (submenu split), 4 (model name display) |
| `/home/charles/projects/unsloth/tests/test_portal.py` | 1 (update test for new API response shape) |

---

## Testing

- **Fix 1:** Load `/domain/llm`, click "Switch Model", verify modal shows all models with sizes and filter works. Select a model and verify switch-progress modal activates. Run `pytest tests/test_portal.py` for API response shape.
- **Fix 2:** Run `sudo -l -U charles` to verify all NOPASSWD commands. Attempt model switch from web UI end-to-end.
- **Fix 3:** SSH to dc1, run `dc1-menu`, navigate to LLM > each sub-submenu. Verify all items fit on screen.
- **Fix 4:** With coder active, verify LLM main screen shows model name. With reasoner stopped, verify it shows only "inactive".
- **Fix 5:** Verify Kopia last backup timestamp shows EST/EDT. Check any other absolute timestamps in the portal.

---

## Implementation Order

Fix 2 (sudoers) must be applied before Fix 1 (model picker modal) can be tested end-to-end, since model switching requires the sudo rules. Fixes 3+4 (text menu) are independent of the web UI fixes and can be done in parallel. Fix 5 (EST) is independent of all others.

Recommended order: **2 → 5 → 1 → 3+4** (or 3+4 in parallel with 1).
