# Portal & Menu LLM Fixes — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix 5 issues across dc1-portal web UI and dc1-menu text menu: model selector modal, sudoers rules, LLM submenu split, model name display, and EST time conversion.

**Architecture:** Targeted fixes to existing FastAPI portal and bash menu. No new services or dependencies. Changes span Python backend, JS/HTML/CSS frontend, bash script, and sudoers config.

**Tech Stack:** Python 3 (FastAPI, zoneinfo), vanilla JS, bash, sudoers

**Spec:** `docs/superpowers/specs/2026-03-25-portal-llm-fixes-design.md`

---

## File Map

| File | Responsibility | Tasks |
|------|---------------|-------|
| `/opt/dc1-portal/main.py` | API endpoint changes (model list response shape, EST conversion) | 1, 4 |
| `/opt/dc1-portal/static/model-switch.js` | Model picker modal JS logic, filter, selection | 2 |
| `/opt/dc1-portal/templates/domain.html` | Replace `<select>` with picker button, add modal HTML | 2 |
| `/opt/dc1-portal/static/style.css` | Model picker modal styling | 2 |
| `/etc/sudoers.d/dc1-portal` | NOPASSWD rules for model switching commands | 3 |
| `/usr/local/bin/dc1-menu` | LLM submenu split, model name display, get_model_name cleanup | 5 |
| `tests/test_portal.py` | Update test for new API response shape, add EST test | 1, 4 |

---

### Task 1: Update `/api/models/available` to return file sizes

**Files:**
- Modify: `/opt/dc1-portal/main.py:549-560`
- Modify: `tests/test_portal.py:319-338`

- [ ] **Step 1: Write the failing test for new response shape**

In `tests/test_portal.py`, update `test_models_available_returns_model_list` to expect the new object shape:

```python
def test_models_available_returns_model_list(client, tmp_path, monkeypatch):
    import main as main_mod, pathlib

    hub = tmp_path / "hub"
    hub.mkdir()
    (hub / "ModelA.gguf").write_bytes(b"\x00" * (1024 * 1024 * 100))  # 100MB
    (hub / "ModelB.gguf").write_bytes(b"\x00" * (1024 * 1024 * 200))  # 200MB

    monkeypatch.setattr(main_mod, "MODELS_HUB", hub)
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_CODER",
                        hub / "ModelA.gguf")
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_REASONER",
                        hub / "ModelB.gguf")

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/models/available", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    # Models should be list of objects with name and size_gb
    assert isinstance(data["models"], list)
    assert all("name" in m and "size_gb" in m for m in data["models"])
    names = {m["name"] for m in data["models"]}
    assert names == {"ModelA.gguf", "ModelB.gguf"}
    assert "active" in data
    # Verify size is computed (100MB = 0.1 GB)
    model_a = next(m for m in data["models"] if m["name"] == "ModelA.gguf")
    assert model_a["size_gb"] == 0.1
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/test_portal.py::test_models_available_returns_model_list -v`
Expected: FAIL — current endpoint returns flat string list, not objects.

- [ ] **Step 3: Update the endpoint in main.py**

In `/opt/dc1-portal/main.py`, replace the `models_available` function:

```python
@app.get("/api/models/available")
async def models_available(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    models = sorted(
        (
            {"name": p.name, "size_gb": round(p.stat().st_size / (1024**3), 1)}
            for p in MODELS_HUB.glob("*.gguf")
        ),
        key=lambda m: m["name"],
    )
    return {
        "models": models,
        "active": {
            "coder": _active_model(MODELS_SYMLINK_CODER),
            "reasoner": _active_model(MODELS_SYMLINK_REASONER),
        },
    }
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pytest tests/test_portal.py::test_models_available_returns_model_list -v`
Expected: PASS

- [ ] **Step 5: Run full test suite to check for regressions**

Run: `pytest tests/test_portal.py -v`
Expected: All tests pass. The `test_models_available_requires_auth` test does not depend on response shape, so it should still pass.

- [ ] **Step 6: Commit**

```bash
git add /opt/dc1-portal/main.py tests/test_portal.py
git commit -m "feat(portal): return model file sizes from /api/models/available"
```

---

### Task 2: Build model picker modal in web UI

