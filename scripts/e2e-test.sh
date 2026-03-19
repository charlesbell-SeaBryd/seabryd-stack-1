#!/bin/bash
# scripts/e2e-test.sh
# End-to-end test for seabryd-stack-1-install.
# Simulates a clean install by using a temporary HOME directory.
# Requires GITHUB_TOKEN and ANTHROPIC_API_KEY to be set.

set -euo pipefail

echo "SeaBryd Stack v1 — End-to-End Test"
echo "════════════════════════════════════"

# Check prerequisites
if [ -z "${GITHUB_TOKEN:-}" ] || [ -z "${ANTHROPIC_API_KEY:-}" ]; then
  echo "ERROR: GITHUB_TOKEN and ANTHROPIC_API_KEY must be set"
  exit 1
fi

# Create temp home directory
TEMP_HOME=$(mktemp -d)
echo "Using temporary HOME: $TEMP_HOME"

# Set up minimal environment
export HOME="$TEMP_HOME"
mkdir -p "$HOME/.claude"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PACKAGE_DIR="$(dirname "$SCRIPT_DIR")"

echo ""
echo "Step 1: Running installer..."
node "$PACKAGE_DIR/bin/install.mjs" 2>&1 || true
# Note: plugin install will fail without real claude CLI, but other steps should work

echo ""
echo "Step 2: Verifying files..."
PASS=0
FAIL=0

check_file() {
  if [ -f "$1" ]; then
    echo "  [OK] $1"
    PASS=$((PASS + 1))
  else
    echo "  [FAIL] $1 not found"
    FAIL=$((FAIL + 1))
  fi
}

check_file "$HOME/.claude/CLAUDE.md"
check_file "$HOME/.claude/settings.json"
check_file "$HOME/.claude/.mcp.json"
check_file "$HOME/.claude/seabryd-stack-version.json"
check_file "$HOME/.claude/hooks/seabryd/session-start.mjs"
check_file "$HOME/.claude/hooks/seabryd/review-trigger.mjs"

echo ""
echo "Step 3: Verifying settings.json content..."
if node -e "
const fs = require('fs');
const s = JSON.parse(fs.readFileSync('$HOME/.claude/settings.json', 'utf-8'));
const plugins = Object.keys(s.enabledPlugins || {});
const hooks = Object.keys(s.hooks || {});
if (plugins.length < 7) { console.error('Missing plugins:', plugins.length); process.exit(1); }
if (!hooks.includes('SessionStart')) { console.error('Missing SessionStart hooks'); process.exit(1); }
if (!hooks.includes('PostToolUse')) { console.error('Missing PostToolUse hooks'); process.exit(1); }
console.log('  [OK] settings.json has', plugins.length, 'plugins and', hooks.length, 'hook types');
" 2>&1; then
  PASS=$((PASS + 1))
else
  FAIL=$((FAIL + 1))
fi

echo ""
echo "Step 4: Running --verify..."
node "$PACKAGE_DIR/bin/install.mjs" --verify 2>&1 || true

echo ""
echo "════════════════════════════════════"
echo "Results: $PASS passed, $FAIL failed"

# Cleanup
rm -rf "$TEMP_HOME"

if [ "$FAIL" -gt 0 ]; then
  echo "E2E TEST FAILED"
  exit 1
else
  echo "E2E TEST PASSED"
  exit 0
fi
