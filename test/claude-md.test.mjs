import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { writeClaudeMd } from '../src/claude-md.mjs';

describe('writeClaudeMd', () => {
  let tmpDir;
  let targetPath;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
    targetPath = path.join(tmpDir, 'CLAUDE.md');
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('writes CLAUDE.md when none exists', () => {
    const result = writeClaudeMd(targetPath);
    assert.equal(result.backedUp, false);
    assert.ok(fs.existsSync(targetPath));
    const content = fs.readFileSync(targetPath, 'utf-8');
    assert.ok(content.includes('SeaBryd AI Stack'));
    assert.ok(content.includes('requirements'));
    assert.ok(content.includes('tests'));
  });

  it('backs up existing CLAUDE.md before overwriting', () => {
    fs.writeFileSync(targetPath, 'existing content');
    const result = writeClaudeMd(targetPath);
    assert.equal(result.backedUp, true);
    assert.ok(result.backupPath);
    assert.ok(fs.existsSync(result.backupPath));
    assert.equal(fs.readFileSync(result.backupPath, 'utf-8'), 'existing content');
  });

  it('backup path includes timestamp', () => {
    fs.writeFileSync(targetPath, 'old');
    const result = writeClaudeMd(targetPath);
    assert.match(result.backupPath, /CLAUDE\.md\.backup\.\d+/);
  });

  it('template includes workflow nudge instructions', () => {
    writeClaudeMd(targetPath);
    const content = fs.readFileSync(targetPath, 'utf-8');
    assert.ok(content.includes('nudge'));
    assert.ok(content.includes('review'));
  });

  it('returns diff when backing up existing file', () => {
    fs.writeFileSync(targetPath, 'old content here');
    const result = writeClaudeMd(targetPath);
    assert.ok(result.diff, 'missing diff');
    assert.ok(result.diff.length > 0, 'diff is empty');
  });

  it('returns no diff when no backup needed', () => {
    const result = writeClaudeMd(targetPath);
    assert.equal(result.diff, null);
  });
});
