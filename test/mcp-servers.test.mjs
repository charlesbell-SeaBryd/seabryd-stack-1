import { describe, it, beforeEach, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import { MCP_SERVERS } from '../config/mcp-servers.mjs';
import { configureMcpServers } from '../src/mcp-servers.mjs';

describe('MCP server config', () => {
  it('exports 4 standalone servers', () => {
    assert.equal(MCP_SERVERS.length, 4);
  });

  it('each server has name, command, and args', () => {
    for (const s of MCP_SERVERS) {
      assert.ok(s.name, `server missing name`);
      assert.ok(s.command, `server ${s.name} missing command`);
      assert.ok(Array.isArray(s.args), `server ${s.name} args not an array`);
    }
  });

  it('includes jcontextmunch, context-mode, gitnexus, sequential-thinking', () => {
    const names = MCP_SERVERS.map(s => s.name);
    assert.ok(names.includes('jcontextmunch'));
    assert.ok(names.includes('context-mode'));
    assert.ok(names.includes('gitnexus'));
    assert.ok(names.includes('sequential-thinking'));
  });

  it('jcontextmunch requires ANTHROPIC_API_KEY env', () => {
    const jcm = MCP_SERVERS.find(s => s.name === 'jcontextmunch');
    assert.ok(jcm.env?.ANTHROPIC_API_KEY, 'missing ANTHROPIC_API_KEY env');
  });
});

describe('configureMcpServers', () => {
  let tmpDir;

  beforeEach(() => {
    tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'seabryd-test-'));
  });

  afterEach(() => {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  });

  it('writes .mcp.json with all 4 servers', () => {
    const mcpPath = path.join(tmpDir, '.mcp.json');
    configureMcpServers(mcpPath, MCP_SERVERS);
    const content = JSON.parse(fs.readFileSync(mcpPath, 'utf-8'));
    assert.ok(content.mcpServers);
    assert.ok(content.mcpServers.jcontextmunch);
    assert.ok(content.mcpServers['context-mode']);
    assert.ok(content.mcpServers.gitnexus);
    assert.ok(content.mcpServers['sequential-thinking']);
  });

  it('merges with existing .mcp.json without overwriting', () => {
    const mcpPath = path.join(tmpDir, '.mcp.json');
    fs.writeFileSync(mcpPath, JSON.stringify({ mcpServers: { existing: { command: 'keep' } } }));
    configureMcpServers(mcpPath, MCP_SERVERS);
    const content = JSON.parse(fs.readFileSync(mcpPath, 'utf-8'));
    assert.ok(content.mcpServers.existing, 'existing server was overwritten');
    assert.ok(content.mcpServers.jcontextmunch, 'new server not added');
  });

  it('each server has command and args', () => {
    const mcpPath = path.join(tmpDir, '.mcp.json');
    configureMcpServers(mcpPath, MCP_SERVERS);
    const content = JSON.parse(fs.readFileSync(mcpPath, 'utf-8'));
    for (const [name, server] of Object.entries(content.mcpServers)) {
      if (name === 'existing') continue;
      assert.ok(server.command, `${name} missing command`);
      assert.ok(Array.isArray(server.args), `${name} missing args`);
    }
  });
});
