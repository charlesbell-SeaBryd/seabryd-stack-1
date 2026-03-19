import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { checkFiles, checkSettingsConfig, formatHealthReport } from '../src/health-check.mjs';

describe('checkFiles', () => {
  let tmpDir;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('reports missing CLAUDE.md', () => {
    const result = checkFiles({
      claudeMdPath: path.join(tmpDir, 'CLAUDE.md'),
      versionPath: path.join(tmpDir, 'version.json'),
      mcpJsonPath: path.join(tmpDir, '.mcp.json'),
    });
    assert.equal(result.ok, false);
    assert.ok(result.issues.some(i => i.includes('CLAUDE.md')));
  });

  it('reports missing version file', () => {
    const claudePath = path.join(tmpDir, 'CLAUDE.md');
    fs.writeFileSync(claudePath, 'content');
    const result = checkFiles({
      claudeMdPath: claudePath,
      versionPath: path.join(tmpDir, 'nonexistent.json'),
      mcpJsonPath: path.join(tmpDir, '.mcp.json'),
    });
    assert.equal(result.ok, false);
    assert.ok(result.issues.some(i => i.includes('version')));
  });

  it('reports all present when files exist', () => {
    const claudePath = path.join(tmpDir, 'CLAUDE.md');
    const versionPath = path.join(tmpDir, 'version.json');
    const mcpPath = path.join(tmpDir, '.mcp.json');
    fs.writeFileSync(claudePath, 'content');
    fs.writeFileSync(versionPath, '{}');
    fs.writeFileSync(mcpPath, '{}');
    const result = checkFiles({ claudeMdPath: claudePath, versionPath, mcpJsonPath: mcpPath });
    assert.equal(result.ok, true);
  });
});

describe('checkSettingsConfig', () => {
  it('reports missing plugins', () => {
    const settings = { enabledPlugins: { 'superpowers@claude-plugins-official': true } };
    const requiredPlugins = ['superpowers@claude-plugins-official', 'code-review@claude-plugins-official'];
    const result = checkSettingsConfig(settings, requiredPlugins);
    assert.equal(result.ok, false);
    assert.ok(result.issues.some(i => i.includes('code-review')));
  });

  it('reports missing hooks', () => {
    const settings = { enabledPlugins: {} };
    const result = checkSettingsConfig(settings, []);
    assert.equal(result.ok, false);
    assert.ok(result.issues.some(i => i.includes('SessionStart')));
    assert.ok(result.issues.some(i => i.includes('PostToolUse')));
    assert.ok(!result.issues.some(i => i.includes('PreToolUse')));
  });

  it('reports ok when all plugins and hooks present', () => {
    const settings = {
      enabledPlugins: { 'a@m': true },
      hooks: { PostToolUse: [{}], SessionStart: [{}] },
    };
    const result = checkSettingsConfig(settings, ['a@m']);
    assert.equal(result.ok, true);
  });
});

describe('formatHealthReport', () => {
  it('formats a passing report', () => {
    const checks = [
      { name: 'env vars', ok: true, issues: [] },
      { name: 'files', ok: true, issues: [] },
    ];
    const report = formatHealthReport(checks);
    assert.ok(report.includes('env vars'));
    assert.ok(report.includes('OK'));
  });

  it('formats a failing report with issues', () => {
    const checks = [
      { name: 'env vars', ok: false, issues: ['GITHUB_TOKEN not set'] },
    ];
    const report = formatHealthReport(checks);
    assert.ok(report.includes('GITHUB_TOKEN'));
  });

  it('returns overall ok status', () => {
    const allPass = [{ name: 'a', ok: true, issues: [] }];
    const someFail = [{ name: 'a', ok: false, issues: ['x'] }];
    assert.ok(formatHealthReport(allPass).includes('healthy'));
    assert.ok(formatHealthReport(someFail).includes('issue'));
  });
});
