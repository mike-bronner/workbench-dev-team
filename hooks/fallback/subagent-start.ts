import { fileURLToPath } from 'node:url'

import { activeSession, emit, hookInput } from './gate.ts'

const input = await hookInput()
if (activeSession(process.env.HOME, input) !== undefined && typeof input.agent_type === 'string') {
  const { RULES, isRulesLane, isRulesSubagent } = await import('../mods/session-rules.ts')
  const { isDevTeamType } = await import('../mods/spawn.ts')
  const { pluginRootContextOf } = await import('../mods/plugin-root.ts')
  const parts = [
    ...(isRulesSubagent(input.agent_type) && isRulesLane(process.env.WORKBENCH_SKIP_WARMUP) ? [RULES] : []),
    ...(isDevTeamType(input.agent_type) ? [pluginRootContextOf(fileURLToPath(new URL('../..', import.meta.url)).replace(/\/$/, ''))] : []),
  ]
  if (parts.length > 0) emit('SubagentStart', parts.join('\n\n'))
}