**Files:**
- Modify: `/opt/dc1-portal/templates/domain.html:26-34`
- Modify: `/opt/dc1-portal/static/model-switch.js` (full rewrite of dropdown logic)
- Modify: `/opt/dc1-portal/static/style.css` (append modal styles)
- Modify: `/opt/dc1-portal/templates/base.html:28-35` (add picker modal alongside switch modal)

- [ ] **Step 1: Add model-picker modal HTML to base.html**

In `/opt/dc1-portal/templates/base.html`, add the model-picker modal right before the existing switch modal (line 28):

```html
  <!-- Model picker modal (used on LLM domain tab) -->
  <div id="picker-modal" class="modal hidden">
    <div class="modal-box picker-box">
      <h3 id="picker-title">Select Model</h3>
      <input type="text" id="picker-filter" placeholder="Filter models..." class="picker-filter" autocomplete="off">
      <div id="picker-list" class="picker-list"></div>
      <div class="picker-actions">
        <button id="picker-switch" class="btn-switch" disabled>Select a model</button>
        <button id="picker-cancel" class="btn-logs" onclick="closeModelPicker()">Cancel</button>
      </div>
    </div>
  </div>
```

- [ ] **Step 2: Replace `<select>` with picker button in domain.html**

In `/opt/dc1-portal/templates/domain.html`, replace the model-switch div (lines 27-34):

```html
    {% if svc.id in ('llm-coder', 'llm-reasoner') %}
    <div class="card-model-switch">
      <button onclick="openModelPicker('{{ svc.id }}', '{{ 'coder' if svc.id == 'llm-coder' else 'reasoner' }}')"
              class="btn-switch">Switch Model</button>
    </div>
    {% endif %}
```

- [ ] **Step 3: Add model picker CSS to style.css**

Append to `/opt/dc1-portal/static/style.css`:

```css
/* ── Model picker modal ──────────────────────────────────────────── */
.picker-box { min-width: 500px; max-width: 700px; width: 90%; max-height: 80vh;
              display: flex; flex-direction: column; }
.picker-filter { width: 100%; padding: 8px 10px; background: var(--bg); border: 1px solid var(--border);
                 color: var(--text); border-radius: 4px; margin-bottom: 12px; font-size: 13px; }
.picker-list { flex: 1; overflow-y: auto; max-height: 50vh; border: 1px solid var(--border);
               border-radius: 4px; margin-bottom: 12px; }
.picker-row { display: flex; justify-content: space-between; align-items: center;
              padding: 10px 14px; cursor: pointer; border-bottom: 1px solid var(--border); }
.picker-row:last-child { border-bottom: none; }
.picker-row:hover { background: var(--border); }
.picker-row.selected { background: #1f6feb33; border-left: 3px solid var(--accent); }
.picker-row.active-model { }
.picker-name { color: var(--text); font-size: 13px; font-weight: 500; }
.picker-meta { display: flex; gap: 10px; align-items: center; }
.picker-size { color: var(--muted); font-size: 11px; }
.picker-badge { background: var(--green); color: #fff; font-size: 10px; padding: 1px 6px;
                border-radius: 3px; font-weight: bold; }
.picker-actions { display: flex; gap: 8px; justify-content: flex-end; }
.picker-actions .btn-switch:disabled { opacity: 0.5; cursor: default; }
.picker-empty { color: var(--muted); padding: 20px; text-align: center; font-style: italic; }
```

- [ ] **Step 4: Rewrite model-switch.js with picker logic**

Replace the contents of `/opt/dc1-portal/static/model-switch.js`:

