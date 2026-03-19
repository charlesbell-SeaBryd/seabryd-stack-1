import fs from 'node:fs';

export function configureMcpServers(mcpJsonPath, servers) {
  let existing = {};
  try {
    existing = JSON.parse(fs.readFileSync(mcpJsonPath, 'utf-8'));
  } catch {
    // file doesn't exist yet
  }

  if (!existing.mcpServers) {
    existing.mcpServers = {};
  }

  for (const server of servers) {
    const entry = {
      command: server.command,
      args: server.args,
    };
    if (server.env && Object.keys(server.env).length > 0) {
      entry.env = server.env;
    }
    existing.mcpServers[server.name] = entry;
  }

  fs.writeFileSync(mcpJsonPath, JSON.stringify(existing, null, 2) + '\n');

  return { configured: servers.map(s => s.name) };
}
