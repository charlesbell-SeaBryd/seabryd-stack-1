import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { execSync } from 'node:child_process';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const binPath = path.join(__dirname, '..', 'bin', 'install.mjs');

describe('CLI', () => {
  it('--help prints usage', () => {
    const output = execSync(`node "${binPath}" --help`, { encoding: 'utf-8' });
    assert.ok(output.includes('seabryd-stack-1-install'));
    assert.ok(output.includes('--verify'));
  });

  it('--verify without env vars exits with error', () => {
    try {
      const cleanEnv = { ...process.env };
      delete cleanEnv.GITHUB_TOKEN;
      delete cleanEnv.ANTHROPIC_API_KEY;
      execSync(`node "${binPath}" --verify`, {
        encoding: 'utf-8',
        env: cleanEnv,
      });
      assert.fail('should have thrown');
    } catch (err) {
      assert.ok(err.status > 0, `expected non-zero exit, got ${err.status}`);
    }
  });
});
