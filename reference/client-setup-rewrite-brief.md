# client-setup.sh Rewrite Brief

**Date:** 2026-03-23
**Machine:** Lennox Mutant (Linux Mint)
**Author:** Charles (via Claude Code session)

---

## Your Task

Rewrite `~/client-setup.sh` so it works on a **fresh, clean Linux Mint installation**.

The current script is broken in several ways (detailed below). You are replacing it entirely.
Save the new script to `~/client-setup.sh`, make it executable (`chmod +x`).

---

## Context

This machine runs a SeaBryd LLM stack on a local server (`dc1.seabryd.local` / `192.168.50.237`).
The LiteLLM proxy runs on port 4000 with API key `llmpass`.

Claude Code is the primary client. Two modes of operation:
- `claude` — routes to Anthropic cloud (uses OAuth credentials)
- `claude-local` — routes to dc1 local LiteLLM stack (uses API key only, no OAuth)

---

## What the Current Script Does Wrong

### 1. Stale model name in inference test
Line 236 references `local-coder [Qwen3-Coder-Next-80B]` — this model no longer exists on dc1.

**Current dc1 models (verified live):**
```
local-coder [Qwen3-Coder-Next-UD-IQ4_XS]
local-reasoner [gpt-oss-120b-F16]
```

### 2. `claude-local` is an alias, not a function
Current alias:
```bash
alias claude-local='ANTHROPIC_BASE_URL="http://dc1.seabryd.local:4000" ANTHROPIC_API_KEY="llmpass" claude'
```

Two problems:
- **Auth conflict warning**: Claude Code sees both `ANTHROPIC_API_KEY` env var AND `~/.claude/.credentials.json` OAuth token simultaneously, and prints "⚠ Auth conflict: Both a token (claude.ai) and an API key (ANTHROPIC_API_KEY) are set."
- **No default model**: Claude Code tries to use `claude-sonnet-4-6` (its default) against dc1, which doesn't have that model, causing a 400 error.

### 3. Assumes Claude Code is already installed
On a fresh Linux Mint machine, Node.js, npm, and Claude Code are not installed. The script just fails with "Claude Code not found."

### 4. No `/etc/skel/.claude/` skeleton setup
New users on the machine get no Claude Code plugin configuration.

### 5. `~/.profile` PATH issue
Claude Code auto-installs itself to `~/.local/bin/claude` after each update, which shadows `/usr/local/bin/claude` (the system-wide install) if `~/.local/bin` is prepended to PATH. The script should ensure `~/.local/bin` is appended (not prepended) in `~/.profile`.

---

## What the New Script Must Do

### Modes (preserve from current script)
- `bash client-setup.sh` — default setup mode
- `bash client-setup.sh --status` — read-only status check
- `bash client-setup.sh --rollback` — restore from backup

### Setup Mode — Detection + Confirmation Menu

Before making any changes, the script must:

1. **Detect Node.js**: `which node` or `node --version`
2. **Detect Claude Code installation type**:
   - System-wide: `/usr/local/bin/claude` exists
   - User-local only: `~/.local/bin/claude` exists but not `/usr/local/bin/claude`
   - Not installed: neither exists
3. **Print a summary** of what was found and what the script will do
4. **Ask the user to confirm** before proceeding

Example confirmation menu:
```
========================================
  dc1 LLM Stack — Client Setup
========================================

  Detected state:
  ✓  Node.js v20.x found
  ✗  Claude Code NOT installed system-wide
     (found user-local install at ~/.local/bin/claude)

  This script will:
  → Install Claude Code system-wide: sudo npm install -g @anthropic-ai/claude-code
  → Fix PATH in ~/.profile (append ~/.local/bin, not prepend)
  → Create /etc/skel/.claude/ plugin skeleton
  → Add dc1.seabryd.local to /etc/hosts
  → Write claude-local shell function to ~/.bashrc
  → Test dc1 connectivity and inference

  Proceed? [y/N]:
```

### Node.js Installation (if missing)

Install via apt:
```bash
sudo apt-get update
sudo apt-get install -y nodejs npm
```

