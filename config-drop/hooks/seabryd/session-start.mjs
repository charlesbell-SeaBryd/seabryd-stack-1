// hooks/session-start.mjs
// SessionStart hook for SeaBryd AI Stack.
// Reads Claude Code hook JSON from stdin, runs health check, outputs additionalContext.

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';

const CLAUDE_DIR = path.join(os.homedir(), '.claude');

export function buildStartupContext({
  envVarsOk,
  missingVars = [],
  claudeMdExists,
  versionExists,
  mcpJsonExists,
  gitnexusIndexExists = true,
  inProgressSpecs = [],
  inProgressPlans = [],
}) {
  const lines = [];

  lines.push('## SeaBryd AI Stack — Startup Health Check');
  lines.push('');

  const issues = [];
  if (!envVarsOk) issues.push(`Missing env vars: ${missingVars.join(', ')}`);
  if (!claudeMdExists) issues.push('Base CLAUDE.md not found at ~/.claude/CLAUDE.md');
  if (!versionExists) issues.push('Stack version file missing');
  if (!mcpJsonExists) issues.push('MCP config missing');

  if (issues.length === 0) {
    lines.push('Stack is healthy. All checks passed.');
  } else {
    lines.push('Issues found:');
    for (const issue of issues) {
      lines.push(`- ${issue}`);
    }
    lines.push('');
    lines.push('Recommend fixing these before proceeding. Do not auto-fix — wait for developer approval.');
  }

  if (!gitnexusIndexExists) {
    lines.push('');
    lines.push('No GitNexus index found for this project. Run `npx gitnexus analyze` to index the codebase.');
  }

  if (inProgressSpecs.length > 0 || inProgressPlans.length > 0) {
    lines.push('');
    lines.push("## Here's where you left off");
    for (const spec of inProgressSpecs) {
      lines.push(`- In-progress spec: ${path.basename(spec)}`);
    }
    for (const plan of inProgressPlans) {
      lines.push(`- In-progress plan: ${path.basename(plan)}`);
    }
  }

  return lines.join('\n');
}

function findRecentFiles(dir) {
  try {
    if (!fs.existsSync(dir)) return [];
    const sevenDaysAgo = Date.now() - 7 * 24 * 60 * 60 * 1000;
    return fs.readdirSync(dir)
      .filter(f => f.endsWith('.md'))
      .filter(f => {
        const stat = fs.statSync(path.join(dir, f));
        return stat.mtimeMs > sevenDaysAgo;
      })
      .map(f => path.join(dir, f));
  } catch {
    return [];
  }
}

function runHook() {
  let input;
  try {
    const raw = fs.readFileSync(0, 'utf-8');
    input = JSON.parse(raw);
  } catch {
    process.exit(0);
  }

  const cwd = input.cwd || process.cwd();

  const envVarsOk = !!(process.env.GITHUB_TOKEN?.trim() && process.env.ANTHROPIC_API_KEY?.trim());
  const missingVars = [];
  if (!process.env.GITHUB_TOKEN?.trim()) missingVars.push('GITHUB_TOKEN');
  if (!process.env.ANTHROPIC_API_KEY?.trim()) missingVars.push('ANTHROPIC_API_KEY');

  const claudeMdExists = fs.existsSync(path.join(CLAUDE_DIR, 'CLAUDE.md'));
  const versionExists = fs.existsSync(path.join(CLAUDE_DIR, 'seabryd-stack-version.json'));
  const mcpJsonExists = fs.existsSync(path.join(CLAUDE_DIR, '.mcp.json'));
  const gitnexusIndexExists = fs.existsSync(path.join(cwd, '.gitnexus', 'meta.json'));

  const specsDir = path.join(cwd, 'docs', 'superpowers', 'specs');
  const plansDir = path.join(cwd, 'docs', 'superpowers', 'plans');
  const inProgressSpecs = findRecentFiles(specsDir);
  const inProgressPlans = findRecentFiles(plansDir);

  const context = buildStartupContext({
    envVarsOk,
    missingVars,
    claudeMdExists,
    versionExists,
    mcpJsonExists,
    gitnexusIndexExists,
    inProgressSpecs,
    inProgressPlans,
  });

  const output = {
    hookSpecificOutput: {
      hookEventName: 'SessionStart',
      additionalContext: context,
    },
  };

  console.log(JSON.stringify(output));
}

let isDirectRun = false;
try {
  isDirectRun = process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(new URL(import.meta.url).pathname);
} catch { /* not direct run */ }
if (isDirectRun) {
  runHook();
}
