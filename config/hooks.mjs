// config/hooks.mjs
// Only hooks that SeaBryd owns. Context-Mode and GitNexus self-register via their plugins.
// HOOKS_DIR_PLACEHOLDER is resolved at install time by the hook-installer module.

export const HOOKS_DIR_PLACEHOLDER = '~/.claude/hooks/seabryd';

export const HOOKS_CONFIG = {
  SessionStart: [
    {
      _component: 'health-check',
      matcher: 'startup|resume',
      hooks: [
        {
          type: 'command',
          command: `node "${HOOKS_DIR_PLACEHOLDER}/session-start.mjs"`,
          timeout: 30,
        },
      ],
    },
  ],
  PostToolUse: [
    {
      _component: 'review-trigger',
      matcher: 'Edit|Write',
      hooks: [
        {
          type: 'command',
          command: `node "${HOOKS_DIR_PLACEHOLDER}/review-trigger.mjs"`,
          timeout: 10,
        },
      ],
    },
  ],
};
