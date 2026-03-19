import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { checkEnvVars } from '../src/env-check.mjs';

describe('checkEnvVars', () => {
  let originalGithubToken;
  let originalAnthropicKey;

  beforeEach(() => {
    originalGithubToken = process.env.GITHUB_TOKEN;
    originalAnthropicKey = process.env.ANTHROPIC_API_KEY;
  });

  afterEach(() => {
    if (originalGithubToken !== undefined) process.env.GITHUB_TOKEN = originalGithubToken;
    else delete process.env.GITHUB_TOKEN;
    if (originalAnthropicKey !== undefined) process.env.ANTHROPIC_API_KEY = originalAnthropicKey;
    else delete process.env.ANTHROPIC_API_KEY;
  });

  it('returns ok when both vars are set', () => {
    process.env.GITHUB_TOKEN = 'ghp_test123';
    process.env.ANTHROPIC_API_KEY = 'sk-ant-test123';
    const result = checkEnvVars();
    assert.equal(result.ok, true);
    assert.equal(result.missing.length, 0);
  });

  it('returns missing when GITHUB_TOKEN is unset', () => {
    delete process.env.GITHUB_TOKEN;
    process.env.ANTHROPIC_API_KEY = 'sk-ant-test123';
    const result = checkEnvVars();
    assert.equal(result.ok, false);
    assert.ok(result.missing.includes('GITHUB_TOKEN'));
  });

  it('returns missing when ANTHROPIC_API_KEY is unset', () => {
    process.env.GITHUB_TOKEN = 'ghp_test123';
    delete process.env.ANTHROPIC_API_KEY;
    const result = checkEnvVars();
    assert.equal(result.ok, false);
    assert.ok(result.missing.includes('ANTHROPIC_API_KEY'));
  });

  it('returns both missing when neither is set', () => {
    delete process.env.GITHUB_TOKEN;
    delete process.env.ANTHROPIC_API_KEY;
    const result = checkEnvVars();
    assert.equal(result.ok, false);
    assert.equal(result.missing.length, 2);
  });

  it('treats empty string as missing', () => {
    process.env.GITHUB_TOKEN = '';
    process.env.ANTHROPIC_API_KEY = '';
    const result = checkEnvVars();
    assert.equal(result.ok, false);
    assert.equal(result.missing.length, 2);
  });

  it('includes setup instructions for each missing var', () => {
    delete process.env.GITHUB_TOKEN;
    delete process.env.ANTHROPIC_API_KEY;
    const result = checkEnvVars();
    assert.ok(result.instructions, 'missing instructions');
    assert.ok(result.instructions.includes('GITHUB_TOKEN'));
    assert.ok(result.instructions.includes('ANTHROPIC_API_KEY'));
  });
});
