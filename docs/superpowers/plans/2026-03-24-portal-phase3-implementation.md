# dc1-portal Phase 3 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add SeaBryd Inc. branding, GPU/disk/system info panels, model switching with SSE progress, and Kopia backup-now to dc1-portal.

**Architecture:** Panel framework (`panels.js`) handles load-on-DOMContentLoaded + refresh-button for all info panels via `data-src` attributes. Backend adds 9 new authenticated endpoints in `main.py`. Model switching is a 7-step SSE stream ported from `dc1-menu`. Domain tabs (`/domain/llm`, `/domain/backup`, `/domain/system`) get domain-conditional panel sections in `domain.html`.

**Tech Stack:** FastAPI 0.115, Jinja2 templates, vanilla JS, psutil (new dep), asyncio subprocesses, httpx for health polling, SSE streaming.

---

## Domain/Tab Mapping (important — no "storage" tab exists)

| Domain URL | Panels added |
|---|---|
| `/domain/llm` | GPU Status, LiteLLM Models, Model Switch per LLM card |
| `/domain/backup` | Disk Usage, Drive Health, Run Backup Now button |
| `/domain/system` | System Resources, NFS/Samba Status |

---

## File Map

| File | Action | Purpose |
|---|---|---|
| `static/logo.png` | Create (copy) | SeaBryd logo asset |
| `requirements.txt` | Modify | Add `psutil==6.1.0` |
| `static/style.css` | Modify | Hero, nav-logo, panels, bars, drive/disk/sys/GPU rows, model-switch modal |
| `templates/base.html` | Modify | Logo in nav, load `panels.js` + `model-switch.js`, modal HTML |
| `templates/dashboard.html` | Modify | Hero banner section |
| `static/panels.js` | Create | Panel framework + all renderers |
| `static/model-switch.js` | Create | Dropdown population + SSE progress modal |
| `main.py` | Modify | Add `import json, yaml, psutil, Query`; 9 new endpoints + 2 helper functions |
| `templates/domain.html` | Modify | Model switch per LLM card; domain-conditional panel sections |
| `/etc/sudoers.d/dc1-portal` | Modify | New rules for tee, sed, ln, smartctl, kopia-backup |
| `tests/test_portal.py` | Modify | Tests for all 9 new endpoints |

---

## Task 1: Logo asset + psutil dependency

**Files:**
- Create: `/opt/dc1-portal/static/logo.png`
- Modify: `/opt/dc1-portal/requirements.txt`

- [ ] **Step 1: Copy logo to static directory**

```bash
sudo cp /home/charles/projects/unsloth/reference/seabryd_systems_logo.png \
        /opt/dc1-portal/static/logo.png
sudo chown charles:charles /opt/dc1-portal/static/logo.png
```

- [ ] **Step 2: Add psutil to requirements.txt**

In `/opt/dc1-portal/requirements.txt`, add after the last line:
```
psutil==6.1.0
```

- [ ] **Step 3: Install psutil**

```bash
/opt/dc1-portal/venv/bin/pip install psutil==6.1.0
```

Expected: `Successfully installed psutil-6.1.0`

- [ ] **Step 4: Verify logo is served**

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:8500/static/logo.png
```

Expected: `200` (portal must be running)

- [ ] **Step 5: Commit**

```bash
cd /home/charles/projects/unsloth
git add -A
git commit -m "feat: add SeaBryd logo asset and psutil dependency"
```

---

## Task 2: CSS styles

**Files:**
- Modify: `/opt/dc1-portal/static/style.css`

Append the following to the end of `/opt/dc1-portal/static/style.css`:

- [ ] **Step 1: Append all Phase 3 CSS**

```css
/* ── Hero (dashboard) ──────────────────────────────────────────────── */
.hero { display: flex; align-items: center; gap: 24px; padding: 24px 0 32px; }
.hero-logo { height: 180px; }
.hero-text { display: flex; flex-direction: column; gap: 6px; }
.hero-company { color: var(--accent); font-size: 2rem; font-weight: bold; }
.hero-subtitle { color: var(--muted); font-size: 1rem; }

/* ── Nav logo ──────────────────────────────────────────────────────── */
.nav-brand { display: flex; align-items: center; gap: 8px; color: var(--accent);
             font-weight: bold; margin-right: 8px; text-decoration: none; }
.nav-logo { height: 28px; }

/* ── Panel framework ───────────────────────────────────────────────── */
.panel-divider { border: none; border-top: 1px solid var(--border); margin: 28px 0 16px; }
.panels-grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(300px, 1fr)); gap: 12px; }
.panel { background: var(--surface); border: 1px solid var(--border); border-radius: 6px; }
.panel-header { display: flex; justify-content: space-between; align-items: center;
                padding: 8px 12px; border-bottom: 1px solid var(--border); }
.panel-title { font-size: 11px; font-weight: bold; color: var(--muted);
               text-transform: uppercase; letter-spacing: 0.06em; }
.btn-refresh { background: none; border: 1px solid var(--border); color: var(--accent);
               cursor: pointer; font-size: 14px; padding: 1px 8px; border-radius: 4px; }
.btn-refresh:hover { background: var(--border); }
.panel-body { padding: 12px; font-size: 12px; }
.panel-loading { color: var(--muted); }
.panel-error { color: var(--red); }
.panel-error a { color: var(--accent); }
.panel-empty { color: var(--muted); font-style: italic; }
.panel-list { list-style: none; padding: 0; }
.panel-list li { padding: 2px 0; }
.panel-section { margin-bottom: 10px; }
.panel-section strong { color: var(--muted); font-size: 11px; text-transform: uppercase;
                        display: block; margin-bottom: 4px; }

/* ── Bar charts ────────────────────────────────────────────────────── */
.bar-wrap { flex: 1; background: var(--border); border-radius: 2px; height: 6px; min-width: 60px; }
.bar { height: 100%; background: var(--accent); border-radius: 2px; }

/* ── GPU panel ─────────────────────────────────────────────────────── */
.gpu-row { margin-bottom: 10px; }
.gpu-name { color: var(--text); margin-bottom: 4px; font-weight: bold; }
.gpu-stats { display: flex; align-items: center; gap: 8px; flex-wrap: wrap; color: var(--muted); }

/* ── Disk panel ────────────────────────────────────────────────────── */
.disk-row { display: flex; align-items: center; gap: 8px; margin-bottom: 6px; }
.disk-mount { min-width: 70px; color: var(--text); }
.disk-info { color: var(--muted); white-space: nowrap; }

/* ── Drive health ──────────────────────────────────────────────────── */
.drive-row { display: flex; justify-content: space-between; align-items: center; padding: 3px 0; }
.drive-device { color: var(--text); }
.health-ok { color: var(--green); }
.health-fail { color: var(--red); }
.health-unknown { color: var(--yellow); }

/* ── System resources ──────────────────────────────────────────────── */
.sys-row { display: flex; align-items: center; gap: 8px; margin-bottom: 6px; }
.sys-row > span:first-child { min-width: 52px; color: var(--muted); }

/* ── Model switch card controls ────────────────────────────────────── */
.card-model-switch { display: flex; gap: 6px; margin-top: 8px; flex-wrap: wrap; }
.model-select { background: var(--bg); border: 1px solid var(--border); color: var(--text);
                border-radius: 4px; padding: 3px 6px; font-size: 11px; flex: 1; min-width: 0; }