After install, verify `node --version` and `npm --version` succeed before continuing.

### Claude Code System-Wide Installation (if not system-wide)

```bash
sudo npm install -g @anthropic-ai/claude-code
```

Verify `/usr/local/bin/claude --version` succeeds before continuing.

### PATH Fix in `~/.profile`

The default Ubuntu/Mint `.profile` prepends `~/.local/bin` to PATH:
```bash
PATH="$HOME/.local/bin:$PATH"   # WRONG — causes shadowing
```

Change it to append:
```bash
PATH="$PATH:$HOME/.local/bin"   # CORRECT
```

The script should check for this pattern and fix it if found. If `~/.profile` doesn't have this line at all, do nothing (system PATH is fine).

### `/etc/skel/.claude/` Skeleton Setup

Create `/etc/skel/.claude/settings.local.json`:
```json
{
  "model": "sonnet",
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Skill",
        "hooks": [
          {
            "type": "command",
            "command": "npx -y ccstatusline@latest --hook"
          }
        ]
      }
    ],
    "UserPromptSubmit": [
      {
        "hooks": [
          {
            "type": "command",
            "command": "npx -y ccstatusline@latest --hook"
          }
        ]
      }
    ]
  },
  "statusLine": {
    "type": "command",
    "command": "npx -y ccstatusline@latest",
    "padding": 0
  },
  "enabledPlugins": {
    "superpowers@claude-plugins-official": true,
    "context7@claude-plugins-official": true,
    "frontend-design@claude-plugins-official": true,
    "code-review@claude-plugins-official": true,
    "github@claude-plugins-official": false,
    "claude-md-management@claude-plugins-official": true,
    "skill-creator@claude-plugins-official": true,
    "context-mode@context-mode": true
  },
  "extraKnownMarketplaces": {
    "context-mode": {
      "source": {
        "source": "github",
        "repo": "mksglu/claude-context-mode"
      }
    }
  },
  "skipDangerousModePermissionPrompt": true
}
```

Create `/etc/skel/.claude/settings.json`:
```json
{
  "permissions": {
    "allow": [],
    "deny": []
  }
}
```

Validate both files with `python3 -m json.tool` before continuing.

Also create `~/provision-claude-user.sh` (idempotent provisioning script for existing users):
```bash
#!/bin/bash
# Usage: sudo provision-claude-user.sh <username>
set -e
USERNAME="${1:?Usage: $0 <username>}"
id "$USERNAME" > /dev/null 2>&1 || { echo "ERROR: user '$USERNAME' does not exist"; exit 1; }
USERHOME=$(getent passwd "$USERNAME" | cut -d: -f6)
CLAUDE_DIR="$USERHOME/.claude"
SKEL_DIR="/etc/skel/.claude"

mkdir -p "$CLAUDE_DIR"

for src in "$SKEL_DIR"/*; do
  fname=$(basename "$src")
  dest="$CLAUDE_DIR/$fname"
  if [ -e "$dest" ]; then
    echo "SKIPPED (exists): $dest"
  else
    cp "$src" "$dest"
    echo "COPIED: $dest"
  fi
done

chown -R "$USERNAME:$USERNAME" "$CLAUDE_DIR"
echo "Done. Ownership set to $USERNAME:$USERNAME"
```

Make it executable: `chmod +x ~/provision-claude-user.sh`

### `/etc/hosts` Entry

Same logic as current script — add if missing, update if stale IP:
```
192.168.50.237  dc1.seabryd.local dc1
```

### `claude-local` Shell Function (replaces alias)

Write this to `~/.bashrc` inside the `# SeaBryd LLM Stack` marker block.
**This must be a shell function, not an alias.** The function hides the OAuth credentials file in a subshell so Claude Code sees only the API key — no auth conflict warning.

