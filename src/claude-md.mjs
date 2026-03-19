import fs from 'node:fs';
import { CLAUDE_MD_TEMPLATE } from '../templates/claude-md.mjs';

export function writeClaudeMd(targetPath) {
  let backedUp = false;
  let backupPath = null;
  let diff = null;

  if (fs.existsSync(targetPath)) {
    const oldContent = fs.readFileSync(targetPath, 'utf-8');
    backupPath = `${targetPath}.backup.${Date.now()}`;
    fs.copyFileSync(targetPath, backupPath);
    backedUp = true;
    diff = simpleDiff(oldContent, CLAUDE_MD_TEMPLATE);
  }

  fs.writeFileSync(targetPath, CLAUDE_MD_TEMPLATE);

  return { backedUp, backupPath, diff };
}

function simpleDiff(oldText, newText) {
  const oldLines = oldText.split('\n');
  const newLines = newText.split('\n');
  const lines = [];

  const maxLen = Math.max(oldLines.length, newLines.length);
  for (let i = 0; i < maxLen; i++) {
    if (oldLines[i] !== newLines[i]) {
      if (i < oldLines.length) lines.push(`- ${oldLines[i]}`);
      if (i < newLines.length) lines.push(`+ ${newLines[i]}`);
    }
  }
  return lines.join('\n');
}
