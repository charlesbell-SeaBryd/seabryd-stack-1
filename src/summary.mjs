export function formatSummary({ envResult, pluginResults, mcpResult, claudeMdResult, versionResult, healthReport }) {
  const lines = [];

  lines.push('');
  lines.push('╔══════════════════════════════════════════╗');
  lines.push('║   SeaBryd AI Stack v1 — Install Summary  ║');
  lines.push('╚══════════════════════════════════════════╝');
  lines.push('');

  lines.push(`Environment Variables: ${envResult.ok ? 'OK' : 'MISSING'}`);

  if (pluginResults) {
    const ok = pluginResults.filter(r => r.ok).length;
    const fail = pluginResults.filter(r => !r.ok).length;
    lines.push(`Plugins: ${ok} installed, ${fail} failed`);
    for (const r of pluginResults.filter(r => !r.ok)) {
      lines.push(`  - ${r.name}: ${r.error}`);
    }
  }

  if (mcpResult) {
    lines.push(`MCP Servers: ${mcpResult.configured.length} configured (${mcpResult.configured.join(', ')})`);
  }

  if (claudeMdResult) {
    if (claudeMdResult.backedUp) {
      lines.push(`CLAUDE.md: Written (backup at ${claudeMdResult.backupPath})`);
    } else {
      lines.push('CLAUDE.md: Written (no existing file to back up)');
    }
  }

  if (versionResult) {
    lines.push(`Version: v${versionResult.major} installed at ${versionResult.installed}`);
  }

  lines.push('');
  lines.push(healthReport);
  lines.push('');

  return lines.join('\n');
}
