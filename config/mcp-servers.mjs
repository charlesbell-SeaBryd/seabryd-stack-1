export const MCP_SERVERS = [
  {
    name: 'jcontextmunch',
    command: 'npx',
    args: ['-y', 'jcontextmunch-mcp'],
    env: {
      ANTHROPIC_API_KEY: '${ANTHROPIC_API_KEY}',
      GITHUB_TOKEN: '${GITHUB_TOKEN}',
    },
  },
  {
    name: 'context-mode',
    command: 'npx',
    args: ['-y', 'context-mode'],
    env: {},
  },
  {
    name: 'gitnexus',
    command: 'npx',
    args: ['-y', 'gitnexus', 'serve'],
    env: {
      GITHUB_TOKEN: '${GITHUB_TOKEN}',
    },
  },
  {
    name: 'sequential-thinking',
    command: 'npx',
    args: ['-y', '@anthropic-ai/sequential-thinking'],
    env: {},
  },
];
