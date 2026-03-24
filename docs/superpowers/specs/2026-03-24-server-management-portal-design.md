# SeaBryd dc1 Server Management Portal — Design Specification
**Date:** 2026-03-24
**Status:** Approved — Rev 1 (post spec-review)
**Author:** Charles (SeaBryd AI Stack session)

---

## 1. Overview

This document specifies the design for two related deliverables:

1. **Phase 1 — `dc1-menu`:** A refactored text-based management menu replacing the existing `llm-menu`, with submenu navigation covering all server domains, auto-launching on SSH login.
2. **Phase 2 — `dc1-portal`:** A FastAPI-based web management portal providing the same controls in a browser, with a live log viewer and embedded wiki.

Both tools are driven by a shared **services manifest** (`/etc/dc1/services.yaml`) so that adding a new service requires editing one file and both UIs update automatically.

**Primary motivation:** The server now hosts multiple independent services (LLM stack, Jellyfin, Kopia, Portainer, XRDP) with proliferating web UIs, ports, and management commands. The existing `llm-menu` covers only the LLM stack and runs off the screen. Everything else must be remembered or looked up. Both tools solve this.

---

## 2. Current State

### Services Running on dc1.seabryd.local

| Service | Port | Manager | Domain |
|---------|------|---------|--------|
| llama.cpp coder | 8080 | systemd `llm-coder.service` | LLM |
| llama.cpp reasoner | 8081 | systemd `llm-reasoner.service` | LLM |
| LiteLLM proxy | 4000 | systemd `litellm.service` | LLM |
| Open WebUI | 3000 | Docker | LLM |
| Unsloth Studio | 8888 | Docker (on-demand) | LLM |
| Jellyfin | 8096 | Docker + systemd `jellyfin.service` | Media |
| Kopia backup UI | 51515 | systemd `kopia-server.service` | Backup |
| Portainer | 9443 / 9001 | Docker | System |
| XRDP | 3389 | systemd `xrdp.service` | System |
| Samba AD | 445/389/88/... | systemd `samba-ad-dc.service` | System |
| NFS | 2049 | systemd | System |

### Existing Tool
`/usr/local/bin/llm-menu` — 31-option single-level bash script covering only the LLM stack. Currently aliased in `.bashrc`, not auto-launched on SSH.

---

## 3. Shared Services Manifest

**Path:** `/etc/dc1/services.yaml`

This file is the single source of truth for all managed services. Both `dc1-menu` and `dc1-portal` read it. Auto-generated wiki pages are derived from it.

### Schema

```yaml
services:
  - id: llm-coder
    name: "LLM Coder Server"
    domain: llm                        # llm | media | backup | system
    unit: llm-coder.service            # systemd unit name (null if Docker-only)
    port: 8080
    url: http://dc1.seabryd.local:8080
    gpu: "1,2"                         # optional, displayed in status
    description: "llama.cpp coder inference — Qwen3 series"
    enabled_at_boot: false            # informational — reflects systemd enabled state; not used to control the service

  - id: jellyfin
    name: "Jellyfin"
    domain: media
    unit: jellyfin.service
    port: 8096
    url: http://dc1.seabryd.local:8096
    description: "Media server with GTX 1080 NVENC transcoding"
    enabled_at_boot: true             # informational — reflects systemd enabled state; not used to control the service

  - id: kopia-server
    name: "Kopia Backup UI"
    domain: backup
    unit: kopia-server.service
    port: 51515
    url: http://dc1.seabryd.local:51515
    description: "Kopia backup management web UI"
    enabled_at_boot: true             # informational — reflects systemd enabled state; not used to control the service

  - id: portainer
    name: "Portainer"
    domain: system
    unit: null                         # Docker-managed, no systemd unit
    port: 9443
    url: https://dc1.seabryd.local:9443
    description: "Docker container management"
    enabled_at_boot: true             # informational — reflects systemd enabled state; not used to control the service
```

**Rules:**
- `unit: null` for Docker-managed services that have no systemd unit. Start/Stop/Restart buttons and the Logs button are all hidden for these services in both UIs. The portal shows a "managed externally (Docker)" note in place of those controls.
- `url: null` for services with no web UI (e.g., NFS, Samba). The "Open ↗" button is hidden on the service card. The text menu's "Open URL" action is also omitted for these services.
- `enabled_at_boot` is informational only — reflects the current systemd enabled state. It is displayed in status views but never used to call `systemctl enable/disable`.
- File is owned by root, readable by charles (`640`). Changes take effect on next menu launch / portal reload. The portal hot-reloads the manifest on file change with a 500ms debounce to tolerate slow file writes. On hot-reload: open SSE log streams are not affected; `index.md` and `ports.md` are regenerated immediately.