```javascript
// model-switch.js — Model picker modal + switch progress for dc1-portal

const SWITCH_STEPS = [
  'Stopping service',
  'Updating symlink',
  'Detecting model profile',
  'Rewriting service file',
  'Updating LiteLLM config',
  'Reloading systemd and starting service',
  'Restarting LiteLLM',
];

let pickerState = { serviceId: null, role: null, models: [], selected: null };

// ── Model Picker ─────────────────────────────────────────────────────

async function openModelPicker(serviceId, role) {
  pickerState.serviceId = serviceId;
  pickerState.role = role;
  pickerState.selected = null;

  const title = document.getElementById('picker-title');
  title.textContent = 'Switch ' + role.charAt(0).toUpperCase() + role.slice(1) + ' Model';

  const switchBtn = document.getElementById('picker-switch');
  switchBtn.textContent = 'Select a model';
  switchBtn.disabled = true;
  switchBtn.onclick = null;

  const filter = document.getElementById('picker-filter');
  filter.value = '';

  document.getElementById('picker-modal').classList.remove('hidden');

  // Fetch models
  try {
    const resp = await fetch('/api/models/available');
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const data = await resp.json();
    pickerState.models = data.models;
    const active = data.active[role] || '';
    renderPickerList('', active);
    filter.focus();
    filter.oninput = () => renderPickerList(filter.value, active);
  } catch (e) {
    document.getElementById('picker-list').innerHTML =
      '<div class="picker-empty">Failed to load models: ' + e.message + '</div>';
  }
}

function renderPickerList(filterText, activeModel) {
  const list = document.getElementById('picker-list');
  const lower = filterText.toLowerCase();
  const filtered = pickerState.models.filter(m =>
    m.name.toLowerCase().includes(lower)
  );

  if (filtered.length === 0) {
    list.innerHTML = '<div class="picker-empty">No models match filter</div>';
    return;
  }

  list.innerHTML = filtered.map(m => {
    const displayName = m.name.replace(/\.gguf$/i, '');
    const isActive = m.name === activeModel;
    const isSelected = m.name === pickerState.selected;
    const classes = ['picker-row'];
    if (isSelected) classes.push('selected');
    if (isActive) classes.push('active-model');
    return '<div class="' + classes.join(' ') + '" data-model="' + m.name + '" onclick="selectPickerModel(\'' + m.name.replace(/'/g, "\\'") + '\')">' +
      '<span class="picker-name">' + displayName + '</span>' +
      '<span class="picker-meta">' +
        '<span class="picker-size">' + m.size_gb + ' GB</span>' +
        (isActive ? '<span class="picker-badge">active</span>' : '') +
      '</span>' +
    '</div>';
  }).join('');
}

function selectPickerModel(modelName) {
  pickerState.selected = modelName;
  const active = pickerState.models.find(m => m.name === modelName);
  const displayName = modelName.replace(/\.gguf$/i, '');

  // Re-render to update selection highlight
  const rows = document.querySelectorAll('.picker-row');
  rows.forEach(row => {
    row.classList.toggle('selected', row.dataset.model === modelName);
  });

  const switchBtn = document.getElementById('picker-switch');
  switchBtn.textContent = 'Switch to ' + displayName;
  switchBtn.disabled = false;
  switchBtn.onclick = () => {
    closeModelPicker();
    openSwitchModal(pickerState.serviceId, pickerState.role, modelName);
  };
}

function closeModelPicker() {
  document.getElementById('picker-modal').classList.add('hidden');
}

// ── Switch Progress Modal ────────────────────────────────────────────

function closeSwitchModal() {
  document.getElementById('switch-modal').classList.add('hidden');
}

function openSwitchModal(serviceId, role, model) {
  if (!model) { alert('No model selected'); return; }

  // Reset modal
  const stepsList = document.getElementById('switch-steps');
  stepsList.innerHTML = SWITCH_STEPS.map((s, i) =>
    '<li id="step-' + (i+1) + '"><span class="step-dot">○</span> ' + s + '</li>'
  ).join('');
  const result = document.getElementById('switch-result');
  result.textContent = '';
  result.style.color = '';
  document.getElementById('switch-close').classList.add('hidden');
  document.getElementById('switch-modal').classList.remove('hidden');

  const url = '/api/service/' + serviceId + '/switch-model?model=' + encodeURIComponent(model);
  fetch(url, { method: 'POST' }).then(async resp => {
    if (!resp.ok) {
      result.textContent = 'Error: HTTP ' + resp.status;
      result.style.color = 'var(--red)';
      document.getElementById('switch-close').classList.remove('hidden');
      return;
    }
    const reader = resp.body.getReader();
    const decoder = new TextDecoder();
    let buf = '';

    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      buf += decoder.decode(value, { stream: true });
      const lines = buf.split('\n');
      buf = lines.pop();
      for (const line of lines) {
        if (!line.startsWith('data: ')) continue;
        let event;
        try { event = JSON.parse(line.slice(6)); } catch { continue; }

        if (event.step) {
          for (let i = 1; i < event.step; i++) {
            const el = document.getElementById('step-' + i);
            if (el && !el.classList.contains('step-done')) {
              el.className = 'step-done';
              el.querySelector('.step-dot').textContent = '✓';
            }
          }
          const el = document.getElementById('step-' + event.step);
          if (el) {
            el.className = 'step-active';
            el.querySelector('.step-dot').textContent = '◌';
            if (event.msg) {
              el.childNodes[1].textContent = ' ' + event.msg;
            }
          }
        }

        if (event.error) {
          const el = document.getElementById('step-' + event.step);
          if (el) { el.className = 'step-error'; el.querySelector('.step-dot').textContent = '✗'; }
          result.textContent = 'Switch failed: ' + (event.detail || 'unknown error');
          result.style.color = 'var(--red)';
          document.getElementById('switch-close').classList.remove('hidden');
          return;
        }

        if (event.done) {
          for (let i = 1; i <= 7; i++) {
            const el = document.getElementById('step-' + i);
            if (el) { el.className = 'step-done'; el.querySelector('.step-dot').textContent = '✓'; }
          }
          result.textContent = 'Model loaded successfully';
          result.style.color = 'var(--green)';
          document.getElementById('switch-close').classList.remove('hidden');
          setTimeout(closeSwitchModal, 3000);
        }
      }
    }
  }).catch(e => {
    document.getElementById('switch-result').textContent = 'Connection error: ' + e.message;
    document.getElementById('switch-close').classList.remove('hidden');
  });
}
```