.btn-switch { background: var(--yellow); color: #000; padding: 3px 10px; border-radius: 4px;
              border: none; cursor: pointer; font-size: 12px; white-space: nowrap; font-weight: bold; }

/* ── Model switch modal ────────────────────────────────────────────── */
.modal { position: fixed; inset: 0; background: rgba(0,0,0,0.75); display: flex;
         align-items: center; justify-content: center; z-index: 1000; }
.modal.hidden { display: none; }
.modal-box { background: var(--surface); border: 1px solid var(--border); border-radius: 8px;
             padding: 24px; min-width: 360px; max-width: 500px; width: 90%; }
.modal-box h3 { color: var(--accent); margin-bottom: 16px; }
#switch-steps { list-style: none; padding: 0; margin-bottom: 16px; }
#switch-steps li { padding: 5px 0; font-size: 13px; color: var(--muted); }
.step-active { color: var(--text) !important; }
.step-active .step-dot { color: var(--yellow); }
.step-done .step-dot { color: var(--green); }
.step-error { color: var(--red) !important; }
.switch-result { font-size: 13px; margin-bottom: 12px; min-height: 18px; }

/* ── Kopia backup button ───────────────────────────────────────────── */
.panel-actions { margin-top: 16px; display: flex; align-items: center; gap: 12px; }
.btn-backup { background: #1f6feb; color: #fff; padding: 7px 18px; border-radius: 4px;
              border: none; cursor: pointer; font-size: 13px; font-weight: bold; }
.btn-backup:disabled { opacity: 0.5; cursor: default; }
#backup-status { color: var(--muted); font-size: 12px; }
```

- [ ] **Step 2: Verify CSS is valid (no parse errors)**

Restart the portal and check that the page loads without console CSS errors.

- [ ] **Step 3: Commit**

```bash
cd /home/charles/projects/unsloth && git add -A
git commit -m "feat: add Phase 3 CSS styles (hero, panels, GPU, disk, drive, modal)"
```

---

## Task 3: base.html + dashboard.html branding

**Files:**
- Modify: `/opt/dc1-portal/templates/base.html`
- Modify: `/opt/dc1-portal/templates/dashboard.html`

- [ ] **Step 1: Update base.html nav-brand to logo + add scripts + modal**

Replace the entire contents of `/opt/dc1-portal/templates/base.html`:

```html
<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="UTF-8">
  <title>dc1 — {{ title }}</title>
  <link rel="stylesheet" href="/static/style.css">
</head>
<body>
  <nav>
    <a href="/" class="nav-brand">
      <img src="/static/logo.png" class="nav-logo" alt="SeaBryd">
      SeaBryd Inc.
    </a>
    <a href="/" {% if title == 'Dashboard' %}class="active"{% endif %}>Dashboard</a>
    <a href="/domain/llm">LLM</a>
    <a href="/domain/media">Media</a>
    <a href="/domain/backup">Backup</a>
    <a href="/domain/system">System</a>
    <a href="/wiki/">Wiki</a>
    <form method="post" action="/logout" style="display:inline">
      <button type="submit" class="nav-logout">Logout</button>
    </form>
  </nav>
  <main>
    {% block content %}{% endblock %}
  </main>
  <!-- Model switch modal (used on LLM domain tab) -->
  <div id="switch-modal" class="modal hidden">
    <div class="modal-box">
      <h3>Switching Model</h3>
      <ol id="switch-steps"></ol>
      <p id="switch-result" class="switch-result"></p>
      <button id="switch-close" class="hidden btn-logs" onclick="closeSwitchModal()">Close</button>
    </div>
  </div>
  <script src="/static/logs.js"></script>
  <script src="/static/panels.js"></script>
  <script src="/static/model-switch.js"></script>
</body>
</html>
```

- [ ] **Step 2: Update dashboard.html with hero banner**

Replace the entire contents of `/opt/dc1-portal/templates/dashboard.html`:

```html
{% extends "base.html" %}
{% block content %}
<div class="hero">
  <img src="/static/logo.png" class="hero-logo" alt="SeaBryd Inc.">
  <div class="hero-text">
    <h1 class="hero-company">SeaBryd Inc.</h1>
    <p class="hero-subtitle">DC1 Server Management Portal</p>
  </div>
</div>
<h2>Service Status</h2>
<div id="service-cards" class="cards-grid">
  {% for svc in services %}
  <div class="card" id="card-{{ svc.id }}" data-id="{{ svc.id }}" data-unit="{{ svc.unit or '' }}">
    <div class="card-status">
      <span class="indicator" id="ind-{{ svc.id }}">●</span>
      <strong>{{ svc.name }}</strong>
      {% if svc.get('gpu') %}<span class="badge">GPU {{ svc.gpu }}</span>{% endif %}
    </div>
    <div class="card-meta">
      <span>:{{ svc.port }}</span>
      <span id="status-{{ svc.id }}">...</span>
    </div>
    <div class="card-info" id="info-{{ svc.id }}"></div>
    <div class="card-desc">{{ svc.description }}</div>
    <div class="card-actions">
      {% if svc.unit and svc.unit != 'None' %}
      <button onclick="svcAction('{{ svc.id }}','start')" class="btn-start">Start</button>
      <button onclick="svcAction('{{ svc.id }}','stop')"  class="btn-stop">Stop</button>
      <button onclick="openLogs('{{ svc.id }}')"           class="btn-logs">Logs</button>
      {% else %}
      <span class="no-unit">managed externally</span>
      {% endif %}
      {% if svc.url and svc.url != 'None' %}
      <a href="{{ svc.url }}" target="_blank" class="btn-open">Open ↗</a>
      {% endif %}
    </div>
  </div>
  {% endfor %}
</div>
<div id="log-panel" class="log-panel hidden">
  <div class="log-header">
    <span id="log-title">Logs</span>
    <button onclick="closeLogs()">✕</button>
  </div>
  <pre id="log-output"></pre>
</div>
<script>
async function refreshStatus() {
  const resp = await fetch('/api/status');
  const data = await resp.json();
  for (const svc of data.services) {
    const el = document.getElementById('status-' + svc.id);
    const ind = document.getElementById('ind-' + svc.id);
    if (el) el.textContent = svc.status;
    if (ind) ind.className = 'indicator ' + svc.status;
    const info = document.getElementById('info-' + svc.id);
    if (info) info.textContent = svc.info || '';
  }
}
refreshStatus();
setInterval(refreshStatus, 10000);
async function svcAction(id, action) {
  const ind = document.getElementById('ind-' + id);
  if (ind) { ind.className = 'indicator'; ind.textContent = '◌'; }
  const resp = await fetch('/api/service/' + id + '/' + action, {method: 'POST'});
  if (!resp.ok) {
    const err = await resp.json().catch(() => ({detail: resp.status}));
    alert('Error: ' + (err.detail || resp.status));
  }
  setTimeout(refreshStatus, 1500);
  setTimeout(refreshStatus, 4000);
  setTimeout(refreshStatus, 8000);
}
</script>
{% endblock %}
```

- [ ] **Step 3: Run existing tests to confirm nothing broken**

```bash
cd /home/charles/projects/unsloth && python -m pytest tests/test_portal.py -v
```

Expected: 11 passed

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: add SeaBryd Inc. branding — hero on dashboard, logo in nav"
```

---

## Task 4: panels.js — panel framework + all renderers

**Files:**
- Create: `/opt/dc1-portal/static/panels.js`

- [ ] **Step 1: Create panels.js**

