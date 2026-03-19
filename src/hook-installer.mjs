// src/hook-installer.mjs
import fs from 'node:fs';
import path from 'node:path';
import { HOOKS_DIR_PLACEHOLDER } from '../config/hooks.mjs';

const HOOK_FILES = ['session-start.mjs', 'review-trigger.mjs'];

export function installHookScripts(sourceDir, targetDir) {
  fs.mkdirSync(targetDir, { recursive: true });

  for (const file of HOOK_FILES) {
    const src = path.join(sourceDir, file);
    const dest = path.join(targetDir, file);
    fs.copyFileSync(src, dest);
  }

  return { installed: HOOK_FILES, targetDir };
}

export function resolveHookPaths(hooksConfig, resolvedDir) {
  const result = {};

  for (const [event, hookArray] of Object.entries(hooksConfig)) {
    result[event] = hookArray.map(hook => ({
      ...hook,
      hooks: hook.hooks.map(h => ({
        ...h,
        command: h.command.replaceAll(HOOKS_DIR_PLACEHOLDER, resolvedDir),
      })),
    }));
  }

  return result;
}