Note: The old `populateModelDropdowns()` function and the `DOMContentLoaded` listener at the bottom are removed since there is no longer a `<select>` to populate.

- [ ] **Step 5: Manually verify in browser**

Open `http://dc1.seabryd.local:8500/domain/llm` in a browser. Verify:
1. Each LLM service card shows a "Switch Model" button (no dropdown)
2. Clicking "Switch Model" opens a modal with all models listed
3. Each model row shows name (no `.gguf` suffix), size in GB, and "active" badge for the loaded model
4. The filter input narrows the list as you type
5. Clicking a model highlights it and enables the "Switch to [name]" button
6. Clicking "Cancel" closes the modal without action

**Note:** Do NOT test the actual model switch at this point — the sudoers rules (Task 3) must be applied first. Only verify the modal UI opens, displays, filters, and closes correctly.

- [ ] **Step 6: Commit**

```bash
git add /opt/dc1-portal/templates/base.html /opt/dc1-portal/templates/domain.html \
        /opt/dc1-portal/static/model-switch.js /opt/dc1-portal/static/style.css
git commit -m "feat(portal): replace model dropdown with searchable picker modal"
```

---

### Task 3: Fix sudoers rules for model switching

**Files:**
- Modify: `/etc/sudoers.d/dc1-portal`

This task requires interactive root access. The implementer should write a script to disk and have the user run it.

- [ ] **Step 1: Write the sudoers update script**

Create `/tmp/fix-sudoers.sh`:

```bash
#!/bin/bash
# fix-sudoers.sh — Update dc1-portal sudoers rules for model switching
set -euo pipefail

SUDOERS_FILE="/etc/sudoers.d/dc1-portal"

# Read existing file if it exists
if [[ -f "$SUDOERS_FILE" ]]; then
    echo "Current sudoers rules:"
    cat "$SUDOERS_FILE"
    echo ""
    echo "---"
fi

# Write the complete ruleset
cat > /tmp/dc1-portal-sudoers << 'EOF'
# dc1-portal — NOPASSWD rules for portal and menu service control
# Managed by SeaBryd AI Stack. Do not edit manually.

# Model switching — symlink management
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf /models/huggingface/hub/* /models/llama-cpp/current-coder.gguf
charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf /models/huggingface/hub/* /models/llama-cpp/current-reasoner.gguf

# Model switching — service file rewrite
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-reasoner.service

# Model switching — LiteLLM config update
charles ALL=(ALL) NOPASSWD: /usr/bin/sed -i * /home/charles/litellm_config.yaml

# Systemd control — LLM services
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart llm-coder.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart llm-reasoner.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl daemon-reload

# Systemd control — LiteLLM
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop litellm.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart litellm.service

# Systemd control — Kopia
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start kopia-backup.service

# Systemd control — Portal
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start dc1-portal.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop dc1-portal.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl restart dc1-portal.service

# Systemd control — Jellyfin
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start jellyfin.service
charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl stop jellyfin.service

# Drive health checks
charles ALL=(ALL) NOPASSWD: /usr/sbin/smartctl -H *
EOF

# Syntax-check before installing
if ! visudo -c -f /tmp/dc1-portal-sudoers; then
    echo "ERROR: sudoers syntax check failed. Not installing."
    exit 1
fi

# Install
cp /tmp/dc1-portal-sudoers "$SUDOERS_FILE"
chmod 440 "$SUDOERS_FILE"
chown root:root "$SUDOERS_FILE"
rm /tmp/dc1-portal-sudoers

echo ""
echo "Installed sudoers rules to $SUDOERS_FILE"
echo ""
echo "Verification:"
sudo -l -U charles 2>/dev/null | grep NOPASSWD | head -30
echo ""
echo "Done."
```