```javascript
// panels.js — Panel framework for dc1-portal
// Scans for div.panel[data-src] on DOMContentLoaded, loads each via fetch,
// and wires the .btn-refresh button for manual reload.

const PANEL_RENDERERS = {};

function registerPanelRenderer(srcPath, fn) {
  PANEL_RENDERERS[srcPath] = fn;
}

async function loadPanel(panel) {
  const src = panel.dataset.src;
  const body = panel.querySelector('.panel-body');
  const btn = panel.querySelector('.btn-refresh');
  body.innerHTML = '<span class="panel-loading">Loading...</span>';
  if (btn) { btn.disabled = true; btn.textContent = '↻'; }
  try {
    const resp = await fetch(src);
    if (resp.status === 401) { body.innerHTML = '<span class="panel-error">Session expired — please reload.</span>'; return; }
    if (!resp.ok) throw new Error('HTTP ' + resp.status);
    const data = await resp.json();
    const renderer = PANEL_RENDERERS[src];
    body.innerHTML = renderer ? renderer(data) : ('<pre>' + JSON.stringify(data, null, 2) + '</pre>');
  } catch (e) {
    body.innerHTML = '<span class="panel-error">Failed: ' + e.message +
      '. <a href="#" onclick="loadPanel(this.closest(\'.panel\'));return false">Retry</a></span>';
  } finally {
    if (btn) { btn.disabled = false; btn.textContent = '↺ Refresh'; }
  }
}

document.addEventListener('DOMContentLoaded', () => {
  document.querySelectorAll('.panel[data-src]').forEach(panel => {
    const btn = panel.querySelector('.btn-refresh');
    if (btn) btn.addEventListener('click', () => loadPanel(panel));
    loadPanel(panel);
  });
});

// ── GPU renderer ───────────────────────────────────────────────────────
registerPanelRenderer('/api/panel/gpu', (data) => {
  if (data.error && !data.gpus.length) return '<span class="panel-error">' + data.error + '</span>';
  if (!data.gpus.length) return '<span class="panel-empty">No GPUs found</span>';
  return data.gpus.map(g => {
    const vramUsed = (g.vram_used_mb / 1024).toFixed(1);
    const vramTotal = (g.vram_total_mb / 1024).toFixed(1);
    const vramPct = Math.round(g.vram_used_mb / g.vram_total_mb * 100) || 0;
    return '<div class="gpu-row">' +
      '<div class="gpu-name">' + g.name + '</div>' +
      '<div class="gpu-stats">' +
        '<span title="Temperature">' + g.temp_c + '°C</span>' +
        '<span title="Power">' + g.power_draw_w.toFixed(0) + '/' + g.power_limit_w.toFixed(0) + 'W</span>' +
        '<span title="GPU Util">GPU ' + g.util_pct + '%</span>' +
        '<div class="bar-wrap"><div class="bar" style="width:' + g.util_pct + '%"></div></div>' +
        '<span title="VRAM">' + vramUsed + '/' + vramTotal + ' GB VRAM</span>' +
        '<div class="bar-wrap"><div class="bar" style="width:' + vramPct + '%"></div></div>' +
      '</div>' +
    '</div>';
  }).join('');
});

// ── LiteLLM models renderer ────────────────────────────────────────────
registerPanelRenderer('/api/panel/litellm-models', (data) => {
  if (data.error && !data.models.length) return '<span class="panel-error">' + data.error + '</span>';
  if (!data.models.length) return '<span class="panel-empty">No models configured</span>';
  return '<ul class="panel-list">' + data.models.map(m => '<li>' + m + '</li>').join('') + '</ul>';
});

// ── Disk usage renderer ────────────────────────────────────────────────
registerPanelRenderer('/api/panel/disk', (data) => {
  if (!data.mounts.length) return '<span class="panel-empty">No mounts found</span>';
  return data.mounts.map(m => {
    const pct = parseInt(m.use_pct) || 0;
    return '<div class="disk-row">' +
      '<span class="disk-mount">' + m.mount + '</span>' +
      '<div class="bar-wrap"><div class="bar" style="width:' + pct + '%"></div></div>' +
      '<span class="disk-info">' + m.used + ' / ' + m.size + ' (' + m.use_pct + ')</span>' +
    '</div>';
  }).join('');
});

// ── Drive health renderer ──────────────────────────────────────────────
registerPanelRenderer('/api/panel/drives', (data) => {
  if (!data.drives.length) return '<span class="panel-empty">No drives found</span>';
  return data.drives.map(d => {
    const cls = d.health === 'PASSED' ? 'health-ok' : d.health === 'FAILED' ? 'health-fail' : 'health-unknown';
    return '<div class="drive-row">' +
      '<span class="drive-device">' + d.device + '</span>' +
      '<span class="' + cls + '">' + d.health + '</span>' +
    '</div>';
  }).join('');
});

// ── NFS/Samba renderer ─────────────────────────────────────────────────
registerPanelRenderer('/api/panel/nfs-samba', (data) => {
  const nfsList = data.nfs_exports.length
    ? '<ul class="panel-list">' + data.nfs_exports.map(e => '<li>' + e + '</li>').join('') + '</ul>'
    : '<p class="panel-empty">No exports</p>';
  const smbList = data.samba_shares.length
    ? '<ul class="panel-list">' + data.samba_shares.map(s => '<li>' + s + '</li>').join('') + '</ul>'
    : '<p class="panel-empty">No shares</p>';
  return '<div class="panel-section"><strong>NFS Exports</strong>' + nfsList + '</div>' +
         '<div class="panel-section"><strong>Samba Shares</strong>' + smbList + '</div>';
});

// ── System resources renderer ──────────────────────────────────────────
registerPanelRenderer('/api/panel/system', (data) => {
  const ramPct = Math.round(data.ram_used_gb / data.ram_total_gb * 100);
  return '<div class="sys-row"><span>CPU</span>' +
    '<div class="bar-wrap"><div class="bar" style="width:' + data.cpu_pct + '%"></div></div>' +
    '<span>' + data.cpu_pct + '%</span></div>' +
  '<div class="sys-row"><span>RAM</span>' +
    '<div class="bar-wrap"><div class="bar" style="width:' + ramPct + '%"></div></div>' +
    '<span>' + data.ram_used_gb.toFixed(1) + ' / ' + data.ram_total_gb.toFixed(1) + ' GB</span></div>' +
  '<div class="sys-row"><span>Load</span><span>' + data.load_1m + ' (1m avg)</span></div>' +
  '<div class="sys-row"><span>Uptime</span><span>' + data.uptime_human + '</span></div>';
});
```

- [ ] **Step 2: Commit**

```bash
cd /home/charles/projects/unsloth && git add -A
git commit -m "feat: add panels.js framework with all 6 panel renderers"
```

---

## Task 5: model-switch.js

**Files:**
- Create: `/opt/dc1-portal/static/model-switch.js`

- [ ] **Step 1: Create model-switch.js**