```bash
# SeaBryd LLM Stack ──────────────────────────────────────────────────────────
# claude-local: routes Claude Code through dc1's local LLM stack
# Normal 'claude' still uses Anthropic cloud.

claude-local() {
  local _creds _hide
  _creds="$HOME/.claude/.credentials.json"
  _hide="${_creds}.hidden"
  (
    [ -f "$_creds" ] && mv "$_creds" "$_hide"
    trap '[ -f "$_hide" ] && mv "$_hide" "$_creds"' EXIT INT TERM HUP
    ANTHROPIC_BASE_URL="http://dc1.seabryd.local:4000" \
    ANTHROPIC_API_KEY="llmpass" \
    command claude --model "local-coder [Qwen3-Coder-Next-UD-IQ4_XS]" "$@"
  )
  [ -f "$_hide" ] && mv "$_hide" "$_creds"
  return 0
}

claude-local-ip() {
  local _creds _hide
  _creds="$HOME/.claude/.credentials.json"
  _hide="${_creds}.hidden"
  (
    [ -f "$_creds" ] && mv "$_creds" "$_hide"
    trap '[ -f "$_hide" ] && mv "$_hide" "$_creds"' EXIT INT TERM HUP
    ANTHROPIC_BASE_URL="http://192.168.50.237:4000" \
    ANTHROPIC_API_KEY="llmpass" \
    command claude --model "local-coder [Qwen3-Coder-Next-UD-IQ4_XS]" "$@"
  )
  [ -f "$_hide" ] && mv "$_hide" "$_creds"
  return 0
}
# SeaBryd LLM Stack end ──────────────────────────────────────────────────────
```

**Why this works:**
- The subshell `(...)` is a separate process. `mv` inside it is invisible to the parent shell.
- The `trap` ensures `.credentials.json` is restored even if Claude Code crashes or the user hits Ctrl+C.
- The `mv` after the subshell is a safety net for edge cases where the trap didn't fire.
- `command claude` bypasses any alias/function named `claude` to reach the binary directly.

**Skip writing the function if `# SeaBryd LLM Stack` marker already present** (idempotent).

### Connectivity Test

Same as current script — ping dc1, query `/v1/models` endpoint.

### Inference Test

Use the correct current model name:
```bash
curl -sf --max-time 30 "http://dc1.seabryd.local:4000/v1/chat/completions" \
  -H "Content-Type: application/json" \
  -H "Authorization: Bearer llmpass" \
  -d '{"model":"local-coder [Qwen3-Coder-Next-UD-IQ4_XS]","messages":[{"role":"user","content":"Reply with only the word PONG"}],"max_tokens":10}'
```

---

## Status Mode (`--status`)

Check and report (read-only, no changes):
- Node.js installed? Version?
- Claude Code installed system-wide? (`/usr/local/bin/claude --version`)
- Claude Code installed user-local? (`~/.local/bin/claude`)
- PATH order in `~/.profile` — is `~/.local/bin` appended correctly?
- `/etc/hosts` entry for dc1?
- dc1 reachable (ping)?
- LiteLLM responding (`/v1/models`)?
- `# SeaBryd LLM Stack` block present in `~/.bashrc`?
- `claude-local` is a function (not alias)?
- `/etc/skel/.claude/` skeleton exists?
- Latest backup location

---

## Rollback Mode (`--rollback`)

Same as current script — restore `/etc/hosts` and `~/.bashrc` from latest backup in `~/.llm-client-backups/`.

---

## Constants (do not hardcode elsewhere)

```bash
DC1_IP="192.168.50.237"
DC1_HOST="dc1.seabryd.local"
DC1_ALIAS="dc1"
LITELLM_PORT=4000
LITELLM_KEY="llmpass"
LOCAL_CODER_MODEL="local-coder [Qwen3-Coder-Next-UD-IQ4_XS]"
LOCAL_REASONER_MODEL="local-reasoner [gpt-oss-120b-F16]"
MARKER="# SeaBryd LLM Stack"
BACKUP_DIR="$HOME/.llm-client-backups"
```

---

## dc1 Server-Side Setup

The script should also verify (and guide the user through) two dc1 server-side configurations. These require SSH access to dc1.

### Model Aliases (so Claude Code's `/model` picker works)

Claude Code's `/model` picker is hardcoded to Anthropic model names. It does NOT query the API endpoint for available models. To make `/model` work with local models, dc1's LiteLLM proxy needs `model_aliases` that map Anthropic names to local models.

