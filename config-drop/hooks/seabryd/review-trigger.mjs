// hooks/review-trigger.mjs
// PostToolUse hook for SeaBryd AI Stack — always-review policy.
// After Edit/Write on non-test files, reminds Claude to trigger code review.

import fs from 'node:fs';

const SKIP_PATTERNS = [
  /test[s]?\//i,
  /\.test\./i,
  /\.spec\./i,
  /docs\/superpowers\/specs\//i,
  /docs\/superpowers\/plans\//i,
  /CLAUDE\.md/i,
  /AGENTS\.md/i,
];

export function buildReviewContext({ filePath }) {
  if (!filePath) return null;

  for (const pattern of SKIP_PATTERNS) {
    if (pattern.test(filePath)) return null;
  }

  return [
    'SeaBryd Stack reminder: Always-review policy is active.',
    'When this logical unit of work is complete, invoke the code-review plugin before committing or creating a PR.',
    'Developer can say "skip review" to override.',
  ].join(' ');
}

function runHook() {
  let input;
  try {
    const raw = fs.readFileSync(0, 'utf-8');
    input = JSON.parse(raw);
  } catch {
    process.exit(0);
  }

  const filePath = input.tool_input?.file_path || '';
  const context = buildReviewContext({ filePath });

  if (context) {
    const output = {
      hookSpecificOutput: {
        hookEventName: 'PostToolUse',
        additionalContext: context,
      },
    };
    console.log(JSON.stringify(output));
  }
}

let isDirectRun = false;
try {
  isDirectRun = process.argv[1] && fs.realpathSync(process.argv[1]) === fs.realpathSync(new URL(import.meta.url).pathname);
} catch { /* not direct run */ }
if (isDirectRun) {
  runHook();
}
