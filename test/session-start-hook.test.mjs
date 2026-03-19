import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { buildStartupContext } from '../hooks/session-start.mjs';

describe('buildStartupContext', () => {
  it('reports healthy when all checks pass', () => {
    const result = buildStartupContext({
      envVarsOk: true,
      claudeMdExists: true,
      versionExists: true,
      mcpJsonExists: true,
      inProgressSpecs: [],
      inProgressPlans: [],
    });
    assert.ok(result.includes('healthy'));
  });

  it('reports missing env vars', () => {
    const result = buildStartupContext({
      envVarsOk: false,
      missingVars: ['GITHUB_TOKEN'],
      claudeMdExists: true,
      versionExists: true,
      mcpJsonExists: true,
      inProgressSpecs: [],
      inProgressPlans: [],
    });
    assert.ok(result.includes('GITHUB_TOKEN'));
  });

  it('lists in-progress specs', () => {
    const result = buildStartupContext({
      envVarsOk: true,
      claudeMdExists: true,
      versionExists: true,
      mcpJsonExists: true,
      inProgressSpecs: ['docs/superpowers/specs/2026-03-18-feature-design.md'],
      inProgressPlans: [],
    });
    assert.ok(result.includes('2026-03-18-feature-design'));
  });

  it('lists in-progress plans', () => {
    const result = buildStartupContext({
      envVarsOk: true,
      claudeMdExists: true,
      versionExists: true,
      mcpJsonExists: true,
      inProgressSpecs: [],
      inProgressPlans: ['docs/superpowers/plans/2026-03-18-feature-plan.md'],
    });
    assert.ok(result.includes('2026-03-18-feature-plan'));
  });

  it('recommends gitnexus analyze when no index exists', () => {
    const result = buildStartupContext({
      envVarsOk: true,
      claudeMdExists: true,
      versionExists: true,
      mcpJsonExists: true,
      gitnexusIndexExists: false,
      inProgressSpecs: [],
      inProgressPlans: [],
    });
    assert.ok(result.includes('gitnexus analyze'));
  });
});