Add to dc1's LiteLLM config YAML:
```yaml
model_aliases:
  claude-sonnet-4-6: "local-coder [Qwen3-Coder-Next-UD-IQ4_XS]"
  claude-opus-4-6: "local-reasoner [gpt-oss-120b-F16]"
  claude-haiku-4-5: "local-coder [Qwen3-Coder-Next-UD-IQ4_XS]"
```

**Mapping logic:**
- User picks **Sonnet** in `/model` → routes to `local-coder` (Qwen3 — everyday coding model)
- User picks **Opus** in `/model` → routes to `local-reasoner` (GPT-OSS 120B — heavy reasoning)
- User picks **Haiku** in `/model` → routes to `local-coder` (no small model on dc1)

After adding aliases, restart the LiteLLM proxy on dc1.

### Context Window Size (so Claude Code's system prompt fits)

Claude Code sends ~33,000 tokens of system prompt (with plugins enabled). The coder model's llama-server currently loads with `n_ctx=16384`, which is too small.

On dc1, find the llama-server launch commands for both model servers and increase `--ctx-size`:

| Port | Model | Current `n_ctx` | Required minimum |
|---|---|---|---|
| 8080 | local-coder (Qwen3) | 16384 | 40960 |
| 8081 | local-reasoner (GPT-OSS 120B) | unknown | 40960 |

```bash
# Find current launch config on dc1:
ps aux | grep llama-server
# Change --ctx-size to at least 40960 in the launch config
```

Restart both model servers after changing.

### What the Script Should Do

The script cannot SSH into dc1 automatically. Instead, it should:

1. **Test for model aliases**: Send a request with `model: claude-sonnet-4-6` to dc1. If it gets a 400 "Invalid model name", print:
   ```
   ⚠  dc1 model aliases not configured.
      SSH into dc1 and add model_aliases to the LiteLLM config.
      See: ~/docs/dc1-changes.md for instructions.
   ```

2. **Test for context window**: Send an inference test. If it gets "exceeds the available context size", print:
   ```
   ⚠  dc1 context window too small for Claude Code.
      SSH into dc1 and increase --ctx-size to at least 40960.
      See: ~/docs/dc1-changes.md for instructions.
   ```

3. If both tests pass, print success.

### dc1 Architecture Reference

```
dc1.seabryd.local (192.168.50.237)
├── LiteLLM proxy (:4000) — API key: "llmpass"
│   ├── local-coder  → llama-server on 127.0.0.1:8080
│   └── local-reasoner → llama-server on 127.0.0.1:8081
```

---

## Testing Checklist

After running the script, verify:

- [ ] `node --version` → installed
- [ ] `/usr/local/bin/claude --version` → system-wide install
- [ ] `which claude` → `/usr/local/bin/claude` (not `~/.local/bin/claude`)
- [ ] `grep 'local/bin' ~/.profile` → `PATH="$PATH:$HOME/.local/bin"` (appended)
- [ ] `ls /etc/skel/.claude/` → `settings.json` and `settings.local.json` present
- [ ] `python3 -m json.tool /etc/skel/.claude/settings.local.json` → valid
- [ ] `grep 'dc1.seabryd.local' /etc/hosts` → entry present
- [ ] `source ~/.bashrc && type claude-local` → `claude-local is a function`
- [ ] `claude-local -p "say hi"` → no auth conflict warning, routes to dc1, gets response
- [ ] `claude -p "say hi"` → routes to Anthropic cloud (unaffected)
- [ ] Open fresh shell: `env | grep -iE 'ANTHROPIC|BASE_URL'` → empty
- [ ] dc1 alias test: `curl ... -d '{"model":"claude-sonnet-4-6",...}'` → routes to local-coder (not 400)
- [ ] dc1 alias test: `curl ... -d '{"model":"claude-opus-4-6",...}'` → routes to local-reasoner (not 400)
- [ ] `claude-local` interactive → `/model` → pick Sonnet → works (routes to local-coder)
- [ ] `claude-local` interactive → `/model` → pick Opus → works (routes to local-reasoner)
