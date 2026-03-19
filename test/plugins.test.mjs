import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { PLUGINS } from '../config/plugins.mjs';
import { buildPluginEnableConfig, buildInstallCommands } from '../src/plugins.mjs';

describe('plugin config', () => {
  it('exports 7 plugins', () => {
    assert.equal(PLUGINS.length, 7);
  });

  it('each plugin has name and marketplace', () => {
    for (const p of PLUGINS) {
      assert.ok(p.name, `plugin missing name`);
      assert.ok(p.marketplace, `plugin ${p.name} missing marketplace`);
      assert.equal(p.marketplace, 'claude-plugins-official');
    }
  });

  it('includes all required plugins', () => {
    const names = PLUGINS.map(p => p.name);
    const required = [
      'superpowers', 'code-review', 'context7',
      'frontend-design', 'github', 'skill-creator',
      'claude-md-management'
    ];
    for (const r of required) {
      assert.ok(names.includes(r), `missing plugin: ${r}`);
    }
  });

  it('context7 is marked as bundling MCP', () => {
    const ctx7 = PLUGINS.find(p => p.name === 'context7');
    assert.equal(ctx7.bundlesMcp, true);
  });
});

describe('buildPluginEnableConfig', () => {
  it('builds enabledPlugins object from plugin list', () => {
    const config = buildPluginEnableConfig(PLUGINS);
    assert.equal(Object.keys(config).length, 7);
    assert.equal(config['superpowers@claude-plugins-official'], true);
    assert.equal(config['context7@claude-plugins-official'], true);
  });
});

describe('buildInstallCommands', () => {
  it('returns an install command per plugin', () => {
    const commands = buildInstallCommands(PLUGINS);
    assert.equal(commands.length, 7);
    for (const cmd of commands) {
      assert.ok(cmd.includes('claude'), `command doesn't use claude CLI: ${cmd}`);
    }
  });
});
