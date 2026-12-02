import { describe, expect, test } from 'claude-code/testing'

import { pluginRootContextOf } from '../hooks/mods/plugin-root'
import { PLUGIN_ROOT, world } from './world'

const T = (name: string) => `workbench-dev-team:${name}`
const ROOTS = ['/scratch/session', '/Users/tester/Developer/scratchpad', '/Users/tester/.claude/plans']

const subagentStart = (agentType: string) =>
  ({ session_id: 's-1', transcript_path: '/t', cwd: '/repo', hook_event_name: 'SubagentStart', agent_id: 'agent-1', agent_type: agentType }) as never

const beneath = (on: Parameters<typeof world>[0]) => on('classic.SubagentStart', () => ({ additionalContext: ['BENEATH'] }) as never)

const contextOf = async ($: { classic: { SubagentStart: (e: never) => Promise<unknown> } }, agentType: string) =>
  ((await $.classic.SubagentStart(subagentStart(agentType))) as { additionalContext?: string[] }).additionalContext ?? []

describe('plugin root — each dev-team agent learns its plugin root at its start', () => {
  test('the line names the root, and says what ${CLAUDE_PLUGIN_ROOT} means when it is unset', () => {
    const line = pluginRootContextOf('/plugins/dev-team')
    expect(line).toContain('is at /plugins/dev-team.')
    expect(line).toContain('Where your instructions say `${CLAUDE_PLUGIN_ROOT}`, they mean /plugins/dev-team.')
    expect(line).toContain('when the variable is unset in your Bash')
  })

  for (const type of ['watson-direct', 'holmes-local', 'holmes-lens', 'lestrade-item']) {
    test(`a ${type} start names the absolute root of the plugin that loaded the mod`, async ($, on) => {
      world(on, { roots: ROOTS })
      beneath(on)
      const context = await contextOf($ as never, T(type))
      expect(context).toContain(pluginRootContextOf(PLUGIN_ROOT))
    })
  }

  test('with no scratch root the start still names the plugin root', async ($, on) => {
    world(on, { roots: [] })
    beneath(on)
    const context = await contextOf($ as never, T('watson-direct'))
    expect(context.some(line => line.includes('scratch folder for this run'))).toBe(false)
    expect(context).toContain(pluginRootContextOf(PLUGIN_ROOT))
  })

  for (const type of ['general-purpose', 'Explore', 'fork']) {
    test(`a ${type} start gets no plugin root line`, async ($, on) => {
      world(on, { roots: ROOTS })
      beneath(on)
      const context = await contextOf($ as never, type)
      expect(context.some(line => line.includes('CLAUDE_PLUGIN_ROOT'))).toBe(false)
    })
  }
})
