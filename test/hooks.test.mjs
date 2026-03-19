import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { HOOKS_CONFIG } from '../config/hooks.mjs';
import { buildHooksForSettings } from '../src/hooks.mjs';

describe('hook config', () => {
  it('has SessionStart hooks', () => {
    assert.ok(HOOKS_CONFIG.SessionStart);
    assert.equal(HOOKS_CONFIG.SessionStart.length, 1);
    assert.equal(HOOKS_CONFIG.SessionStart[0]._component, 'health-check');
  });

  it('has PostToolUse review trigger', () => {
    assert.ok(HOOKS_CONFIG.PostToolUse);
    const reviewHook = HOOKS_CONFIG.PostToolUse.find(h => h._component === 'review-trigger');
    assert.ok(reviewHook, 'missing review trigger');
    assert.match(reviewHook.matcher, /Edit|Write/);
  });

  it('does not include context-mode or gitnexus hooks (they self-register)', () => {
    const allComponents = [
      ...HOOKS_CONFIG.SessionStart.map(h => h._component),
      ...HOOKS_CONFIG.PostToolUse.map(h => h._component),
    ];
    assert.ok(!allComponents.includes('context-mode'));
    assert.ok(!allComponents.includes('gitnexus'));
  });

  it('hook commands reference real scripts', () => {
    for (const [event, hooks] of Object.entries(HOOKS_CONFIG)) {
      for (const hook of hooks) {
        for (const h of hook.hooks) {
          assert.ok(!h.command.includes('process.exit(0)'), `${hook._component} still has placeholder command`);
          assert.ok(h.command.includes('session-start') || h.command.includes('review-trigger'),
            `${hook._component} command doesn't reference a real script`);
        }
      }
    }
  });
});

describe('buildHooksForSettings', () => {
  it('strips _component metadata from output', () => {
    const result = buildHooksForSettings(HOOKS_CONFIG);
    for (const [event, hookArray] of Object.entries(result)) {
      for (const hook of hookArray) {
        assert.equal(hook._component, undefined, `_component not stripped from ${event}`);
      }
    }
  });

  it('preserves SessionStart and PostToolUse hooks', () => {
    const result = buildHooksForSettings(HOOKS_CONFIG);
    assert.equal(result.SessionStart.length, 1);
    assert.equal(result.PostToolUse.length, 1);
  });

  it('preserves matcher and hooks fields', () => {
    const result = buildHooksForSettings(HOOKS_CONFIG);
    for (const [event, hookArray] of Object.entries(result)) {
      for (const hook of hookArray) {
        assert.ok(hook.matcher, `missing matcher in ${event}`);
        assert.ok(Array.isArray(hook.hooks), `missing hooks array in ${event}`);
      }
    }
  });
});