```javascript
// model-switch.js — Model switching UI for dc1-portal
// Populates model dropdowns from /api/models/available,
// opens a step-by-step SSE progress modal on Switch click.

const SWITCH_STEPS = [
  'Stopping service',
  'Updating symlink',
  'Detecting model profile',
  'Rewriting service file',
  'Updating LiteLLM config',
  'Reloading systemd and starting service',
  'Restarting LiteLLM',
];

async function populateModelDropdowns() {
  try {
    const resp = await fetch('/api/models/available');
    if (!resp.ok) return;
    const data = await resp.json();
    document.querySelectorAll('.model-select').forEach(sel => {
      const role = sel.dataset.role;
      const active = data.active[role];
      sel.innerHTML = data.models.map(m =>
        '<option value="' + m + '"' + (m === active ? ' selected' : '') + '>' +
        m.replace(/\.gguf$/i, '') + '</option>'
      ).join('');
    });
  } catch (e) {
    console.warn('Failed to load model list:', e);
  }
}

function closeSwitchModal() {
  document.getElementById('switch-modal').classList.add('hidden');
}

function openSwitchModal(serviceId, role) {
  const sel = document.querySelector('.model-select[data-role="' + role + '"]');
  if (!sel || !sel.value) { alert('No model selected'); return; }
  const model = sel.value;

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
          // Mark previous steps done
          for (let i = 1; i < event.step; i++) {
            const el = document.getElementById('step-' + i);
            if (el && !el.classList.contains('step-done')) {
              el.className = 'step-done';
              el.querySelector('.step-dot').textContent = '✓';
            }
          }
          // Mark current step active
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
          // Refresh model dropdowns to reflect new active model
          setTimeout(populateModelDropdowns, 1000);
          setTimeout(closeSwitchModal, 3000);
        }
      }
    }
  }).catch(e => {
    document.getElementById('switch-result').textContent = 'Connection error: ' + e.message;
    document.getElementById('switch-close').classList.remove('hidden');
  });
}

document.addEventListener('DOMContentLoaded', populateModelDropdowns);
```

- [ ] **Step 2: Commit**

```bash
cd /home/charles/projects/unsloth && git add -A
git commit -m "feat: add model-switch.js — dropdown population and SSE progress modal"
```

---

## Task 6: Backend panel endpoints — GPU + LiteLLM models

**Files:**
- Modify: `/opt/dc1-portal/main.py`
- Modify: `/home/charles/projects/unsloth/tests/test_portal.py`

Add these imports to the top of `main.py` (after existing imports):

```python
import json
import yaml
import psutil
from fastapi import Query
```

Add these constants after the existing config section (after `WIKI_DIR = ...`):

```python
MODELS_HUB = pathlib.Path("/models/huggingface/hub")
MODELS_SYMLINK_CODER = pathlib.Path("/models/llama-cpp/current-coder.gguf")
MODELS_SYMLINK_REASONER = pathlib.Path("/models/llama-cpp/current-reasoner.gguf")
LITELLM_CONFIG_PATH = pathlib.Path("/home/charles/litellm_config.yaml")
LLAMA_SERVER = "/models/llama-cpp/src/llama.cpp/build/bin/llama-server"
BLOCK_DEVICES = ["/dev/sda", "/dev/sdb", "/dev/sdc", "/dev/sdd", "/dev/sde",
                 "/dev/nvme0", "/dev/nvme1"]
```

- [ ] **Step 1: Write failing tests for GPU panel and LiteLLM models panel**

Add to `tests/test_portal.py`:

```python
# ── Panel auth tests ───────────────────────────────────────────────────

def test_panel_gpu_requires_auth(client):
    resp = client.get("/api/panel/gpu")
    assert resp.status_code == 401


def test_panel_gpu_returns_gpu_list(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                output = b"Tesla V100-PCIE-16GB, 45, 80.00 W, 250.00 W, 30, 4096, 16160\n"
                return output, b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/gpu", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "gpus" in data
    assert data["gpus"][0]["name"] == "Tesla V100-PCIE-16GB"
    assert data["gpus"][0]["temp_c"] == 45
    assert data["gpus"][0]["vram_total_mb"] == 16160


def test_panel_litellm_models_requires_auth(client):
    resp = client.get("/api/panel/litellm-models")
    assert resp.status_code == 401


def test_panel_litellm_models_returns_model_list(client, tmp_path, monkeypatch):
    litellm_cfg = tmp_path / "litellm_config.yaml"
    litellm_cfg.write_text(
        "model_list:\n"
        "  - model_name: \"local-coder [Qwen3-Coder]\"\n"
        "    litellm_params:\n"
        "      model: openai/local-coder\n"
    )
    import main as main_mod
    monkeypatch.setattr(main_mod, "LITELLM_CONFIG_PATH", litellm_cfg)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/litellm-models", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "models" in data
    assert "local-coder [Qwen3-Coder]" in data["models"]
```

- [ ] **Step 2: Run tests — confirm new tests fail**

```bash
cd /home/charles/projects/unsloth && python -m pytest tests/test_portal.py -v -k "panel_gpu or panel_litellm"
```

