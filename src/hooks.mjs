export function buildHooksForSettings(hooksConfig) {
  const result = {};

  for (const [event, hookArray] of Object.entries(hooksConfig)) {
    result[event] = hookArray.map(hook => {
      const { _component, ...rest } = hook;
      return rest;
    });
  }

  return result;
}
