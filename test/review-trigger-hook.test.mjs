import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { buildReviewContext } from '../hooks/review-trigger.mjs';

describe('buildReviewContext', () => {
  it('outputs review reminder for non-test files', () => {
    const result = buildReviewContext({ filePath: '/src/app.js' });
    assert.ok(result.includes('review'));
  });

  it('skips review reminder for test files', () => {
    const result = buildReviewContext({ filePath: '/test/app.test.js' });
    assert.equal(result, null);
  });

  it('skips review reminder for spec files', () => {
    const result = buildReviewContext({ filePath: '/docs/superpowers/specs/design.md' });
    assert.equal(result, null);
  });

  it('skips review reminder for plan files', () => {
    const result = buildReviewContext({ filePath: '/docs/superpowers/plans/plan.md' });
    assert.equal(result, null);
  });

  it('includes skip instruction', () => {
    const result = buildReviewContext({ filePath: '/src/main.js' });
    assert.ok(result.includes('skip review'));
  });
});
