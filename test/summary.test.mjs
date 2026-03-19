import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { formatSummary } from '../src/summary.mjs';

describe('formatSummary', () => {
  const baseInput = {
    envResult: { ok: true, missing: [] },
    pluginResults: [{ name: 'superpowers', ok: true }, { name: 'github', ok: false, error: 'timeout' }],
    mcpResult: { configured: ['jcontextmunch', 'context-mode'] },
    claudeMdResult: { backedUp: false, backupPath: null, diff: null },
    versionResult: { major: 1, installed: '2026-03-18T00:00:00Z' },
    healthReport: 'Stack is healthy.',
  };

  it('includes header', () => {
    const output = formatSummary(baseInput);
    assert.ok(output.includes('SeaBryd AI Stack'));
  });

  it('shows plugin install counts', () => {
    const output = formatSummary(baseInput);
    assert.ok(output.includes('1 installed'));
    assert.ok(output.includes('1 failed'));
  });

  it('shows failed plugin details', () => {
    const output = formatSummary(baseInput);
    assert.ok(output.includes('github'));
    assert.ok(output.includes('timeout'));
  });

  it('shows backup info when present', () => {
    const input = { ...baseInput, claudeMdResult: { backedUp: true, backupPath: '/tmp/backup', diff: 'diff' } };
    const output = formatSummary(input);
    assert.ok(output.includes('backup'));
  });

  it('includes health report', () => {
    const output = formatSummary(baseInput);
    assert.ok(output.includes('Stack is healthy'));
  });
});
