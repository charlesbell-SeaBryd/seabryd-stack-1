import fs from 'node:fs';

export function readSettings(filePath) {
  try {
    const content = fs.readFileSync(filePath, 'utf-8');
    return JSON.parse(content);
  } catch (err) {
    if (err.code === 'ENOENT') return {};
    throw err;
  }
}

export function writeSettings(filePath, data) {
  fs.writeFileSync(filePath, JSON.stringify(data, null, 2) + '\n');
}

export function mergeSettings(existing, updates) {
  const result = { ...existing };

  for (const [key, value] of Object.entries(updates)) {
    if (key === 'hooks' && result.hooks) {
      result.hooks = mergeHooks(result.hooks, value);
    } else if (key === 'enabledPlugins' && result.enabledPlugins) {
      result.enabledPlugins = { ...result.enabledPlugins, ...value };
    } else if (typeof value === 'object' && !Array.isArray(value) && typeof result[key] === 'object') {
      result[key] = { ...result[key], ...value };
    } else {
      result[key] = value;
    }
  }

  return result;
}

function mergeHooks(existing, incoming) {
  // Replace hook arrays entirely — the installer owns all hook definitions.
  // This ensures idempotency: re-running the installer does not duplicate hooks.
  const result = { ...existing };
  for (const [event, hooks] of Object.entries(incoming)) {
    result[event] = hooks;
  }
  return result;
}