Expected: FAIL — `404 Not Found` (endpoints don't exist yet)

- [ ] **Step 3: Implement GPU panel endpoint in main.py**

Add after the wiki routes section:

```python
# ── Panel API (authenticated) ──────────────────────────────────────────────


@app.get("/api/panel/gpu")
async def panel_gpu(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    try:
        proc = await asyncio.create_subprocess_exec(
            "nvidia-smi",
            "--query-gpu=name,temperature.gpu,power.draw,power.limit,utilization.gpu,memory.used,memory.total",
            "--format=csv,noheader,nounits",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=5.0)
    except Exception:
        return {"gpus": [], "error": "nvidia-smi unavailable"}
    gpus = []
    for line in stdout.decode().strip().splitlines():
        parts = [p.strip() for p in line.split(",")]
        if len(parts) < 7:
            continue
        def _int(v: str) -> int:
            try: return int(v)
            except ValueError: return 0
        def _float(v: str) -> float:
            try: return float(v)
            except ValueError: return 0.0
        gpus.append({
            "name": parts[0],
            "temp_c": _int(parts[1]),
            "power_draw_w": _float(parts[2]),
            "power_limit_w": _float(parts[3]),
            "util_pct": _int(parts[4]),
            "vram_used_mb": _int(parts[5]),
            "vram_total_mb": _int(parts[6]),
        })
    return {"gpus": gpus}


@app.get("/api/panel/litellm-models")
async def panel_litellm_models(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    try:
        data = yaml.safe_load(LITELLM_CONFIG_PATH.read_text())
        models = [m["model_name"] for m in data.get("model_list", [])]
        return {"models": models}
    except Exception as exc:
        return {"models": [], "error": str(exc)}
```

- [ ] **Step 4: Run tests — confirm pass**

```bash
cd /home/charles/projects/unsloth && python -m pytest tests/test_portal.py -v -k "panel_gpu or panel_litellm"
```

Expected: 4 passed

- [ ] **Step 5: Run full suite**

```bash
python -m pytest tests/test_portal.py -v
```

Expected: 15 passed

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: add /api/panel/gpu and /api/panel/litellm-models endpoints"
```

---

## Task 7: Backend panel endpoints — disk + drives

**Files:**
- Modify: `/opt/dc1-portal/main.py`
- Modify: `/home/charles/projects/unsloth/tests/test_portal.py`

- [ ] **Step 1: Write failing tests**

```python
def test_panel_disk_requires_auth(client):
    resp = client.get("/api/panel/disk")
    assert resp.status_code == 401


def test_panel_disk_returns_mount_list(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                out = (
                    b"Filesystem      Size  Used Avail Use% Mounted on\n"
                    b"/dev/sda1       1.8T  900G  900G  50% /home\n"
                    b"/dev/sdb1       3.6T  1.8T  1.8T  50% /models\n"
                )
                return out, b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/disk", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "mounts" in data
    assert any(m["mount"] == "/home" for m in data["mounts"])


def test_panel_drives_requires_auth(client):
    resp = client.get("/api/panel/drives")
    assert resp.status_code == 401


def test_panel_drives_returns_health(client, monkeypatch):
    import asyncio, pathlib

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self):
                return b"SMART overall-health self-assessment test result: PASSED\n", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    # Make /dev/sda appear to exist
    monkeypatch.setattr(pathlib.Path, "exists", lambda self: str(self) == "/dev/sda")
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/drives", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "drives" in data
    assert data["drives"][0]["device"] == "/dev/sda"
    assert data["drives"][0]["health"] == "PASSED"
```

- [ ] **Step 2: Run tests — confirm fail**

```bash
python -m pytest tests/test_portal.py -v -k "panel_disk or panel_drives"
```

Expected: FAIL

- [ ] **Step 3: Implement in main.py**

```python
@app.get("/api/panel/disk")
async def panel_disk(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    try:
        proc = await asyncio.create_subprocess_exec(
            "df", "-h", "/home", "/models", "/var",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=5.0)
    except Exception:
        return {"mounts": [], "error": "df unavailable"}
    mounts = []
    for line in stdout.decode().strip().splitlines()[1:]:  # skip header
        parts = line.split()
        if len(parts) >= 6:
            mounts.append({
                "filesystem": parts[0],
                "size": parts[1],
                "used": parts[2],
                "avail": parts[3],
                "use_pct": parts[4],
                "mount": parts[5],
            })
    return {"mounts": mounts}


@app.get("/api/panel/drives")
async def panel_drives(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    drives = []
    for device in BLOCK_DEVICES:
        if not pathlib.Path(device).exists():
            continue
        try:
            proc = await asyncio.create_subprocess_exec(
                "sudo", "smartctl", "-H", device,
                stdout=asyncio.subprocess.PIPE,
                stderr=asyncio.subprocess.DEVNULL,
            )
            stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=5.0)
            output = stdout.decode()
            if "PASSED" in output:
                health = "PASSED"
            elif "FAILED" in output:
                health = "FAILED"
            else:
                health = "UNKNOWN"
        except Exception:
            health = "ERROR"
        drives.append({"device": device, "health": health})
    return {"drives": drives}
```

- [ ] **Step 4: Run tests — confirm pass**

```bash
python -m pytest tests/test_portal.py -v -k "panel_disk or panel_drives"
```

Expected: 4 passed

- [ ] **Step 5: Run full suite — confirm 19 passed**

```bash
python -m pytest tests/test_portal.py -v
```

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: add /api/panel/disk and /api/panel/drives endpoints"
```

---

## Task 8: Backend panel endpoints — NFS/Samba + system resources

**Files:**
- Modify: `/opt/dc1-portal/main.py`
- Modify: `/home/charles/projects/unsloth/tests/test_portal.py`

- [ ] **Step 1: Write failing tests**

```python
def test_panel_nfs_samba_requires_auth(client):
    resp = client.get("/api/panel/nfs-samba")
    assert resp.status_code == 401


def test_panel_nfs_samba_returns_structure(client, monkeypatch):
    import asyncio

    call_count = 0
    async def fake_exec(*args, **kwargs):
        nonlocal call_count
        call_count += 1
        class FakeProc:
            async def communicate(self):
                if call_count == 1:  # showmount
                    return b"Export list for localhost:\n/srv/nfs 192.168.1.0/24\n", b""
                else:  # smbstatus
                    return b"Service      pid     Machine       Connected at\n---\ndata  1234  client  Mon Mar 24\n", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/nfs-samba", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "nfs_exports" in data
    assert "samba_shares" in data


def test_panel_system_requires_auth(client):
    resp = client.get("/api/panel/system")
    assert resp.status_code == 401


def test_panel_system_returns_resource_data(client, monkeypatch):
    import main as main_mod
    import psutil as ps

    monkeypatch.setattr(ps, "cpu_percent", lambda interval=None: 15.5)
    monkeypatch.setattr(ps, "virtual_memory", lambda: type("M", (), {
        "used": 48 * 1024**3, "total": 128 * 1024**3
    })())
    monkeypatch.setattr(ps, "getloadavg", lambda: (2.1, 1.8, 1.5))
    monkeypatch.setattr(ps, "boot_time", lambda: 0.0)
    import time
    monkeypatch.setattr(time, "time", lambda: 86400.0)  # 1 day uptime

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/panel/system", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert "cpu_pct" in data
    assert "ram_used_gb" in data
    assert "load_1m" in data
    assert "uptime_human" in data
```

- [ ] **Step 2: Run tests — confirm fail**

```bash
python -m pytest tests/test_portal.py -v -k "nfs_samba or panel_system"
```

Expected: FAIL

- [ ] **Step 3: Implement in main.py**

```python
@app.get("/api/panel/nfs-samba")
async def panel_nfs_samba(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    nfs_exports: list[str] = []
    try:
        proc = await asyncio.create_subprocess_exec(
            "showmount", "-e", "localhost",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=5.0)
        for line in stdout.decode().strip().splitlines()[1:]:
            if line.strip():
                nfs_exports.append(line.strip())
    except Exception:
        pass

    samba_shares: list[str] = []
    try:
        proc = await asyncio.create_subprocess_exec(
            "smbstatus", "-S",
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.DEVNULL,
        )
        stdout, _ = await asyncio.wait_for(proc.communicate(), timeout=5.0)
        past_header = False
        for line in stdout.decode().strip().splitlines():
            if line.startswith("---"):
                past_header = True
                continue
            if past_header and line.strip():
                samba_shares.append(line.strip())
    except Exception:
        pass

    return {"nfs_exports": nfs_exports, "samba_shares": samba_shares}


@app.get("/api/panel/system")
async def panel_system(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    loop = asyncio.get_event_loop()
    cpu_pct = await loop.run_in_executor(None, psutil.cpu_percent, 0.5)
    mem = psutil.virtual_memory()
    load1, _, _ = psutil.getloadavg()
    uptime_secs = int(time.time() - psutil.boot_time())
    days, rem = divmod(uptime_secs, 86400)
    hours, rem = divmod(rem, 3600)
    mins = rem // 60
    if days:
        uptime_human = f"{days}d {hours}h {mins}m"
    elif hours:
        uptime_human = f"{hours}h {mins}m"
    else:
        uptime_human = f"{mins}m"
    return {
        "cpu_pct": round(cpu_pct, 1),
        "ram_used_gb": round(mem.used / 1024**3, 1),
        "ram_total_gb": round(mem.total / 1024**3, 1),
        "load_1m": round(load1, 2),
        "uptime_human": uptime_human,
    }
```

- [ ] **Step 4: Run tests — confirm pass**

```bash
python -m pytest tests/test_portal.py -v -k "nfs_samba or panel_system"
```

Expected: 4 passed

- [ ] **Step 5: Run full suite — confirm 23 passed**

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: add /api/panel/nfs-samba and /api/panel/system endpoints"
```

---

## Task 9: Models available + Kopia backup-now endpoints

**Files:**
- Modify: `/opt/dc1-portal/main.py`
- Modify: `/home/charles/projects/unsloth/tests/test_portal.py`

- [ ] **Step 1: Write failing tests**

```python
def test_models_available_requires_auth(client):
    resp = client.get("/api/models/available")
    assert resp.status_code == 401


def test_models_available_returns_model_list(client, tmp_path, monkeypatch):
    import main as main_mod, pathlib

    hub = tmp_path / "hub"
    hub.mkdir()
    (hub / "ModelA.gguf").touch()
    (hub / "ModelB.gguf").touch()

    monkeypatch.setattr(main_mod, "MODELS_HUB", hub)
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_CODER",
                        hub / "ModelA.gguf")
    monkeypatch.setattr(main_mod, "MODELS_SYMLINK_REASONER",
                        hub / "ModelB.gguf")

    login = client.post("/login", data={"password": "testpass"})
    resp = client.get("/api/models/available", cookies=login.cookies)
    assert resp.status_code == 200
    data = resp.json()
    assert set(data["models"]) == {"ModelA.gguf", "ModelB.gguf"}
    assert "active" in data


def test_kopia_backup_now_requires_auth(client):
    resp = client.post("/api/kopia/backup-now")
    assert resp.status_code == 401


def test_kopia_backup_now_starts_service(client, monkeypatch):
    import asyncio

    async def fake_exec(*args, **kwargs):
        class FakeProc:
            async def communicate(self): return b"", b""
            returncode = 0
        return FakeProc()

    monkeypatch.setattr(asyncio, "create_subprocess_exec", fake_exec)
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post("/api/kopia/backup-now", cookies=login.cookies)
    assert resp.status_code == 200
    assert resp.json()["status"] == "started"
```

- [ ] **Step 2: Run tests — confirm fail**

```bash
python -m pytest tests/test_portal.py -v -k "models_available or kopia_backup"
```

- [ ] **Step 3: Implement in main.py**

```python
@app.get("/api/models/available")
async def models_available(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    models = sorted(p.name for p in MODELS_HUB.glob("*.gguf"))

    def _active(symlink: pathlib.Path) -> str | None:
        try:
            return symlink.resolve().name if symlink.exists() else None
        except Exception:
            return None

    return {
        "models": models,
        "active": {
            "coder": _active(MODELS_SYMLINK_CODER),
            "reasoner": _active(MODELS_SYMLINK_REASONER),
        },
    }


@app.post("/api/kopia/backup-now")
async def kopia_backup_now(request: Request):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    proc = await asyncio.create_subprocess_exec(
        "sudo", "systemctl", "start", "kopia-backup.service",
        stdout=asyncio.subprocess.PIPE,
        stderr=asyncio.subprocess.PIPE,
    )
    stdout, stderr = await proc.communicate()
    if proc.returncode != 0:
        raise HTTPException(
            status_code=500,
            detail=stderr.decode().strip() or "systemctl failed",
        )
    return {"status": "started"}
```

- [ ] **Step 4: Run tests — confirm pass**

```bash
python -m pytest tests/test_portal.py -v -k "models_available or kopia_backup"
```

Expected: 4 passed

- [ ] **Step 5: Run full suite — confirm 27 passed**

- [ ] **Step 6: Commit**

```bash
git add -A
git commit -m "feat: add /api/models/available and /api/kopia/backup-now endpoints"
```

---

## Task 10: Model switch SSE endpoint

**Files:**
- Modify: `/opt/dc1-portal/main.py`
- Modify: `/home/charles/projects/unsloth/tests/test_portal.py`

Add two helper functions to `main.py` (before the model switch endpoint):

- [ ] **Step 1: Add helper functions and endpoint to main.py**

```python
# ── Model switch helpers ───────────────────────────────────────────────────

def _model_execstart(role: str, model_path: str, port: int) -> tuple[str, str]:
    """Return (cuda_env_value, execstart_line) for given model and role."""
    cuda_env = "CUDA_VISIBLE_DEVICES=1,2" if role == "coder" else "CUDA_VISIBLE_DEVICES=3,4"
    name_lower = pathlib.Path(model_path).name.lower()
    if "gpt-oss" in name_lower:
        ctx, threads, parallel = 98304, 16, 2
        extra = ' -ot ".ffn_.*_exps.=CPU"'
    elif "mistral" in name_lower:
        ctx, threads, parallel = 32768, 8, 4
        extra = ' -ot ".ffn_.*_exps.=CPU"'
    elif "nano" in name_lower:
        ctx, threads, parallel = 32768, 8, 8
        extra = ""
    elif role == "coder":
        ctx, threads, parallel = 131072, 8, 8
        extra = ""
    else:
        ctx, threads, parallel = 98304, 8, 4
        extra = ""
    execstart = (
        f"{LLAMA_SERVER} --model {model_path} --host 0.0.0.0 --port {port}"
        f" --ctx-size {ctx} --n-gpu-layers 999{extra} --n-predict -1"
        f" --threads {threads} --parallel {parallel}"
        f" --cache-type-k f16 --cache-type-v f16 --jinja --log-prefix"
    )
    return cuda_env, execstart


def _service_file_content(role: str, model_name: str, cuda_env: str, execstart: str) -> str:
    return (
        f"[Unit]\nDescription=LLM {role} Server ({model_name})\n"
        f"After=network.target\nWants=network.target\n\n"
        f"[Service]\nType=simple\nUser=charles\n"
        f'Environment="{cuda_env}"\n'
        f'Environment="CUDA_DEVICE_ORDER=PCI_BUS_ID"\n'
        f'Environment="HF_HOME=/models/huggingface"\n'
        f"ExecStart={execstart}\n"
        f"Restart=on-failure\nRestartSec=10\n"
        f"StandardOutput=journal\nStandardError=journal\n\n"
        f"[Install]\nWantedBy=multi-user.target\n"
    )


# ── Model switch SSE endpoint ──────────────────────────────────────────────


@app.post("/api/service/{service_id}/switch-model")
async def switch_model_endpoint(
    service_id: str, request: Request, model: str = Query(...)
):
    if not is_authenticated(request):
        raise HTTPException(status_code=401, detail="Authentication required")
    if service_id not in ("llm-coder", "llm-reasoner"):
        raise HTTPException(status_code=404, detail="Service not switchable")
    role = service_id.replace("llm-", "")
    port = 8080 if role == "coder" else 8081
    model_path = str(MODELS_HUB / model)
    if not pathlib.Path(model_path).exists():
        raise HTTPException(status_code=400, detail=f"Model not found: {model}")
    model_name = pathlib.Path(model_path).stem

    async def _run(cmd: list[str]) -> tuple[int, str]:
        proc = await asyncio.create_subprocess_exec(
            *cmd,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        _, stderr = await proc.communicate()
        return proc.returncode, stderr.decode().strip()

    def _evt(obj: dict) -> str:
        return f"data: {json.dumps(obj)}\n\n"

    async def generate() -> AsyncGenerator[str, None]:
        # Step 1: Stop
        yield _evt({"step": 1, "msg": "Stopping service..."})
        rc, err = await _run(["sudo", "systemctl", "stop", service_id])
        if rc != 0:
            yield _evt({"step": 1, "error": True, "detail": err or "stop failed"})
            return
        await asyncio.sleep(2)

        # Step 2: Symlink
        yield _evt({"step": 2, "msg": "Updating symlink..."})
        symlink = f"/models/llama-cpp/current-{role}.gguf"
        rc, err = await _run(["sudo", "ln", "-sf", model_path, symlink])
        if rc != 0:
            yield _evt({"step": 2, "error": True, "detail": err or "ln failed"})
            return

        # Step 3: Detect profile
        yield _evt({"step": 3, "msg": "Detecting model profile..."})
        cuda_env, execstart = _model_execstart(role, model_path, port)

        # Step 4: Rewrite service file (use direct model_path, not symlink)
        yield _evt({"step": 4, "msg": "Rewriting service file..."})
        content = _service_file_content(role, model_name, cuda_env, execstart)
        svc_file = f"/etc/systemd/system/llm-{role}.service"
        proc = await asyncio.create_subprocess_exec(
            "sudo", "tee", svc_file,
            stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.DEVNULL,
            stderr=asyncio.subprocess.PIPE,
        )
        _, stderr = await proc.communicate(content.encode())
        if proc.returncode != 0:
            yield _evt({"step": 4, "error": True,
                        "detail": stderr.decode().strip() or "tee failed"})
            return

        # Step 5: Update LiteLLM config
        yield _evt({"step": 5, "msg": "Updating LiteLLM config..."})
        sed_pat = f"s/local-{role} \\[[^]]*\\]/local-{role} [{model_name}]/"
        rc, err = await _run(
            ["sudo", "sed", "-i", sed_pat, str(LITELLM_CONFIG_PATH)]
        )
        if rc != 0:
            yield _evt({"step": 5, "error": True, "detail": err or "sed failed"})
            return

        # Step 6: daemon-reload + start + health poll (up to 120s)
        yield _evt({"step": 6, "msg": "Reloading systemd and starting service..."})
        rc, err = await _run(["sudo", "systemctl", "daemon-reload"])
        if rc != 0:
            yield _evt({"step": 6, "error": True, "detail": err or "daemon-reload failed"})
            return
        rc, err = await _run(["sudo", "systemctl", "start", service_id])
        if rc != 0:
            yield _evt({"step": 6, "error": True, "detail": err or "start failed"})
            return

        start_t = time.monotonic()
        loaded = False
        while time.monotonic() - start_t < 120:
            await asyncio.sleep(5)
            elapsed = int(time.monotonic() - start_t)
            yield _evt({"step": 6, "msg": f"Starting service... ({elapsed}s)"})
            yield ": keepalive\n\n"
            try:
                async with httpx.AsyncClient(timeout=2.0) as client:
                    r = await client.get(f"http://localhost:{port}/health")
                    if r.status_code == 200:
                        loaded = True
                        break
            except Exception:
                pass
        if not loaded:
            yield _evt({"step": 6, "error": True,
                        "detail": "Service not responding after 120s"})
            return

        # Step 7: Restart LiteLLM
        yield _evt({"step": 7, "msg": "Restarting LiteLLM..."})
        rc, err = await _run(["sudo", "systemctl", "restart", "litellm.service"])
        if rc != 0:
            yield _evt({"step": 7, "error": True,
                        "detail": err or "LiteLLM restart failed"})
            return

        yield f"data: {json.dumps({'done': True})}\n\n"

    return StreamingResponse(generate(), media_type="text/event-stream")
```

- [ ] **Step 2: Write and run failing test for switch-model auth**

```python
def test_switch_model_requires_auth(client):
    resp = client.post("/api/service/llm-coder/switch-model?model=test.gguf")
    assert resp.status_code == 401


def test_switch_model_404_for_non_llm_service(client):
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post(
        "/api/service/test-svc/switch-model?model=test.gguf",
        cookies=login.cookies,
    )
    assert resp.status_code == 404


def test_switch_model_400_for_missing_model(client, monkeypatch):
    import main as main_mod, pathlib
    # Point MODELS_HUB to empty temp dir so model won't exist
    monkeypatch.setattr(main_mod, "MODELS_HUB", pathlib.Path("/tmp/nonexistent_hub"))
    login = client.post("/login", data={"password": "testpass"})
    resp = client.post(
        "/api/service/llm-coder/switch-model?model=NoSuchModel.gguf",
        cookies=login.cookies,
    )
    assert resp.status_code == 400
```

```bash
python -m pytest tests/test_portal.py -v -k "switch_model"
```

Expected: 3 passed

- [ ] **Step 3: Run full suite — confirm 30 passed**

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "feat: add model switch SSE endpoint and helper functions"
```

---

## Task 11: Wire panels into domain.html

**Files:**
- Modify: `/opt/dc1-portal/templates/domain.html`

- [ ] **Step 1: Replace domain.html with panel-aware version**

```html
{% extends "base.html" %}
{% block content %}
<h2>{{ title }}</h2>
<div id="service-cards" class="cards-grid">
  {% for svc in services %}
  <div class="card" id="card-{{ svc.id }}" data-unit="{{ svc.unit or '' }}">
    <div class="card-status">
      <span class="indicator" id="ind-{{ svc.id }}">●</span>
      <strong>{{ svc.name }}</strong>
    </div>
    <div class="card-meta">:{{ svc.port }}</div>
    <div class="card-info" id="info-{{ svc.id }}"></div>
    <div class="card-desc">{{ svc.description }}</div>
    <div class="card-actions">
      {% if svc.unit and svc.unit != 'None' %}
      <button onclick="svcAction('{{ svc.id }}','start')" class="btn-start">Start</button>
      <button onclick="svcAction('{{ svc.id }}','stop')"  class="btn-stop">Stop</button>
      <button onclick="openLogs('{{ svc.id }}')"           class="btn-logs">Logs</button>
      {% else %}
      <span class="no-unit">managed externally</span>
      {% endif %}
      {% if svc.url and svc.url != 'None' %}
      <a href="{{ svc.url }}" target="_blank" class="btn-open">Open ↗</a>
      {% endif %}
    </div>
    {% if svc.id in ('llm-coder', 'llm-reasoner') %}
    <div class="card-model-switch">
      <select class="model-select" data-role="{{ 'coder' if svc.id == 'llm-coder' else 'reasoner' }}">
        <option>Loading models...</option>
      </select>
      <button onclick="openSwitchModal('{{ svc.id }}', '{{ 'coder' if svc.id == 'llm-coder' else 'reasoner' }}')"
              class="btn-switch">Switch Model</button>
    </div>
    {% endif %}
  </div>
  {% endfor %}
</div>

{# ── Domain-specific info panels ── #}
{% if domain == 'llm' %}
<hr class="panel-divider">
<div class="panels-grid">
  <div class="panel" data-src="/api/panel/gpu">
    <div class="panel-header">
      <span class="panel-title">GPU Status</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
  <div class="panel" data-src="/api/panel/litellm-models">
    <div class="panel-header">
      <span class="panel-title">LiteLLM Models</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
</div>
{% endif %}

{% if domain == 'backup' %}
<hr class="panel-divider">
<div class="panels-grid">
  <div class="panel" data-src="/api/panel/disk">
    <div class="panel-header">
      <span class="panel-title">Disk Usage</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
  <div class="panel" data-src="/api/panel/drives">
    <div class="panel-header">
      <span class="panel-title">Drive Health</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
</div>
<div class="panel-actions">
  <button class="btn-backup" onclick="runBackup()">▶ Run Backup Now</button>
  <span id="backup-status"></span>
</div>
{% endif %}

{% if domain == 'system' %}
<hr class="panel-divider">
<div class="panels-grid">
  <div class="panel" data-src="/api/panel/system">
    <div class="panel-header">
      <span class="panel-title">System Resources</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
  <div class="panel" data-src="/api/panel/nfs-samba">
    <div class="panel-header">
      <span class="panel-title">NFS / Samba</span>
      <button class="btn-refresh">↺ Refresh</button>
    </div>
    <div class="panel-body">Loading...</div>
  </div>
</div>
{% endif %}

<div id="log-panel" class="log-panel hidden">
  <div class="log-header">
    <span id="log-title">Logs</span>
    <button onclick="closeLogs()">✕</button>
  </div>
  <pre id="log-output"></pre>
</div>

<script>
async function refreshStatus() {
  const resp = await fetch('/api/status');
  const data = await resp.json();
  for (const svc of data.services) {
    const ind = document.getElementById('ind-' + svc.id);
    if (ind) ind.className = 'indicator ' + svc.status;
    const info = document.getElementById('info-' + svc.id);
    if (info) info.textContent = svc.info || '';
  }
}
refreshStatus();
setInterval(refreshStatus, 10000);
async function svcAction(id, action) {
  const ind = document.getElementById('ind-' + id);
  if (ind) { ind.className = 'indicator'; ind.textContent = '◌'; }
  const resp = await fetch('/api/service/' + id + '/' + action, {method: 'POST'});
  if (!resp.ok) {
    const err = await resp.json().catch(() => ({detail: resp.status}));
    alert('Error: ' + (err.detail || resp.status));
  }
  setTimeout(refreshStatus, 1500);
  setTimeout(refreshStatus, 4000);
  setTimeout(refreshStatus, 8000);
}
async function runBackup() {
  const btn = document.querySelector('.btn-backup');
  const status = document.getElementById('backup-status');
  if (!btn || !status) return;
  btn.disabled = true;
  status.textContent = 'Starting backup...';
  try {
    const resp = await fetch('/api/kopia/backup-now', {method: 'POST'});
    if (resp.ok) {
      status.textContent = 'Backup service started.';
    } else {
      const err = await resp.json().catch(() => ({detail: resp.status}));
      status.textContent = 'Error: ' + (err.detail || resp.status);
    }
  } catch (e) {
    status.textContent = 'Error: ' + e.message;
  } finally {
    btn.disabled = false;
  }
}
</script>
{% endblock %}
```

- [ ] **Step 2: Run full test suite**

```bash
cd /home/charles/projects/unsloth && python -m pytest tests/test_portal.py -v
```

Expected: 30 passed

- [ ] **Step 3: Commit**

```bash
git add -A
git commit -m "feat: wire panels into domain.html — GPU/LiteLLM on LLM tab, disk/drives/backup on Backup tab, system/NFS on System tab"
```

---

## Task 12: Sudoers update

**Files:**
- Modify: `/etc/sudoers.d/dc1-portal`

- [ ] **Step 1: Write sudoers addition script to /tmp**

Write `/tmp/update-sudoers-phase3.sh`:

```bash
#!/bin/bash
set -e
SUDOERS=/etc/sudoers.d/dc1-portal

# Append Phase 3 rules (check for idempotency first)
append_if_missing() {
    local rule="$1"
    grep -qF "$rule" "$SUDOERS" 2>/dev/null || echo "$rule" >> "$SUDOERS"
}

# smartctl — SATA drives
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sda"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdb"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdc"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sdd"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/sde"
# smartctl — NVMe drives
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/nvme0"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/smartctl -H /dev/nvme1"
# Kopia one-shot backup
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start kopia-backup.service"
# Model switching
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl daemon-reload"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-coder.service"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/tee /etc/systemd/system/llm-reasoner.service"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/sed -i * /home/charles/litellm_config.yaml"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf * /models/llama-cpp/current-coder.gguf"
append_if_missing "charles ALL=(ALL) NOPASSWD: /usr/bin/ln -sf * /models/llama-cpp/current-reasoner.gguf"

visudo -c && echo "Sudoers OK"
```

- [ ] **Step 2: Run script as user (requires sudo)**

```bash
sudo bash /tmp/update-sudoers-phase3.sh
```

Expected: `Sudoers OK`

- [ ] **Step 3: Verify smartctl rule works**

```bash
sudo smartctl -H /dev/sda 2>&1 | head -5
```

Expected: no "password" prompt, output contains SMART info

---

## Task 13: Deploy + smoke test

**Files:** Deploy from repo to `/opt/dc1-portal`

- [ ] **Step 1: Deploy logo and install psutil**

All editable files (main.py, templates/, static/ JS and CSS) are edited directly at `/opt/dc1-portal` throughout this plan — no copy step is needed for them. The only deployment actions at this point are the logo (a binary asset from the reference directory) and the psutil package:

```bash
sudo cp /home/charles/projects/unsloth/reference/seabryd_systems_logo.png \
        /opt/dc1-portal/static/logo.png
sudo chown charles:charles /opt/dc1-portal/static/logo.png

/opt/dc1-portal/venv/bin/pip install psutil==6.1.0

# Confirm files are in place
ls /opt/dc1-portal/static/logo.png
ls /opt/dc1-portal/static/panels.js
ls /opt/dc1-portal/static/model-switch.js
```

- [ ] **Step 2: Restart portal service**

```bash
sudo systemctl restart dc1-portal
sleep 3
sudo systemctl is-active dc1-portal
```

Expected: `active`

- [ ] **Step 3: Smoke test — logo served**

```bash
curl -s -o /dev/null -w "%{http_code}" http://localhost:8500/static/logo.png
```

Expected: `200`

- [ ] **Step 4: Smoke test — GPU panel returns data (requires auth cookie)**

Open `http://dc1.seabryd.local:8500` in browser, log in, navigate to LLM tab. Confirm:
- GPU Status panel loads with V100 data (4 cards)
- LiteLLM Models panel shows current configured models
- LLM Coder and LLM Reasoner cards have model dropdowns with Switch button

Navigate to Backup tab. Confirm:
- Disk Usage panel shows `/home`, `/models`, `/var`
- Drive Health panel shows PASSED/FAILED for drives
- "Run Backup Now" button is visible

Navigate to System tab. Confirm:
- System Resources panel shows CPU, RAM, load, uptime
- NFS/Samba panel shows exports and shares

Navigate to Dashboard (`/`). Confirm:
- SeaBryd Inc. logo hero is displayed prominently
- All other pages show compact logo in nav bar

- [ ] **Step 5: Run full test suite one final time**

```bash
cd /home/charles/projects/unsloth && python -m pytest tests/test_portal.py -v
```

Expected: 30 passed

- [ ] **Step 6: Final commit**

```bash
git add -A
git commit -m "feat: complete Phase 3 — deploy panels, branding, model switching to dc1-portal"
```

---

## Implementation Notes for Agentic Workers

**Key file paths:**
- Portal app: `/opt/dc1-portal/` (main.py, templates/, static/)
- Tests: `/home/charles/projects/unsloth/tests/test_portal.py`
- Logo source: `/home/charles/projects/unsloth/reference/seabryd_systems_logo.png`
- Services manifest: `/etc/dc1/services.yaml`
- LiteLLM config: `/home/charles/litellm_config.yaml`
- GGUF models: `/models/huggingface/hub/*.gguf`
- Active symlinks: `/models/llama-cpp/current-coder.gguf`, `current-reasoner.gguf`
- Service files: `/etc/systemd/system/llm-coder.service`, `llm-reasoner.service`
- Sudoers: `/etc/sudoers.d/dc1-portal`

**Domains in manifest:** `llm`, `media`, `backup`, `system` — there is no `storage` domain.

**Portal runs as user `charles`** — all systemctl, tee, ln, sed, smartctl require `sudo`.

**Test fixture:** Uses `monkeypatch` to isolate from real filesystem and subprocesses. When monkeypatching `asyncio.create_subprocess_exec`, use a class with `async def communicate()` and a `returncode` attribute.

**The `main.py` additions must include these imports at the top:**
```python
import json
import yaml
import psutil
from fastapi import Query  # add Query to existing fastapi import line
```
