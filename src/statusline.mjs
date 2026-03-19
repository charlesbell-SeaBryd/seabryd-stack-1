import { execSync } from 'node:child_process';

export function installStatusline() {
  try {
    execSync('npx ccstatusline@latest --help', { stdio: 'pipe', timeout: 30000 });
    return { ok: true };
  } catch (err) {
    return { ok: false, error: err.message };
  }
}