- [ ] **Step 2: Instruct user to run the script**

Tell user: `sudo bash /tmp/fix-sudoers.sh`

- [ ] **Step 3: Verify sudoers work**

Run: `sudo -n systemctl daemon-reload` (should succeed without password prompt)
Run: `sudo -n ln -sf /models/huggingface/hub/test /models/llama-cpp/current-coder.gguf` (test, then revert)

- [ ] **Step 4: Commit (no file to commit — sudoers is outside repo)**

No git commit needed. The sudoers file lives at `/etc/sudoers.d/dc1-portal` which is outside the repo.

---

### Task 4: Convert Kopia timestamps to EST

**Files:**
- Modify: `/opt/dc1-portal/main.py:1-11` (add imports)
- Modify: `/opt/dc1-portal/main.py:47-65` (rewrite `_kopia_last_backup`)
- Modify: `tests/test_portal.py` (add EST conversion test)

- [ ] **Step 1: Write the failing test for EST conversion**

Add to `tests/test_portal.py`:

```python
def test_kopia_last_backup_returns_est(tmp_path, monkeypatch):
    """_kopia_last_backup should convert UTC log timestamps to Eastern time."""
    import main as main_mod
    import pathlib

    log_dir = tmp_path / ".cache" / "kopia" / "cli-logs"
    log_dir.mkdir(parents=True)

    # Write a fake log with a known UTC timestamp
    # 2026-03-24T15:18:35Z UTC = 2026-03-24 11:18:35 EDT (DST active in March)
    log_file = log_dir / "20260324T151835Z-snapshot-create.0.log"
    log_file.write_text(
        "2026-03-24T15:18:35.287034Z INFO kopia/cli Created snapshot with root abc123\n"
    )

    monkeypatch.setattr(pathlib.Path, "home", lambda: tmp_path)

    result = main_mod._kopia_last_backup()
    assert result is not None
    assert "EDT" in result or "EST" in result
    assert "UTC" not in result
    # 15:18 UTC -> 11:18 EDT
    assert "11:18:35" in result
```

- [ ] **Step 2: Run test to verify it fails**

Run: `pytest tests/test_portal.py::test_kopia_last_backup_returns_est -v`
Expected: FAIL — current code appends "UTC", does no timezone conversion.

- [ ] **Step 3: Update `_kopia_last_backup` in main.py**

Add these imports at the top of `/opt/dc1-portal/main.py` (after `import time`):

```python
from datetime import datetime, timezone
from zoneinfo import ZoneInfo
```

Then replace the `_kopia_last_backup` function:

