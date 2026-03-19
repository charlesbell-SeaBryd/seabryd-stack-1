import fs from 'node:fs';

export function checkFiles({ claudeMdPath, versionPath, mcpJsonPath }) {
  const issues = [];

  if (!fs.existsSync(claudeMdPath)) {
    issues.push(`CLAUDE.md not found at ${claudeMdPath}`);
  }
  if (!fs.existsSync(versionPath)) {
    issues.push(`Stack version file not found at ${versionPath}`);
  }
  if (!fs.existsSync(mcpJsonPath)) {
    issues.push(`MCP config not found at ${mcpJsonPath}`);
  }

  return { name: 'Stack files', ok: issues.length === 0, issues };
}

export function checkSettingsConfig(settings, requiredPluginKeys) {
  const issues = [];

  const enabled = settings.enabledPlugins || {};
  for (const key of requiredPluginKeys) {
    if (!enabled[key]) {
      issues.push(`Plugin not enabled: ${key}`);
    }
  }

  const hooks = settings.hooks || {};
  // PreToolUse hooks are self-registered by Context-Mode and GitNexus plugins — do not check here
  if (!hooks.PostToolUse?.length) issues.push('No PostToolUse hooks configured');
  if (!hooks.SessionStart?.length) issues.push('No SessionStart hooks configured');

  return { name: 'Settings config', ok: issues.length === 0, issues };
}

export function formatHealthReport(checks) {
  const lines = [];
  let allOk = true;

  lines.push('SeaBryd AI Stack — Health Check');
  lines.push('─'.repeat(40));

  for (const check of checks) {
    const status = check.ok ? '[OK]' : '[FAIL]';
    lines.push(`${status} ${check.name}`);
    if (!check.ok) {
      allOk = false;
      for (const issue of check.issues) {
        lines.push(`     - ${issue}`);
      }
    }
  }

  lines.push('─'.repeat(40));
  if (allOk) {
    lines.push('Stack is healthy. All checks passed.');
  } else {
    const failCount = checks.filter(c => !c.ok).length;
    lines.push(`${failCount} issue(s) found. See above for details.`);
  }

  return lines.join('\n');
}
