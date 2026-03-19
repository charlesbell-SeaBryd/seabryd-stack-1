import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { installHookScripts, resolveHookPaths } from '../src/hook-installer.mjs';

describe('installHookScripts', () => {
  let tmpDir;
  let sourceDir;
  let targetDir;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
    sourceDir = path.join(tmpDir, 'source');
    targetDir = path.join(tmpDir, 'target');
    fs.mkdirSync(sourceDir, { recursive: true });
    fs.writeFileSync(path.join(sourceDir, 'session-start.mjs'), 'export function test() {}');
    fs.writeFileSync(path.join(sourceDir, 'review-trigger.mjs'), 'export function test() {}');
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('copies hook scripts to target directory', () => {
    installHookScripts(sourceDir, targetDir);
    assert.ok(fs.existsSync(path.join(targetDir, 'session-start.mjs')));
    assert.ok(fs.existsSync(path.join(targetDir, 'review-trigger.mjs')));
  });

  it('creates target directory if it does not exist', () => {
    assert.ok(!fs.existsSync(targetDir));
    installHookScripts(sourceDir, targetDir);
    assert.ok(fs.existsSync(targetDir));
  });

  it('overwrites existing scripts (idempotent)', () => {
    fs.mkdirSync(targetDir, { recursive: true });
    fs.writeFileSync(path.join(targetDir, 'session-start.mjs'), 'old content');
    installHookScripts(sourceDir, targetDir);
    const content = fs.readFileSync(path.join(targetDir, 'session-start.mjs'), 'utf-8');
    assert.ok(content.includes('export function test'));
  });
});

describe('resolveHookPaths', () => {
  it('replaces placeholder with actual path', () => {
    const config = {
      SessionStart: [
        {
          matcher: 'startup',
          hooks: [{ type: 'command', command: 'node "~/.claude/hooks/seabryd/session-start.mjs"' }],
        },
      ],
    };
    const resolved = resolveHookPaths(config, '/home/user/.claude/hooks/seabryd');
    assert.ok(resolved.SessionStart[0].hooks[0].command.includes('/home/user/.claude/hooks/seabryd'));
    assert.ok(!resolved.SessionStart[0].hooks[0].command.includes('~'));
  });
});
