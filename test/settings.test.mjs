import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { readSettings, writeSettings, mergeSettings } from '../src/settings.mjs';

describe('settings', () => {
  let tmpDir;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('readSettings returns empty object when file does not exist', () => {
    const result = readSettings(path.join(tmpDir, 'settings.json'));
    assert.deepEqual(result, {});
  });

  it('readSettings parses existing file', () => {
    const filePath = path.join(tmpDir, 'settings.json');
    fs.writeFileSync(filePath, JSON.stringify({ enabledPlugins: { foo: true } }));
    const result = readSettings(filePath);
    assert.deepEqual(result, { enabledPlugins: { foo: true } });
  });

  it('readSettings throws on malformed JSON', () => {
    const filePath = path.join(tmpDir, 'settings.json');
    fs.writeFileSync(filePath, 'not json {{{');
    assert.throws(() => readSettings(filePath));
  });

  it('writeSettings creates file with formatted JSON', () => {
    const filePath = path.join(tmpDir, 'settings.json');
    writeSettings(filePath, { test: true });
    const content = fs.readFileSync(filePath, 'utf-8');
    assert.ok(content.includes('"test": true'));
    assert.ok(content.endsWith('\n'));
  });

  it('mergeSettings deep-merges enabledPlugins', () => {
    const existing = { enabledPlugins: { foo: true }, other: 'keep' };
    const updates = { enabledPlugins: { bar: true } };
    const result = mergeSettings(existing, updates);
    assert.deepEqual(result.enabledPlugins, { foo: true, bar: true });
    assert.equal(result.other, 'keep');
  });

  it('mergeSettings replaces hooks entirely (idempotent re-install)', () => {
    const existing = { hooks: { PreToolUse: [{ matcher: 'old' }] } };
    const updates = { hooks: { PreToolUse: [{ matcher: 'new' }] } };
    const result = mergeSettings(existing, updates);
    assert.equal(result.hooks.PreToolUse.length, 1);
    assert.equal(result.hooks.PreToolUse[0].matcher, 'new');
  });

  it('mergeSettings is idempotent when run twice with same input', () => {
    const base = {};
    const updates = { enabledPlugins: { foo: true }, hooks: { PreToolUse: [{ matcher: 'a' }] } };
    const first = mergeSettings(base, updates);
    const second = mergeSettings(first, updates);
    assert.deepEqual(first, second);
  });
});