**NFS and Samba** (`nfs-server.service`, `samba-ad-dc.service`) are included in `services.yaml` under the `system` domain so their status appears on the dashboard. They have `unit` values set but no `url` field (no web UI). Start/stop buttons are shown but used with caution — these are infrastructure services.

**NFS and Samba entries example:**
```yaml
  - id: nfs-server
    name: "NFS Server"
    domain: system
    unit: nfs-server.service
    port: 2049
    url: null
    description: "NFS file sharing"
    enabled_at_boot: true

  - id: samba-ad-dc
    name: "Samba AD DC"
    domain: system
    unit: samba-ad-dc.service
    port: 445
    url: null
    description: "Samba Active Directory domain controller"
    enabled_at_boot: true
```

---

## 4. Phase 1 — dc1-menu (Text Menu)

### File
`/usr/local/bin/dc1-menu`

The existing `/usr/local/bin/llm-menu` is replaced. The alias in `.bashrc` is updated.

### Auto-Launch on SSH

Added to `/home/charles/.bashrc`:

```bash
# Auto-launch dc1-menu on interactive SSH login
if [[ -n "$SSH_CONNECTION" ]] && [[ $- == *i* ]] && [[ -z "$DC1_MENU_SKIP" ]]; then
    dc1-menu
fi
```

Escape hatch: `DC1_MENU_SKIP=1 ssh dc1` drops directly to a shell. This is the emergency backdoor for broken display driver situations or when the menu itself needs debugging.

The System submenu (option 4 from top level) includes an entry for managing `dc1-portal.service` (start/stop/restart/logs). This ensures the portal can be recovered or restarted entirely from the text menu without needing the web browser.

### Top-Level Dashboard

Clears screen on each loop iteration. Shows live status for all services from `services.yaml`, then presents four domain navigation options.

```
════════════════════════════════════════
  SeaBryd dc1.seabryd.local
════════════════════════════════════════

  STATUS
  ------------------------------------------
  ● Coder      running → Qwen3-80B   GPU 1,2
  ● Reasoner   running → DS-R1       GPU 3,4
  ● LiteLLM    running
  ● Open WebUI running
  ● Jellyfin   running
  ● Kopia      idle    last: 2h ago
  ● Portainer  running

  NAVIGATE
  ---------
  1)  LLM Stack
  2)  Media
  3)  Storage & Backup
  4)  System
  5)  Web UIs — quick links
  0)  Exit to shell

  Choice:
```

Status indicators: `●` green = running, yellow = idle/degraded, red = stopped/failed.

### Submenus

Each submenu shows `← Back` as option `0` to return to the top-level dashboard.

#### 1) LLM Stack
| # | Action |
|---|--------|
| 1 | Start/stop coder server |
| 2 | Start/stop reasoner server |
| 3 | Start both / stop both |
| 4 | Switch coder model (choose from library) |
| 5 | Switch reasoner model (choose from library) |
| 6 | Start Unsloth Studio ⚠ (prompts user, then stops `llm-coder.service` + `llm-reasoner.service` before starting Studio container — Studio claims all GPU memory) |
| 7 | Stop Unsloth Studio |
| 8 | Live GPU monitor (nvitop) |
| 9 | Tail coder logs |
| 10 | Tail reasoner logs |
| 11 | Tail LiteLLM logs |
| 12 | Show LiteLLM model list + API status |
| 13 | Download model from HuggingFace |
| 14 | List downloaded models + sizes |
| 15 | Run quality test suite |
| 16 | Run MCP connectivity test |
| 17 | Benchmark coder model (llama-bench) |
| 18 | GPU health (nvidia-smi full) |
| 19 | Restart LiteLLM |
| 20 | Rebuild llama.cpp |
| 21 | Show disk usage (/models) |
| 22 | GPU assignment reference |
| 23 | File & directory layout reference |

#### 2) Media
| # | Action |
|---|--------|
| 1 | Start Jellyfin |
| 2 | Stop Jellyfin |
| 3 | Tail Jellyfin logs |
| 4 | Show media library disk usage |
| 5 | Open Jellyfin URL |

#### 3) Storage & Backup
| # | Action |
|---|--------|
| 1 | Show mount status (all drives) |
| 2 | Show disk usage overview |
| 3 | Run Kopia backup now |
| 4 | Show last backup status / log |
| 5 | Tail backup logs |
| 6 | Run model archiver now |
| 7 | Drive health (smartctl) |
| 8 | Open Kopia UI URL |

