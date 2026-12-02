export const pluginRootContextOf = (root: string): string =>
  `The dev-team plugin that started you is at ${root}. Where your instructions say \`\${CLAUDE_PLUGIN_ROOT}\`, they mean ${root}. Use that path when the variable is unset in your Bash.`
