# seabryd-stack-1-install

One-command installer for the SeaBryd AI Stack v1 — a reproducible, opinionated Claude Code environment.

## Quick Start

```bash
export GITHUB_TOKEN="your_token"
export ANTHROPIC_API_KEY="your_key"
npx seabryd-stack-1-install
```

## What It Installs

**Plugins (7):** superpowers, code-review, context7, frontend-design, github, skill-creator, claude-md-management

**MCP Servers (4):** JContextMunch, Context-Mode, GitNexus, Sequential-thinking

**Configuration:**
- SeaBryd base CLAUDE.md with workflow defaults
- Hook scripts for startup health check and review triggers
- MCP server configurations
- Plugin enablement

## Verify Installation

```bash
npx seabryd-stack-1-install --verify
```

## Config Drop (Alternative)

Clone this repo and copy the `config-drop/` contents to `~/.claude/`, then verify:

```bash
npx seabryd-stack-1-install --verify
```

## Per-Project Setup

After stack installation, index each project:

```bash
npx gitnexus analyze
```

## Required Environment Variables

| Variable | Purpose |
|---|---|
| `GITHUB_TOKEN` | GitHub integration, private repo indexing |
| `ANTHROPIC_API_KEY` | AI-powered code/doc indexing |

## GitHub Plugin Setup

The GitHub plugin (official MCP server) is included in the stack but requires additional configuration to function properly.

### Configuration

The GitHub plugin connects via HTTP to `https://api.githubcopilot.com/mcp/` and requires authentication.

**Add to your environment:**

```bash
export GITHUB_PERSONAL_ACCESS_TOKEN="your_github_personal_access_token"
```

### Getting a Personal Access Token

1. Go to [GitHub Settings → Developer settings → Personal access tokens (classic)](https://github.com/settings/tokens)
2. Click "Generate new token (classic)"
3. Give it a descriptive name (e.g., "SeaBryd Claude Code")
4. Select scopes:
   - `repo` (full control of private repositories)
   - `read:user` (read user profile data)
   - `gist` (create gists)
5. Click "Generate token" and copy it immediately (you won't be able to see it again)
6. Add it to your shell profile or pass it when running Claude Code

### Verification

After setting `GITHUB_PERSONAL_ACCESS_TOKEN`, verify the plugin loads without errors:

```bash
npx seabryd-stack-1-install --verify
```

The GitHub plugin should show as active with no errors.

## License

MIT