#### 4) System
| # | Action |
|---|--------|
| 1 | System resource summary (cpu/mem/load) |
| 2 | GPU health (nvidia-smi) |
| 3 | Cooling status (coolercontrol) |
| 4 | NFS / Samba status |
| 5 | UFW firewall status |
| 6 | Tail syslog / kernel log |
| 7 | Open Portainer URL (prints URL to terminal) |
| 8 | Start dc1-portal (web portal) |
| 9 | Stop dc1-portal |
| 10 | Restart dc1-portal |
| 11 | Tail dc1-portal logs |

**Note:** "Open URL" actions throughout all submenus print the URL to the terminal. They do not attempt to launch a browser (`xdg-open` is not called — SSH sessions have no display).

#### 5) Web UIs — Quick Links
Prints all service URLs from `services.yaml` with port and description. No navigation, just a reference screen.

---

## 5. Phase 2 — dc1-portal (Web Portal)

### Stack
- **Runtime:** Python 3, FastAPI
- **Templates:** Jinja2
- **CSS/JS:** Minimal hand-written (no build step, no npm)
- **Auth:** Single shared password, session cookie, 24hr timeout. Implementation: `itsdangerous.URLSafeTimedSerializer` with a random secret generated at first startup and stored in `/etc/dc1/portal.env`. Sessions are signed cookies (no server-side session store) — portal restarts invalidate all active sessions. Cookies are `HttpOnly`. Password stored in `/etc/dc1/portal.env` as `PORTAL_PASSWORD=...`, owned by root, `640` permissions, readable by the portal service user.
- **Log streaming:** Server-Sent Events (SSE) — `journalctl -u <unit> -f` piped to browser. Services with `unit: null` do not show a Logs button; attempting the endpoint directly returns a 404.
- **Privilege model:** The portal process runs as user `charles`. A `sudoers` rule grants passwordless `systemctl start/stop/restart` for the specific managed units only. The rule is added during deployment:
  ```
  # /etc/sudoers.d/dc1-portal
  charles ALL=(ALL) NOPASSWD: /usr/bin/systemctl start llm-coder.service, \
    /usr/bin/systemctl stop llm-coder.service, \
    /usr/bin/systemctl restart llm-coder.service, \
    ... (one line per managed unit)
  ```
  The same `sudoers` rule already covers `dc1-menu` (text menu uses identical systemctl calls as `charles`). No additional privilege escalation is needed.

### Deployment
- **Path:** `/opt/dc1-portal/`
- **Port:** `8500` → `http://dc1.seabryd.local:8500`
- **Service:** `/etc/systemd/system/dc1-portal.service`, auto-start enabled
- Reads `/etc/dc1/services.yaml`; hot-reloads manifest on file change via watchdog

### File Layout
```
/opt/dc1-portal/
├── main.py
├── requirements.txt          # fastapi, uvicorn, python-dotenv, watchdog, markdown, itsdangerous, python-multipart
├── templates/
│   ├── base.html             # top nav, auth check, SSE JS
│   ├── login.html
│   ├── dashboard.html        # service cards grid
│   ├── domain.html           # reused for LLM / Media / Backup / System tabs
│   └── wiki.html             # renders Markdown, lists pages
├── static/
│   ├── style.css
│   └── logs.js               # SSE log panel logic
└── wiki/
    ├── index.md              # auto-generated from services.yaml — gitignored
    ├── ports.md              # auto-generated from services.yaml — gitignored
    ├── llm-stack.md
    ├── media.md
    ├── storage-backup.md
    ├── system.md
    └── recovery.md           # emergency recovery runbook

/etc/dc1/
├── services.yaml             # shared manifest (root:charles, 640)
└── portal.env                # PORTAL_PASSWORD + session secret (root:charles, 640)
```

### Navigation Structure

Top navigation bar: **Dashboard | LLM | Media | Backup | System | Wiki**

#### Dashboard
- Grid of service cards, one per entry in `services.yaml`
- Each card shows: name, status indicator (polled every 10s), port, current model (for LLM services), last backup time (for Kopia)
- Card actions (inline buttons): **Start / Stop / Restart** (omitted if `unit: null`), **Logs**, **Open ↗** (links to service URL)
- Clicking **Logs** opens a slide-in panel streaming live `journalctl` output via SSE

#### Domain tabs (LLM / Media / Backup / System)
- Filtered view of service cards for that domain
- Domain-specific actions below the cards (e.g., LLM tab has model switch, download, benchmark buttons)

#### Wiki tab
- Lists all wiki pages with last-modified timestamp
- Renders selected Markdown page in browser
- `index.md` and `ports.md` regenerated from `services.yaml` on each portal startup and on manifest change