```python
DISPLAY_TZ = ZoneInfo("America/New_York")


def _kopia_last_backup() -> str | None:
    """Return a human-readable timestamp of the most recent completed Kopia snapshot, in Eastern time."""
    log_dir = pathlib.Path.home() / ".cache/kopia/cli-logs"
    logs = sorted(glob.glob(str(log_dir / "*-snapshot-create.0.log")), reverse=True)
    for log_path in logs[:10]:
        try:
            with open(log_path) as f:
                last_match = None
                for line in f:
                    if "Created snapshot with root" in line:
                        last_match = line
                if last_match:
                    ts_raw = last_match.split("Z")[0]  # "2026-03-24T15:18:35.287034"
                    ts_clean = ts_raw.split(".")[0]     # "2026-03-24T15:18:35"
                    dt_utc = datetime.strptime(ts_clean, "%Y-%m-%dT%H:%M:%S").replace(
                        tzinfo=timezone.utc
                    )
                    dt_local = dt_utc.astimezone(DISPLAY_TZ)
                    tz_label = dt_local.strftime("%Z")  # "EST" or "EDT"
                    return dt_local.strftime("%Y-%m-%d %H:%M:%S") + f" {tz_label}"
        except Exception:
            continue
    return None
```

- [ ] **Step 4: Run test to verify it passes**

Run: `pytest tests/test_portal.py::test_kopia_last_backup_returns_est -v`
Expected: PASS

- [ ] **Step 5: Run full test suite**

Run: `pytest tests/test_portal.py -v`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add /opt/dc1-portal/main.py tests/test_portal.py
git commit -m "fix(portal): convert Kopia backup timestamps to Eastern time"
```

---

### Task 5: Split LLM submenu and add model name display in dc1-menu

**Files:**
- Modify: `/usr/local/bin/dc1-menu:50-67` (update `get_model_name` to strip path/suffix)
- Modify: `/usr/local/bin/dc1-menu:337-507` (replace `menu_llm` with split sub-submenus)

- [ ] **Step 1: Update `get_model_name` to return clean names**

In `/usr/local/bin/dc1-menu`, replace the `get_model_name` function (lines 57-67):

```bash
get_model_name() {
    local PORT=$1
    local RAW
    RAW=$(curl -sf --max-time 1 "http://localhost:${PORT}/v1/models" 2>/dev/null \
    | python3 -c "
import sys,json
try:
    d=json.load(sys.stdin)
    print(d['data'][0]['id'])
except:
    print('')" 2>/dev/null || echo "")
    # Strip path prefix and .gguf suffix for display
    RAW=$(basename "$RAW")
    echo "${RAW%.gguf}"
}
```

- [ ] **Step 2: Replace `menu_llm` with navigation screen + sub-submenus**

Replace the entire `menu_llm()` function (lines 337-507 of `/usr/local/bin/dc1-menu`) with:

```bash
# ── LLM Status Header ─────────────────────────────────────────────────────
show_llm_status() {
    local coder_s reasoner_s litellm_s webui_s coder_m reasoner_m
    coder_s=$(systemctl is-active llm-coder 2>/dev/null || echo "inactive")
    reasoner_s=$(systemctl is-active llm-reasoner 2>/dev/null || echo "inactive")
    litellm_s=$(systemctl is-active litellm 2>/dev/null || echo "inactive")
    webui_s=$(curl -sf --max-time 1 http://localhost:3000 > /dev/null 2>&1 && echo "running" || echo "stopped")

    coder_m=""
    [[ "$coder_s" == "active" ]] && coder_m=" → $(get_model_name 8080)"
    reasoner_m=""
    [[ "$reasoner_s" == "active" ]] && reasoner_m=" → $(get_model_name 8081)"

    printf "  %-28s %s%s\n" "Coder  (llm-coder):"    "$coder_s" "$coder_m"
    printf "  %-28s %s%s\n" "Reasoner (llm-reasoner):" "$reasoner_s" "$reasoner_m"
    printf "  %-28s %s\n" "LiteLLM:"               "$litellm_s"
    printf "  %-28s %s\n" "Open WebUI:"            "$webui_s"
    echo ""
}

# ── LLM Control Submenu ───────────────────────────────────────────────────
menu_llm_control() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Control"
        echo "  ════════════════════════════════"
        echo ""
        show_llm_status
        echo "  1)  Start coder server"
        echo "  2)  Stop coder server"
        echo "  3)  Start reasoner server"
        echo "  4)  Stop reasoner server"
        echo "  5)  Start both servers"
        echo "  6)  Stop both servers"
        echo "  7)  Switch coder model"
        echo "  8)  Switch reasoner model"
        echo "  9)  Start Unsloth Studio"
        echo " 10)  Stop Unsloth Studio"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  sudo systemctl start llm-coder ;;
            2)  sudo systemctl stop llm-coder ;;
            3)  sudo systemctl start llm-reasoner ;;
            4)  sudo systemctl stop llm-reasoner ;;
            5)  sudo systemctl start llm-coder llm-reasoner ;;
            6)  sudo systemctl stop llm-coder llm-reasoner ;;
            7)  switch_model "coder" ;;
            8)  switch_model "reasoner" ;;
            9)  echo ""
                if sudo systemctl is-active --quiet llm-coder || \
                   sudo systemctl is-active --quiet llm-reasoner; then
                    echo "  Inference services are running. Studio claims ALL GPUs — stopping both."
                    read -rp "  Proceed? [y/N]: " CONFIRM
                    [[ "$CONFIRM" == "y" || "$CONFIRM" == "Y" ]] || continue
                    sudo systemctl stop llm-coder llm-reasoner
                    echo "  Services stopped."
                fi
                docker compose -f "$STACK_DIR/docker-compose.yml" up -d unsloth-studio ;;
           10)  docker compose -f "$STACK_DIR/docker-compose.yml" stop unsloth-studio ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Monitor Submenu ──────────────────────────────────────────────────
