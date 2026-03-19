import fs from 'node:fs';

export function writeVersion(filePath, major) {
  const data = {
    major,
    installed: new Date().toISOString(),
  };
  fs.writeFileSync(filePath, JSON.stringify(data, null, 2) + '\n');
  return data;
}

export function readVersion(filePath) {
  try {
    return JSON.parse(fs.readFileSync(filePath, 'utf-8'));
  } catch {
    return null;
  }
}
