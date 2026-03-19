#!/usr/bin/env node
// scripts/generate-config-drop.mjs
// Generates the config-drop/ directory from existing modules.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildPluginEnableConfig } from '../src/plugins.mjs';
import { buildHooksForSettings } from '../src/hooks.mjs';
import { resolveHookPaths } from '../src/hook-installer.mjs';
import { PLUGINS } from '../config/plugins.mjs';
import { MCP_SERVERS } from '../config/mcp-servers.mjs';
import { HOOKS_CONFIG } from '../config/hooks.mjs';
import { CLAUDE_MD_TEMPLATE } from '../templates/claude-md.mjs';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const outDir = path.join(__dirname, '..', 'config-drop');

// Clean and recreate
fs.rmSync(outDir, { recursive: true, force: true });
fs.mkdirSync(path.join(outDir, 'hooks', 'seabryd'), { recursive: true });

// 1. settings.json
const resolvedHooks = resolveHookPaths(HOOKS_CONFIG, '~/.claude/hooks/seabryd');
const hooksForSettings = buildHooksForSettings(resolvedHooks);
const settings = {
  enabledPlugins: buildPluginEnableConfig(PLUGINS),
  hooks: hooksForSettings,
};
fs.writeFileSync(path.join(outDir, 'settings.json'), JSON.stringify(settings, null, 2) + '\n');

// 2. .mcp.json
const mcpConfig = { mcpServers: {} };
for (const server of MCP_SERVERS) {
  const entry = { command: server.command, args: server.args };
  if (server.env && Object.keys(server.env).length > 0) entry.env = server.env;
  mcpConfig.mcpServers[server.name] = entry;
}
fs.writeFileSync(path.join(outDir, '.mcp.json'), JSON.stringify(mcpConfig, null, 2) + '\n');

// 3. CLAUDE.md
fs.writeFileSync(path.join(outDir, 'CLAUDE.md'), CLAUDE_MD_TEMPLATE);

// 4. Version file
fs.writeFileSync(path.join(outDir, 'seabryd-stack-version.json'), JSON.stringify({ major: 1, installed: new Date().toISOString() }, null, 2) + '\n');

// 5. Hook scripts
const hooksSourceDir = path.join(__dirname, '..', 'hooks');
for (const file of ['session-start.mjs', 'review-trigger.mjs']) {
  fs.copyFileSync(path.join(hooksSourceDir, file), path.join(outDir, 'hooks', 'seabryd', file));
}

// 6. README
fs.writeFileSync(path.join(outDir, 'README.md'), `# SeaBryd AI Stack v1 — Config Drop

Copy the contents of this directory (including dotfiles) to \`~/.claude/\`:

\`\`\`bash
cp -r ./* ./.* ~/.claude/ 2>/dev/null
\`\`\`

Then verify:

\`\`\`bash
npx seabryd-stack-1-install --verify
\`\`\`

Note: You still need to install plugins separately using the full installer,
or manually via \`claude plugin install <name> --marketplace claude-plugins-official\`.
`);

console.log(`Config drop generated at: ${outDir}`);
console.log('Files:', fs.readdirSync(outDir));
