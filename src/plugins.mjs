import { execSync } from 'node:child_process';

export function buildPluginEnableConfig(plugins) {
  const config = {};
  for (const p of plugins) {
    config[`${p.name}@${p.marketplace}`] = true;
  }
  return config;
}

export function buildInstallCommands(plugins) {
  return plugins.map(p =>
    `claude plugin install ${p.name} --marketplace ${p.marketplace}`
  );
}

export function installPlugins(plugins) {
  const results = [];
  const commands = buildInstallCommands(plugins);

  for (let i = 0; i < commands.length; i++) {
    const plugin = plugins[i];
    try {
      execSync(commands[i], { stdio: 'pipe', timeout: 60000 });
      results.push({ name: plugin.name, ok: true });
    } catch (err) {
      results.push({ name: plugin.name, ok: false, error: err.message });
    }
  }

  return results;
}