menu_llm_monitor() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Monitor"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  Live GPU monitor"
        echo "  2)  Tail coder logs"
        echo "  3)  Tail reasoner logs"
        echo "  4)  Tail LiteLLM logs"
        echo "  5)  Show LiteLLM model list"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  nvitop ;;
            2)  journalctl -u llm-coder -f ;;
            3)  journalctl -u llm-reasoner -f ;;
            4)  journalctl -u litellm -f ;;
            5)  curl -s http://localhost:4000/v1/models \
                    -H "Authorization: Bearer $MASTER_KEY" \
                    | python3 -m json.tool
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Models Submenu ───────────────────────────────────────────────────
menu_llm_models() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Models"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  Download model from HuggingFace"
        echo "  2)  List downloaded models + sizes"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  download_model_prompt
                read -rp "  Press Enter..." ;;
            2)  echo ""
                find "$HUB" -name '*.gguf' -type f | sort | while read -r f; do
                    printf "  %-70s %s\n" "$(realpath --relative-to="$HUB" "$f")" "$(du -sh "$f" | cut -f1)"
                done
                echo "  Total: $(du -sh "$HUB" | cut -f1)"
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Testing Submenu ──────────────────────────────────────────────────
menu_llm_testing() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Testing"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  Run quality test suite"
        echo "  2)  Run MCP connectivity test"
        echo "  3)  Benchmark coder model"
        echo "  4)  GPU health"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  echo "  Which server? 1=coder(:8080) 2=reasoner(:8081)"
                read -rp "  Choice: " SRV
                [[ "$SRV" == "1" ]] && run_quality_tests 8080 "coder" \
                                     || run_quality_tests 8081 "reasoner"
                read -rp "  Press Enter..." ;;
            2)  run_mcp_test
                read -rp "  Press Enter..." ;;
            3)  run_benchmark
                read -rp "  Press Enter..." ;;
            4)  nvidia-smi -q
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Maintenance Submenu ──────────────────────────────────────────────
menu_llm_maintenance() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Maintenance"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  Restart LiteLLM"
        echo "  2)  Rebuild llama.cpp"
        echo "  3)  Show LiteLLM Prometheus metrics"
        echo "  4)  Disk usage /models"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  sudo systemctl restart litellm; sleep 2 ;;
            2)  echo "  Rebuilding llama.cpp..."
                sudo cmake --build /models/llama-cpp/src/llama.cpp/build \
                    --config Release -j"$(nproc)"
                read -rp "  Press Enter..." ;;
            3)  curl -s http://localhost:4000/metrics | head -50
                read -rp "  Press Enter..." ;;
            4)  echo ""; df -h /models; echo ""
                du -sh "$HUB"/*.gguf 2>/dev/null | sort -k2
                echo "  Total hub: $(du -sh "$HUB" | cut -f1)"
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Reference Submenu ────────────────────────────────────────────────
menu_llm_reference() {
    while true; do
        clear
        echo ""
        echo "  LLM Stack — Reference"
        echo "  ════════════════════════════════"
        echo ""
        echo "  1)  Services & ports reference"
        echo "  2)  GPU assignment reference"
        echo "  3)  LiteLLM config"
        echo "  4)  File & directory layout"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " C
        case "$C" in
            1)  echo ""
                while IFS= read -r ID; do
                    local SVC_NAME SVC_PORT SVC_ENABLED SVC_UNIT
                    SVC_NAME=$(yaml_get "$ID" name)
                    SVC_PORT=$(yaml_get "$ID" port)
                    SVC_ENABLED=$(yaml_get "$ID" enabled_at_boot)
                    SVC_UNIT=$(yaml_get "$ID" unit)
                    printf "  %-30s %-8s %-12s %s\n" \
                        "$SVC_NAME" "${SVC_PORT:-—}" "${SVC_ENABLED:-—}" "${SVC_UNIT:-docker}"
                done < <(yaml_ids)
                read -rp "  Press Enter..." ;;
            2)  echo ""
                printf "  %-20s %-22s %s\n" "Slot" "nvidia-smi GPUs" "Purpose"
                printf "  %-20s %-22s %s\n" "Coder server"    "GPU 1, GPU 2 (PCIE)" "Qwen3-Coder-Next"
                printf "  %-20s %-22s %s\n" "Reasoner server" "GPU 3, GPU 4 (SXM2)" "Reasoning model"
                printf "  %-20s %-22s %s\n" "Excluded"        "GPU 0 (GTX 1080)"    "Display only"
                echo ""
                read -rp "  Press Enter..." ;;
            3)  echo ""; cat "$LITELLM_CONFIG"
                read -rp "  Press Enter..." ;;
            4)  echo ""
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
                echo "  /usr/local/bin/dc1-menu"
                echo "  /etc/systemd/system/llm-coder.service"
                echo "  /etc/systemd/system/llm-reasoner.service"
                echo ""
                read -rp "  Press Enter..." ;;
            0)  return ;;
            *)  echo "  Invalid choice" ;;
        esac
    done
}

# ── LLM Main Navigation ──────────────────────────────────────────────────
menu_llm() {
    while true; do
        clear
        echo ""
        echo "════════════════════════════════════════"
        echo "  SeaBryd dc1 — LLM Stack"
        echo "════════════════════════════════════════"
        echo ""
        show_llm_status
        echo "  1)  Control"
        echo "  2)  Monitor"
        echo "  3)  Models"
        echo "  4)  Testing"
        echo "  5)  Maintenance"
        echo "  6)  Reference"
        echo "  0)  ← Back"
        echo ""
        read -rp "  Choice: " CHOICE
        case "$CHOICE" in
            1) menu_llm_control ;;
            2) menu_llm_monitor ;;
            3) menu_llm_models ;;
            4) menu_llm_testing ;;
            5) menu_llm_maintenance ;;
            6) menu_llm_reference ;;
            0) return ;;
            *) echo "  Invalid choice" ;;
        esac
    done
}
```

- [ ] **Step 3: Verify text menu manually**

SSH into dc1 and run `dc1-menu`. Navigate:
1. Main menu → "1) LLM Stack" — verify status header shows model names when active
2. LLM main → "1) Control" — verify all 10 items visible on screen
3. Press "0" to go back — verify you return to LLM main
4. Check each sub-submenu renders correctly and "0" returns to LLM main

- [ ] **Step 4: Commit**

```bash
git add /usr/local/bin/dc1-menu
git commit -m "fix(menu): split LLM submenu into sub-screens, show loaded model names"
```

---

### Task 6: End-to-end verification and portal restart

- [ ] **Step 1: Run full test suite**

Run: `pytest tests/test_portal.py -v`
Expected: All tests pass.

- [ ] **Step 2: Restart the portal service**

Tell user to run: `sudo systemctl restart dc1-portal`

- [ ] **Step 3: Verify all fixes in browser**

1. Open `http://dc1.seabryd.local:8500/domain/llm`
2. Verify model picker modal works (Fix 1)
3. Click "Switch to [model]" — verify switch completes without sudo errors (Fix 2)
4. Check Kopia backup info shows EST/EDT timestamp (Fix 5) — visible on backup domain tab
5. SSH and test dc1-menu LLM submenus (Fixes 3+4)

- [ ] **Step 4: Final commit if any adjustments needed**

Only if adjustments were made during verification.
