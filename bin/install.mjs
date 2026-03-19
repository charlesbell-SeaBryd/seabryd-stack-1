#!/usr/bin/env node
// bin/install.mjs

import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { fileURLToPath } from 'node:url';
import { checkEnvVars } from '../src/env-check.mjs';
import { installPlugins, buildPluginEnableConfig } from '../src/plugins.mjs';
import { configureMcpServers } from '../src/mcp-servers.mjs';
import { writeClaudeMd } from '../src/claude-md.mjs';
import { buildHooksForSettings } from '../src/hooks.mjs';
import { installHookScripts, resolveHookPaths } from '../src/hook-installer.mjs';
import { installStatusline } from '../src/statusline.mjs';
import { readSettings, writeSettings, mergeSettings } from '../src/settings.mjs';
import { checkFiles, checkSettingsConfig, formatHealthReport } from '../src/health-check.mjs';
import { writeVersion, readVersion } from '../src/version.mjs';
import { formatSummary } from '../src/summary.mjs';
import { PLUGINS } from '../config/plugins.mjs';
import { MCP_SERVERS } from '../config/mcp-servers.mjs';
import { HOOKS_CONFIG } from '../config/hooks.mjs';

const args = process.argv.slice(2);
const isVerify = args.includes('--verify');
const isHelp = args.includes('--help') || args.includes('-h');

const CLAUDE_DIR = path.join(os.homedir(), '.claude');
const SETTINGS_PATH = path.join(CLAUDE_DIR, 'settings.json');
const CLAUDE_MD_PATH = path.join(CLAUDE_DIR, 'CLAUDE.md');
const MCP_JSON_PATH = path.join(CLAUDE_DIR, '.mcp.json');
const VERSION_PATH = path.join(CLAUDE_DIR, 'seabryd-stack-version.json');
const HOOKS_SOURCE_DIR = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'hooks');
const HOOKS_TARGET_DIR = path.join(CLAUDE_DIR, 'hooks', 'seabryd');

if (isHelp) {
  console.log(`
seabryd-stack-1-install — SeaBryd AI Stack v1 Installer

Usage:
  npx seabryd-stack-1-install           Full installation
  npx seabryd-stack-1-install --verify  Verify existing installation (no changes)
  npx seabryd-stack-1-install --help    Show this help

Required environment variables:
  GITHUB_TOKEN        GitHub Personal Access Token
  ANTHROPIC_API_KEY   Anthropic API Key
`);
  process.exit(0);
}

async function main() {
  console.log('SeaBryd AI Stack v1 — Installer');
  console.log('─'.repeat(40));

  // Step 1: Check env vars
  console.log('\nChecking environment variables...');
  const envResult = checkEnvVars();
  if (!envResult.ok) {
    console.error('\n' + envResult.instructions);
    process.exit(1);
  }
  console.log('  Environment variables: OK');

  if (isVerify) {
    // Verify mode: only run health check, no modifications
    console.log('\nRunning health check (verify mode — no changes)...');
    const fileCheck = checkFiles({ claudeMdPath: CLAUDE_MD_PATH, versionPath: VERSION_PATH, mcpJsonPath: MCP_JSON_PATH });
    const settings = readSettings(SETTINGS_PATH);
    const pluginKeys = PLUGINS.map(p => `${p.name}@${p.marketplace}`);
    const settingsCheck = checkSettingsConfig(settings, pluginKeys);
    const healthReport = formatHealthReport([
      { name: 'Environment variables', ok: true, issues: [] },
      fileCheck,
      settingsCheck,
    ]);
    console.log('\n' + healthReport);
    const allOk = fileCheck.ok && settingsCheck.ok;
    process.exit(allOk ? 0 : 1);
  }

  // Ensure ~/.claude/ directory exists (fresh machine support)
  fs.mkdirSync(CLAUDE_DIR, { recursive: true });

  // Step 2: Install plugins
  console.log('\nInstalling plugins...');
  const pluginResults = installPlugins(PLUGINS);
  for (const r of pluginResults) {
    console.log(`  ${r.ok ? '[OK]' : '[FAIL]'} ${r.name}${r.error ? ': ' + r.error : ''}`);
  }

  // Step 3: Configure MCP servers
  console.log('\nConfiguring MCP servers...');
  const mcpResult = configureMcpServers(MCP_JSON_PATH, MCP_SERVERS);
  console.log(`  Configured: ${mcpResult.configured.join(', ')}`);

  // Step 4b: Install hook scripts
  console.log('\nInstalling hook scripts...');
  const hookInstallResult = installHookScripts(HOOKS_SOURCE_DIR, HOOKS_TARGET_DIR);
  console.log(`  Installed: ${hookInstallResult.installed.join(', ')} to ${HOOKS_TARGET_DIR}`);

  // Step 4: Write CLAUDE.md
  console.log('\nWriting SeaBryd base CLAUDE.md...');
  const claudeMdResult = writeClaudeMd(CLAUDE_MD_PATH);
  if (claudeMdResult.backedUp) {
    console.log(`  Backed up existing to: ${claudeMdResult.backupPath}`);
    console.log('  Diff between old and new:');
    console.log(claudeMdResult.diff);
  }
  console.log('  CLAUDE.md written');

  // Step 5: Configure hooks + Step 7: Update settings.json
  console.log('\nConfiguring hooks and settings...');
  const existingSettings = readSettings(SETTINGS_PATH);
  const resolvedHooks = resolveHookPaths(HOOKS_CONFIG, HOOKS_TARGET_DIR);
  const hooksForSettings = buildHooksForSettings(resolvedHooks);
  const enabledPlugins = buildPluginEnableConfig(PLUGINS);
  const updates = {
    enabledPlugins,
    hooks: hooksForSettings,
  };
  const merged = mergeSettings(existingSettings, updates);
  writeSettings(SETTINGS_PATH, merged);
  console.log('  settings.json updated');

  // Step 6: Install ccstatusline
  console.log('\nInstalling ccstatusline...');
  const statuslineResult = installStatusline();
  console.log(`  ccstatusline: ${statuslineResult.ok ? 'OK' : 'FAILED'}`);

  // Write version file
  const versionResult = writeVersion(VERSION_PATH, 1);
  console.log(`  Version file written: v${versionResult.major}`);

  // Step 8: Health check
  console.log('\nRunning health check...');
  const fileCheck = checkFiles({ claudeMdPath: CLAUDE_MD_PATH, versionPath: VERSION_PATH, mcpJsonPath: MCP_JSON_PATH });
  const updatedSettings = readSettings(SETTINGS_PATH);
  const pluginKeys = PLUGINS.map(p => `${p.name}@${p.marketplace}`);
  const settingsCheck = checkSettingsConfig(updatedSettings, pluginKeys);
  const healthReport = formatHealthReport([
    { name: 'Environment variables', ok: true, issues: [] },
    fileCheck,
    settingsCheck,
  ]);

  // Step 9: Print summary
  const summary = formatSummary({
    envResult,
    pluginResults,
    mcpResult,
    claudeMdResult,
    versionResult,
    healthReport,
  });
  console.log(summary);
}

main().catch(err => {
  console.error('Installation failed:', err.message);
  process.exit(1);
});