### API Endpoints

| Method | Path | Action |
|--------|------|--------|
| GET | `/` | Dashboard (redirect to login if unauthenticated) |
| POST | `/login` | Validate password, set session cookie |
| POST | `/logout` | Clear session cookie |
| GET | `/api/status` | JSON status of all services |
| POST | `/api/service/{id}/start` | `systemctl start <unit>` — requires auth; 404 if `unit: null` |
| POST | `/api/service/{id}/stop` | `systemctl stop <unit>` — requires auth; 404 if `unit: null` |
| POST | `/api/service/{id}/restart` | `systemctl restart <unit>` — requires auth; 404 if `unit: null` |
| GET | `/api/service/{id}/logs` | SSE stream of `journalctl -u <unit> -f` — requires auth; 404 if `unit: null` |
| GET | `/wiki/{page}` | Render wiki Markdown page |

Control endpoints require authentication. `/api/status` and wiki pages are readable without auth (LAN-only, low risk).

### Live Log Streaming (SSE)
```python
# Simplified — actual implementation uses asyncio subprocess
async def stream_logs(unit: str):
    proc = await asyncio.create_subprocess_exec(
        "journalctl", "-u", unit, "-f", "-n", "50",
        stdout=asyncio.subprocess.PIPE
    )
    async for line in proc.stdout:
        yield f"data: {line.decode().rstrip()}\n\n"
```
The browser-side `logs.js` opens an `EventSource`, appends lines to a `<pre>` panel, and closes the stream when the panel is dismissed.

---

## 6. Wiki Content Plan

| Page | Contents | Auto-generated? |
|------|----------|----------------|
| `index.md` | All installed services: name, domain, port, URL, description | Yes — from services.yaml |
| `ports.md` | Full port reference table with auto-start status | Yes — from services.yaml |
| `llm-stack.md` | Architecture, startup order, GPU assignment, model switching, LiteLLM config, known V100 quirks | No |
| `media.md` | Jellyfin setup, GTX 1080 transcoding, library paths, Docker config | No |
| `storage-backup.md` | Drive layout, mount points, Kopia repo init, backup schedule, retention, recovery procedure | No |
| `system.md` | Hardware overview, XRDP setup, Samba/NFS, UFW rules, cooling | No |
| `recovery.md` | Emergency recovery runbook (distilled from storage spec) | No |

Pages are split when they exceed comfortable reading length. No premature splitting — start consolidated, split on demand.

---

## 7. Implementation Phases

### Phase 1 — Text Menu (dc1-menu)
1. Create `/etc/dc1/services.yaml` with all current services
2. Write `/usr/local/bin/dc1-menu`:
   - Top-level dashboard that reads manifest for status display
   - Four domain submenus (porting all existing `llm-menu` logic into LLM submenu)
   - Media, Storage & Backup, System submenus with new actions
   - `switch_model`, `download_model_prompt`, quality tests, MCP test, benchmark — all ported from `llm-menu`
3. Update `.bashrc` with SSH auto-launch guard
4. Remove `llm-menu` alias, add `dc1-menu` alias as fallback

### Phase 2 — Web Portal (dc1-portal)
1. Create `/etc/dc1/portal.env` with password + generated session secret; set permissions `root:charles 640`
2. Add `sudoers` rule at `/etc/sudoers.d/dc1-portal` granting charles passwordless `systemctl start/stop/restart` for all managed units
3. Scaffold FastAPI app: login/logout, `itsdangerous` session cookies, Jinja2 templates
4. Dashboard page: service cards reading from manifest, polling `/api/status` every 10s
5. Control API: start/stop/restart via systemctl subprocess; 404 guard for `unit: null` services
6. Live log streaming via SSE; Logs button hidden for `unit: null` services
7. Domain tabs (LLM / Media / Backup / System) with domain-specific actions
8. Wiki rendering: Markdown → HTML; auto-generate `index.md` and `ports.md` on startup and manifest hot-reload (both files gitignored)
9. Systemd service `/etc/systemd/system/dc1-portal.service`, auto-start enabled, runs as `charles`

---

## 8. Open Items / Future Work

| Item | Notes |
|------|-------|
| ntfy.sh alerts | Portal could show push notification config and test button |
| Mobile layout | Portal should be usable on phone; service cards stack to single column |
| Dark/light theme toggle | Low priority — dark mode is fine for a server management tool |
| Backup history graph | Show Kopia backup history as a simple timeline in the Backup tab |
| Model VRAM calculator | LLM tab: show estimated VRAM usage for loaded models |
