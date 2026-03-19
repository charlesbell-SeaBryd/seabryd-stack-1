const REQUIRED_VARS = [
  {
    name: 'GITHUB_TOKEN',
    instruction: 'Create a GitHub Personal Access Token at https://github.com/settings/tokens\n  Then: export GITHUB_TOKEN="ghp_your_token_here"',
  },
  {
    name: 'ANTHROPIC_API_KEY',
    instruction: 'Get your API key at https://console.anthropic.com/settings/keys\n  Then: export ANTHROPIC_API_KEY="sk-ant-your_key_here"',
  },
];

export function checkEnvVars() {
  const missing = REQUIRED_VARS.filter(v => !process.env[v.name]?.trim());

  if (missing.length === 0) {
    return { ok: true, missing: [] };
  }

  const instructions = missing
    .map(v => `${v.name}:\n  ${v.instruction}`)
    .join('\n\n');

  return {
    ok: false,
    missing: missing.map(v => v.name),
    instructions: `Missing required environment variables:\n\n${instructions}\n\nSet these variables and re-run the installer.`,
  };
}
