import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { writeVersion, readVersion } from '../src/version.mjs';

describe('version', () => {
  let tmpDir;
  let versionPath;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
    versionPath = path.join(tmpDir, 'seabryd-stack-version.json');
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('writeVersion creates version file with major and timestamp', () => {
    writeVersion(versionPath, 1);
    const data = JSON.parse(fs.readFileSync(versionPath, 'utf-8'));
    assert.equal(data.major, 1);
    assert.ok(data.installed);
    assert.ok(new Date(data.installed).getTime() > 0);
  });

  it('readVersion returns null when file does not exist', () => {
    const result = readVersion(path.join(tmpDir, 'nonexistent.json'));
    assert.equal(result, null);
  });

  it('readVersion parses existing version file', () => {
    writeVersion(versionPath, 1);
    const result = readVersion(versionPath);
    assert.equal(result.major, 1);
    assert.ok(result.installed);
  });
});
