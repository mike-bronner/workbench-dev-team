import { describe, expect, test } from 'claude-code/testing'
import type { Plugin } from 'claude-code/testing'

import { configLineOf, configTextOf, HOLMES_HELPERS, helperRuleOf, isGated, isHolmesMode, isLestradeMode, knobsOf, LESTRADE_HELPERS, lensDeny, lensSpawnOf, mutationDeny, mutationFindingsOf, spawnFailedDeny, unitDeny, unitRefusalOf, withConfigLine, workdirOf } from '../hooks/mods/spawn'
import type { RunAnswer } from './world'
import { BRIEF, spawnInput, world } from './world'

const T = (name: string) => `workbench-dev-team:${name}`

type Spawned = { deny?: string; agentId?: string }

const SPAWNER: Plugin = {
  name: 'spawner',
  register: on => {
    on('prompt.submit', async ($, e, next) => {
      await $.agent.spawn({ subagentType: 'general-purpose', prompt: 'own helper' })
      return next(e)
    })
  },
}

describe('holmes-lens — every helper Holmes spawns runs on it', () => {
  for (const type of ['general-purpose', 'Explore', 'Plan', T('watson'), T('holmes-lens')]) {
    test(`a ${type} spawn by Holmes Local runs as holmes-lens`, async ($, on) => {
      const w = world(on)
      await $.agent.spawn(spawnInput(T('holmes'), BRIEF)) // agent-1, holmes-local
      const result = (await $.agent.spawn(spawnInput(type, 'lens prompt', { parentAgentId: 'agent-1', model: 'sonnet' }))) as Spawned
      expect(result.deny).toBeUndefined()
      expect(w.spawned.slice(1)).toEqual([{ subagentType: T('holmes-lens'), model: 'sonnet', prompt: 'lens prompt' }])
    })
  }

  test('a top-level Holmes Board run is held too, by its --agent type', async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('holmes-board') } })
    await $.agent.spawn(spawnInput('general-purpose', 'lens prompt'))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-lens')])
  })

  test('a top-level Holmes external run is held too, by its --agent type', async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('holmes-external') } })
    await $.agent.spawn(spawnInput('general-purpose', 'lens prompt'))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-lens')])
  })

  test('a Holmes the mod did not start is found through $.agent.list()', async ($, on) => {
    const w = world(on, { agents: [{ id: 'agent-h', type: T('holmes-board') }] })
    await $.agent.spawn(spawnInput('general-purpose', 'lens prompt', { parentAgentId: 'agent-h' }))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-lens')])
  })

  for (const [label, extra] of [
    ['a fork', { fork: true, subagentType: 'fork' }],
    ['a teammate', { isTeammate: true }],
  ] as const) {
    test(`${label} of Holmes is refused, and nothing starts`, async ($, on) => {
      const w = world(on)
      await $.agent.spawn(spawnInput(T('holmes'), BRIEF))
      const result = (await $.agent.spawn({ ...(spawnInput('general-purpose', 'x', { parentAgentId: 'agent-1' }) as object), ...extra } as never)) as Spawned
      expect(result.deny).toContain(`Holmes spawned ${label}`)
      expect(w.spawned.length).toBe(1)
    })
  }

  test("Watson's helpers, and the main session's, keep the type they named", async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('watson'), BRIEF)) // agent-1
    await $.agent.spawn(spawnInput('Explore', 'map it', { parentAgentId: 'agent-1' }))
    await $.agent.spawn(spawnInput('Explore', BRIEF))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('watson-direct'), 'Explore', 'Explore'])
  })

  test('a spawner the mod cannot name keeps the type it named, and the review guard still holds its writes', async ($, on) => {
    const w = world(on, { agents: new Error('list failed') })
    await $.agent.spawn(spawnInput('general-purpose', 'x', { parentAgentId: 'agent-9' })) // agent-1
    expect(w.spawned.map(s => s.subagentType)).toEqual(['general-purpose'])
    // Its write outside scratch: the guard cannot tell who made it, so it holds
    // the call to the reviewer's rule.
    const answer = (await $.tool.call({ tool: 'Write', tool_use_id: 'toolu_w', file_path: '/repo/src/x.ts', content: 'x', agentId: 'agent-1' } as never)) as { deny?: string }
    expect(answer.deny).toContain('could not tell which agent made this call')
    expect(w.ran).toEqual([])
  })

  test("a plugin's own spawn under a Holmes run is not retyped", { plugins: [SPAWNER] }, async ($, on) => {
    const w = world(on, { env: { CLAUDE_CODE_AGENT: T('holmes-board') } })
    on('prompt.submit', async () => ({ text: '' }) as never)
    await $.prompt.submit({ text: 'go', wait: false, origin: { kind: 'composer' } } as never)
    expect(w.spawned.map(s => s.prompt)).toEqual(['own helper'])
    expect(w.spawned.map(s => s.subagentType)).not.toContain(T('holmes-lens'))
  })
})

describe('lestrade-lens — every helper Lestrade spawns runs on it', () => {
  for (const type of ['general-purpose', 'Explore', 'Plan', T('watson'), T('holmes-lens'), T('lestrade-lens')]) {
    test(`a ${type} spawn by Lestrade Item runs as lestrade-lens`, async ($, on) => {
      const w = world(on)
      await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#5')) // agent-1, lestrade-item
      const result = (await $.agent.spawn(spawnInput(type, 'lens prompt', { parentAgentId: 'agent-1', model: 'sonnet' }))) as Spawned
      expect(result.deny).toBeUndefined()
      expect(w.spawned[0]?.subagentType).toBe(T('lestrade-item'))
      expect(w.spawned.slice(1)).toEqual([{ subagentType: T('lestrade-lens'), model: 'sonnet', prompt: 'lens prompt' }])
    })
  }

  for (const agent of ['lestrade', 'lestrade-item', 'lestrade-sweep', 'lestrade-external']) {
    test(`a top-level ${agent} run is held too, by its --agent type`, async ($, on) => {
      const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T(agent) } })
      await $.agent.spawn(spawnInput('general-purpose', 'lens prompt'))
      expect(w.spawned.map(s => s.subagentType)).toEqual([T('lestrade-lens')])
    })
  }

  test('a Lestrade the mod did not start is found through $.agent.list()', async ($, on) => {
    const w = world(on, { agents: [{ id: 'agent-l', type: T('lestrade-external') }] })
    await $.agent.spawn(spawnInput('general-purpose', 'lens prompt', { parentAgentId: 'agent-l' }))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('lestrade-lens')])
  })

  for (const [label, extra] of [
    ['a fork', { fork: true, subagentType: 'fork' }],
    ['a teammate', { isTeammate: true }],
  ] as const) {
    test(`${label} of Lestrade is refused, and nothing starts`, async ($, on) => {
      const w = world(on)
      await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#5'))
      const result = (await $.agent.spawn({ ...(spawnInput('general-purpose', 'x', { parentAgentId: 'agent-1' }) as object), ...extra } as never)) as Spawned
      expect(result.deny).toContain(`Lestrade spawned ${label}`)
      expect(result.deny).toContain(`subagent_type "${T('lestrade-lens')}"`)
      expect(w.spawned.length).toBe(1)
    })
  }

  test("Holmes's helpers stay on holmes-lens beside a Lestrade run", async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#5')) // agent-1
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF)) // agent-2
    await $.agent.spawn(spawnInput('general-purpose', 'lens', { parentAgentId: 'agent-2' }))
    await $.agent.spawn(spawnInput('general-purpose', 'lens', { parentAgentId: 'agent-1' }))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('lestrade-item'), T('holmes-local'), T('holmes-lens'), T('lestrade-lens')])
  })

  test("a plugin's own spawn under a Lestrade run is not retyped", { plugins: [SPAWNER] }, async ($, on) => {
    const w = world(on, { env: { CLAUDE_CODE_AGENT: T('lestrade-item') } })
    on('prompt.submit', async () => ({ text: '' }) as never)
    await $.prompt.submit({ text: 'go', wait: false, origin: { kind: 'composer' } } as never)
    expect(w.spawned.map(s => s.prompt)).toEqual(['own helper'])
    expect(w.spawned.map(s => s.subagentType)).not.toContain(T('lestrade-lens'))
  })
})

describe('the workspace check — a bare Workdir on a default branch asks for a branch', () => {
  const onBranch =
    (branch: string) =>
    (argv: readonly string[]): RunAnswer | undefined =>
      argv[0] === 'git' ? { exitCode: 0, stdout: `${branch}\n`, stderr: '' } : undefined

  for (const branch of ['main', 'master', 'trunk']) {
    test(`a Watson brief on ${branch} with a bare Workdir is refused, and nothing starts`, async ($, on) => {
      const w = world(on, { run: onBranch(branch) })
      const result = (await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned
      expect(result.deny).toContain(`onto ${branch}, with no branch recorded`)
      expect(result.deny).toContain('Ask the human which branch the work goes on')
      expect(w.runs).toEqual([['git', '-C', '/tmp/repo', 'symbolic-ref', '--quiet', '--short', 'HEAD']])
      expect(w.spawned).toEqual([])
    })
  }

  for (const workdir of [
    'Workdir: /tmp/repo (branch: main, Mike chose to work on main)',
    'Workdir: /tmp/repo (branch: fix/x)',
    'Workdir: /tmp/repo (worktree: /tmp/repo-wt)',
    'Workdir: /Users/tester/Developer/worktrees/repo/decoder (worktree: decoder, branch: unit/decoder)',
  ]) {
    test(`${JSON.stringify(workdir)} passes, and git is not asked`, async ($, on) => {
      const w = world(on, { run: onBranch('main') })
      const result = (await $.agent.spawn(spawnInput(T('watson'), BRIEF.replace('Workdir: /tmp/repo', workdir)))) as Spawned
      expect(result.deny).toBeUndefined()
      expect(w.runs).toEqual([])
      expect(w.spawned.length).toBe(1)
    })
  }

  test('a Watson prompt on main with a bare Workdir and no other slot is refused too', async ($, on) => {
    const w = world(on, { run: onBranch('main') })
    const result = (await $.agent.spawn(spawnInput(T('watson'), 'Workdir: /tmp/repo\nfix the parser'))) as Spawned
    expect(result.deny).toContain('onto main, with no branch recorded')
    expect(w.spawned).toEqual([])
  })

  const UNIT = '/Users/tester/Developer/worktrees/repo/decoder'
  const byPath =
    (branches: Record<string, string>) =>
    (argv: readonly string[]): RunAnswer | undefined =>
      argv[0] === 'git' && argv[2] in branches ? { exitCode: 0, stdout: `${branches[argv[2]]}\n`, stderr: '' } : undefined

  test('a bare Workdir on a ledger unit worktree passes on its unit branch, while the project tree on main is still refused', async ($, on) => {
    const w = world(on, { run: byPath({ [UNIT]: 'unit/decoder', '/tmp/repo': 'main' }) })
    const unit = (await $.agent.spawn(spawnInput(T('watson'), BRIEF.replace('Workdir: /tmp/repo', `Workdir: ${UNIT}`)))) as Spawned
    expect(unit.deny).toBeUndefined()
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('watson-direct')])
    const project = (await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned
    expect(project.deny).toContain('onto main, with no branch recorded')
    expect(w.runs).toEqual([
      ['git', '-C', UNIT, 'symbolic-ref', '--quiet', '--short', 'HEAD'],
      ['git', '-C', '/tmp/repo', 'symbolic-ref', '--quiet', '--short', 'HEAD'],
    ])
    expect(w.spawned).toHaveLength(1)
  })

  test('a feature branch passes', async ($, on) => {
    const w = world(on, { run: onBranch('fix/retry') })
    expect(((await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned).deny).toBeUndefined()
    expect(w.spawned.length).toBe(1)
  })

  test('a path git finds no branch at (no repository, a detached HEAD) passes', async ($, on) => {
    const w = world(on)
    expect(((await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned).deny).toBeUndefined()
    expect(w.runs).toEqual([['git', '-C', '/tmp/repo', 'symbolic-ref', '--quiet', '--short', 'HEAD']])
  })

  test('git that cannot run refuses, since the branch is unknown', async ($, on) => {
    const w = world(on, { run: argv => (argv[0] === 'git' ? new Error('spawn failed') : undefined) })
    const result = (await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned
    expect(result.deny).toContain('whose branch could not be read')
    expect(w.spawned).toEqual([])
  })

  for (const [label, type, prompt, extra, isOn] of [
    ['Holmes Local', T('holmes'), BRIEF, {}, true],
    ['a Watson Board token', T('watson'), 'Item ID: o/r#4', {}, true],
    ["a sub-agent's Watson", T('watson'), BRIEF, { parentAgentId: 'agent-x' }, true],
    ['a Watson brief with orchestrator mode off', T('watson'), BRIEF, {}, false],
    ['a relative Workdir', T('watson'), BRIEF.replace('/tmp/repo', 'repo'), {}, true],
  ] as const) {
    test(`${label} is not checked`, async ($, on) => {
      const w = world(on, { run: onBranch('main'), isOn })
      expect(((await $.agent.spawn(spawnInput(type, prompt, extra))) as Spawned).deny).toBeUndefined()
      expect(w.runs).toEqual([])
    })
  }

  test('a lane callerLane cannot give is read as the main session, so the brief on main is refused', async ($, on) => {
    const w = world(on, { run: onBranch('main'), lane: () => new Error('workbench: the lane is unknown') })
    expect(((await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned).deny).toContain('onto main, with no branch recorded')
    expect(w.spawned).toEqual([])
  })

  test('an orchestrator mode that cannot be read is on, so the brief on main is refused', async ($, on) => {
    const w = world(on, { run: onBranch('main'), isOn: new Error('no state') })
    expect(((await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned).deny).toContain('onto main, with no branch recorded')
    expect(w.spawned).toEqual([])
  })

  test("a top-level --agent run's Watson brief is not checked, and runs no git", async ($, on) => {
    const w = world(on, { run: onBranch('main'), lane: () => 'top-level-agent' })
    expect(((await $.agent.spawn(spawnInput(T('watson'), BRIEF))) as Spawned).deny).toBeUndefined()
    expect(w.runs).toEqual([])
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('watson-direct')])
  })
})

describe('isGated — only the main session with orchestrator mode on', () => {
  for (const [lane, isOn, want] of [
    ['main', true, true],
    ['main', false, false],
    ['sub-agent', true, false],
    ['sub-agent', false, false],
    ['top-level-agent', true, false],
    ['top-level-agent', false, false],
  ] as const) {
    test(`${lane}, orchestrator ${isOn ? 'on' : 'off'}: ${want ? 'gated' : 'not gated'}`, () => {
      expect(isGated(lane, isOn)).toBe(want)
    })
  }
})

describe('config knobs — fanout and lensModel reach the agents that read them', () => {
  // The plugin's /config rows, as the engine hands them to register().
  const OPTIONS = { options: { holmesFanout: true, holmesLensModel: 'sonnet', lestradeFanout: false, lestradeLensModel: 'bad model;' } }

  test('Holmes Local and Holmes Board get the line at the end of the prompt', OPTIONS, async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF))
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5', { parentAgentId: 'agent-x' }))
    expect(w.spawned.map(s => s.prompt)).toEqual([
      `${BRIEF}\n\nDev-team config: fanout on; lensModel sonnet.`,
      'Item ID: o/r#5\n\nDev-team config: fanout on; lensModel sonnet.',
    ])
  })

  test('Lestrade Item mode gets its own knobs, and a bad lensModel reads as unset', OPTIONS, async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#6'))
    expect(w.spawned.map(s => s.prompt)).toEqual(['Item ID: o/r#6\n\nDev-team config: fanout off; lensModel unset.'])
  })

  test('Lestrade external mode, which an external Watson spawns, runs with its token alone, since it dispatches no helper', OPTIONS, async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('watson-external') } })
    await $.agent.spawn(spawnInput(T('lestrade'), 'External criteria: acme/shop#5'))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('lestrade-external')])
    expect(w.spawned.map(s => s.prompt)).toEqual(['External criteria: acme/shop#5'])
  })

  test('Watson, Lestrade Sweep and a generic agent get no line', OPTIONS, async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('watson'), BRIEF))
    await $.agent.spawn(spawnInput(T('lestrade'), 'Repo sweep: o/r'))
    await $.agent.spawn(spawnInput('general-purpose', BRIEF))
    expect(w.spawned.map(s => s.prompt)).toEqual([BRIEF, 'Repo sweep: o/r', BRIEF])
  })

  test('with no row set, the line carries the rows\' defaults, so the agent never reads a file', async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF))
    await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#7'))
    expect(w.spawned.map(s => s.prompt)).toEqual([`${BRIEF}\n\nDev-team config: fanout on; lensModel sonnet.`, 'Item ID: o/r#7\n\nDev-team config: fanout on; lensModel sonnet.'])
  })

  test('the old config file is never read', async ($, on) => {
    const w = world(on, { config: JSON.stringify({ agents: { holmes: { fanout: false, lensModel: 'haiku' } } }) })
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF))
    expect(w.spawned[0]?.prompt).toBe(`${BRIEF}\n\nDev-team config: fanout on; lensModel sonnet.`)
  })

  for (const [mode, line] of [
    ['holmes-board', 'Dev-team config: fanout on; lensModel sonnet.'],
    ['lestrade-item', 'Dev-team config: fanout off; lensModel unset.'],
    ['holmes-external', 'Dev-team config: fanout on; lensModel sonnet.'],
  ] as const) {
    test(`a top-level ${mode} run gets its own line as context on its prompt`, OPTIONS, async ($, on) => {
      world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T(mode) } })
      const seen: unknown[] = []
      on('prompt.submit', async ($, e) => {
        seen.push(e)
        return { text: '' } as never
      })
      await $.prompt.submit({ text: 'Item ID: o/r#5', wait: false, origin: { kind: 'composer' } } as never)
      expect(seen).toMatchObject([{ text: 'Item ID: o/r#5', context: [line] }])
    })
  }

  for (const [label, lane, agent] of [
    ['a top-level Watson Board run', 'top-level-agent', T('watson-board')],
    ['a top-level Watson external run', 'top-level-agent', T('watson-external')],
    ['the main session', 'main', undefined],
  ] as const) {
    test(`${label} gets no context`, OPTIONS, async ($, on) => {
      world(on, { lane: () => lane, env: agent === undefined ? {} : { CLAUDE_CODE_AGENT: agent } })
      const seen: { context?: unknown }[] = []
      on('prompt.submit', async ($, e) => {
        seen.push(e)
        return { text: '' } as never
      })
      await $.prompt.submit({ text: 'Item ID: o/r#5', wait: false, origin: { kind: 'composer' } } as never)
      expect(seen[0]?.context).toBeUndefined()
    })
  }
})

describe('spawn rules — the pure parts', () => {
  test('workdirOf reads the path and whether a branch or worktree is recorded', () => {
    expect(workdirOf('Workdir: /a/b\nGoal: x')).toEqual({ path: '/a/b', isRecorded: false })
    expect(workdirOf('Workdir: /a/b (branch: main)')).toEqual({ path: '/a/b', isRecorded: true })
    expect(workdirOf('Workdir: /a/b (Mike decided)')).toEqual({ path: '/a/b', isRecorded: false })
    expect(workdirOf('Goal: no workdir')).toBeUndefined()
  })

  test('isHolmesMode names Holmes and his modes, never his helper', () => {
    expect([T('holmes'), T('holmes-local'), T('holmes-board'), 'holmes'].map(isHolmesMode)).toEqual([true, true, true, true])
    expect([T('holmes-lens'), T('watson'), undefined].map(isHolmesMode)).toEqual([false, false, false])
  })

  test('lensSpawnOf retypes a plain spawn and refuses a fork', () => {
    expect(lensSpawnOf({ subagentType: 'Explore', fork: false })).toEqual({ subagentType: T('holmes-lens') })
    expect(lensSpawnOf({ subagentType: 'fork', fork: true })).toHaveProperty('deny')
  })

  test('isLestradeMode names Lestrade and his modes, never his helper', () => {
    expect([T('lestrade'), T('lestrade-item'), T('lestrade-sweep'), T('lestrade-external'), 'lestrade-item'].map(isLestradeMode)).toEqual([true, true, true, true, true])
    expect([T('lestrade-lens'), T('holmes'), T('watson'), 'lestrade-items', undefined].map(isLestradeMode)).toEqual([false, false, false, false, false])
  })

  test('helperRuleOf picks the lens type by the spawner, and none for anyone else', () => {
    expect(helperRuleOf(T('holmes-board'))).toBe(HOLMES_HELPERS)
    expect(helperRuleOf(T('lestrade-item'))).toBe(LESTRADE_HELPERS)
    expect([T('watson'), T('holmes-lens'), T('lestrade-lens'), 'general-purpose', undefined].map(helperRuleOf)).toEqual([undefined, undefined, undefined, undefined, undefined])
  })

  test("lensSpawnOf with Lestrade's rule retypes to lestrade-lens and refuses a fork", () => {
    expect(lensSpawnOf({ subagentType: T('holmes-lens'), fork: false }, LESTRADE_HELPERS)).toEqual({ subagentType: T('lestrade-lens') })
    expect(lensSpawnOf({ subagentType: T('lestrade-lens'), fork: false, isTeammate: true }, LESTRADE_HELPERS)).toEqual({ subagentType: T('lestrade-lens') })
    expect(lensSpawnOf({ subagentType: 'fork', fork: true }, LESTRADE_HELPERS)).toEqual({ deny: lensDeny('a fork', LESTRADE_HELPERS) })
    expect(lensDeny('a fork', LESTRADE_HELPERS)).toContain('the helper that can only read and search files')
  })

  test('configTextOf keys each row under its agent, as the old file did, and leaves an unset row out', () => {
    expect(JSON.parse(configTextOf({ watsonModel: 'opus', watsonEffort: 'high', holmesFanout: false, holmesLensModel: 'haiku', reprieveBudgetMultiplier: 3 }))).toEqual({
      agents: { watson: { model: 'opus', effort: 'high' }, holmes: { fanout: false, lensModel: 'haiku' }, lestrade: {} },
    })
    expect(JSON.parse(configTextOf(undefined))).toEqual({ agents: { watson: {}, holmes: {}, lestrade: {} } })
    expect(knobsOf(configTextOf({ watsonModel: 'bad model; rm', watsonEffort: 'turbo' }), 'watson')).toEqual({})
    expect(knobsOf(configTextOf({ watsonModel: 'sonnet', watsonEffort: 'High' }), 'watson')).toEqual({ model: 'sonnet', effort: 'high' })
    expect(configLineOf(configTextOf({ lestradeFanout: false, lestradeLensModel: 'haiku' }), 'lestrade')).toBe('Dev-team config: fanout off; lensModel haiku.')
  })

  test('configLineOf turns the fan-out off only for false, and withConfigLine adds the line once', () => {
    expect(configLineOf(JSON.stringify({ agents: { holmes: { fanout: 'no' } } }), 'holmes')).toBe('Dev-team config: fanout on; lensModel unset.')
    expect(configLineOf('not json', 'holmes')).toBe('Dev-team config: fanout on; lensModel unset.')
    const once = withConfigLine('Item ID: o/r#1\n', 'Dev-team config: fanout on; lensModel unset.')
    expect(withConfigLine(once, 'Dev-team config: fanout off; lensModel unset.')).toBe(once)
  })
})

describe('mutationFindingsOf — the exact line and the strict ban', () => {
  const NO_LINE = '- Run no mutation testing of any kind.'
  const withConstraints = (lines: string) => BRIEF.replace(`Constraints:\n${NO_LINE}`, lines)
  const withAcceptance = (line: string) => BRIEF.replace('- AC1: the field survives', line)
  const CLEAN = { missingSlots: [], lacksNoMutationLine: false, voidingItems: [], bannedItems: [] }
  const bannedOf = (prompt: string) => mutationFindingsOf(prompt).bannedItems

  for (const constraints of [
    `Constraints:\n${NO_LINE}`,
    'Constraints:\n- run no mutation testing of any kind',
    "Constraints:\n- Run no mutation testing of any kind: the human's standing rule.",
    'Constraints:\n* **Run no mutation testing of any kind.**',
    'Constraints:\n1. Run no mutation testing of any kind.',
    'Constraints:\n1) Run no mutation testing of any kind.',
    'Constraints:\n- "Run no mutation testing of any kind."',
    'Constraints:\n- (Run no mutation testing of any kind.)',
    'Constraints: Run no mutation testing of any kind.',
    `Constraints:\n- Keep the public API: callers depend on it.\n${NO_LINE}`,
    `**Constraints**:\n${NO_LINE}`,
    `Constraints:\n- Except on Fridays, keep the deploy frozen.\n${NO_LINE}`,
  ]) {
    test(`${JSON.stringify(constraints)} carries the exact line`, () => {
      expect(mutationFindingsOf(withConstraints(constraints))).toEqual(CLEAN)
    })
  }

  for (const [name, prompt] of [
    ['reads "none"', withConstraints('Constraints: none')],
    ['holds other bullets only', withConstraints('Constraints:\n- Keep the public API: callers depend on it.')],
    ['words the rule another way', withConstraints('Constraints:\n- Never run mutation checks.')],
    ['says "of any kind-ish"', withConstraints('Constraints:\n- Run no mutation testing of any kind-ish.')],
    ['says "of any kinds"', withConstraints('Constraints:\n- Run no mutation testing of any kinds.')],
    ['follows the line with "except"', withConstraints('Constraints:\n- Run no mutation testing of any kind, except on the parser.')],
    ['follows the line with "but"', withConstraints('Constraints:\n- Run no mutation testing of any kind: but a spot check is fine.')],
    ['follows the line with "unless"', withConstraints('Constraints:\n- Run no mutation testing of any kind unless asked.')],
    ['follows the line with "other than"', withConstraints('Constraints:\n- Run no mutation testing of any kind other than Pest runs.')],
    ['has the line only in Acceptance', withConstraints('Constraints: none').replace('- AC1: the field survives', '- AC1: the field survives\n- AC2: Run no mutation testing of any kind.')],
    ['has the line only as a quoted line', withConstraints('Constraints:\n> Run no mutation testing of any kind.')],
    ['has the line only as a sub-bullet under a parent bullet', withConstraints('Constraints:\n- Keep the public API: callers depend on it.\n  - Run no mutation testing of any kind.')],
    ['lacks the line, though a quoted Constraints: line in Context holds it', withConstraints('Constraints: none').replace('Context: It drops a field.', 'Context: It drops a field.\n> Constraints: Run no mutation testing of any kind.')],
    ['has a second block without the line', `${BRIEF}\nConstraints:\n- Keep the public API.`],
    ['has the line only in Context', withConstraints('Constraints: none').replace('Context: It drops a field.', 'Context: It drops a field. Run no mutation testing of any kind.')],
  ] as const) {
    test(`a brief whose Constraints: ${name} lacks the exact line`, () => {
      expect(mutationFindingsOf(prompt)).toMatchObject({ lacksNoMutationLine: true, voidingItems: [] })
    })
  }

  for (const [name, prompt, voiding] of [
    ['a later "Except" bullet', withConstraints(`Constraints:\n${NO_LINE}\n- Except on the parser.`), ['- Except on the parser.']],
    ['a later bullet holding "but"', withConstraints(`Constraints:\n${NO_LINE}\n- Keep the API, but a spot check is fine.`), ['- Keep the API, but a spot check is fine.']],
    [
      'a later, unrelated bullet holding "unless"',
      withConstraints(`Constraints:\n${NO_LINE}\n- Keep the API stable.\n- Do not touch the cache unless it is stale.`),
      ['- Do not touch the cache unless it is stale.'],
    ],
    [
      'two later bullets holding "other than" and "except"',
      withConstraints(`Constraints:\n${NO_LINE}\n- Use no tool other than Pest.\n- Keep the API.\n- Except on Fridays.`),
      ['- Use no tool other than Pest.', '- Except on Fridays.'],
    ],
    ['a later bullet in a second block', `${BRIEF}\nConstraints:\n${NO_LINE}\n- Skip the cache unless asked.`, ['- Skip the cache unless asked.']],
    [
      'a later bullet in each of two blocks',
      `${withConstraints(`Constraints:\n${NO_LINE}\n- Except on the parser.`)}\nConstraints:\n${NO_LINE}\n- Skip the cache unless asked.`,
      ['- Except on the parser.', '- Skip the cache unless asked.'],
    ],
  ] as const) {
    test(`the exact line followed by ${name} is voided, each voiding bullet is named, and the line is not reported missing`, () => {
      expect(mutationFindingsOf(prompt)).toEqual({ ...CLEAN, voidingItems: voiding })
    })
  }

  test('a block with no line and a block with a voided line report both findings', () => {
    const prompt = `${BRIEF}\nConstraints:\n- Keep the API.\nConstraints:\n${NO_LINE}\n- Skip the cache unless asked.`
    expect(mutationFindingsOf(prompt)).toEqual({ ...CLEAN, lacksNoMutationLine: true, voidingItems: ['- Skip the cache unless asked.'] })
  })

  test('the exact line last, after an earlier bullet holding "unless", is clean', () => {
    expect(mutationFindingsOf(withConstraints(`Constraints:\n- Do not touch the cache unless it is stale.\n${NO_LINE}`))).toEqual(CLEAN)
  })

  for (const criterion of [
    '- AC1: prove the guard with a mutation check',
    '- AC1: Watson runs no mutation testing',
    '- AC1: kill every mutant',
    '- AC1: no surviving mutants',
    '- AC1: run _mutation testing_ on the parser',
    '- AC1: the test fails if the guard is removed',
    '- AC1: If the guard is removed, the test fails.',
    '- AC1: deleting either rule turns them red',
    '- AC1: removing the guard turns the suite red',
    '- AC1: the spec breaks with the check deleted',
    '- AC1: the test breaking once the guard is deleted',
    '- AC1: the test fail when the guard is deleted',
    '- AC1: the test failed after the guard was reverted',
    '- AC1: the test failing once the fix is restored',
    '- AC1: the test fails with the guard commented out',
    '- AC1: a commented-out guard fails the test',
    '- AC1: the lint goes red when the condition is inverted',
    '- AC1: the lint went red when the guard was dropped',
    '- AC1: the lint turned red when the rule was disabled',
    '- AC1: the lint turns red when the guard is removed',
    '- AC1: the test reddens once the fix is undone',
    '- AC1: removing the guard is a test failure',
    '- AC1: the build broke once the check was deleted',
    '- AC1: the suite is broken after the guard is skipped and removed',
    '- AC1: no existing test fails after the helper is removed',
    '- AC1: the new parser test fails\n  if the guard is removed.',
    '- AC1: the guard\n  - is removed\n  - and the test fails',
    '- AC1: removing the guard turns the whole build red',
  ]) {
    test(`Acceptance ${JSON.stringify(criterion)} is banned`, () => {
      expect(bannedOf(withAcceptance(criterion))).toEqual([{ slot: 'Acceptance:', item: criterion.replace(/\n\s*/gu, ' ') }])
    })
  }

  for (const criterion of [
    '- AC1: a test covers the dropped field',
    '- AC1: a test covers the GraphQL `mutation` endpoint',
    '- AC1: the gate refuses `the test fails if X is removed`',
    '- AC1: a test covers the immutable cache',
    '- AC1: the importer reports an error when the source file is deleted',
    '- AC1: the test fails on bad input',
    '- AC1: a test covers the commutation table',
    '- AC1: a test covers every permutation',
    '- AC1: removing the cache turns the whole big build red',
    '- AC1: a test covers the parser\n  when the field is missing',
  ]) {
    test(`Acceptance ${JSON.stringify(criterion)} passes`, () => {
      expect(mutationFindingsOf(withAcceptance(criterion))).toEqual(CLEAN)
    })
  }

  test('the AC1:, 1. and * bullet shapes each start their own item', () => {
    const prompt = withAcceptance('AC1: the test fails\n1. the guard is removed\n* the lint goes red')
    expect(bannedOf(prompt)).toEqual([])
  })

  test('a clean first Acceptance block does not hide a banned second one', () => {
    const prompt = `${BRIEF}\nAcceptance:\n- AC9: the test fails if the guard is removed`
    expect(bannedOf(prompt)).toEqual([{ slot: 'Acceptance:', item: '- AC9: the test fails if the guard is removed' }])
  })

  test('an item that starts a Goal: line is still judged', () => {
    const prompt = withAcceptance('- AC1: the field survives\nGoal: run a mutation check')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Goal:', item: 'run a mutation check' }])
  })

  for (const [slot, prompt] of [
    ['Goal:', BRIEF.replace('Goal: Fix the parser.', 'Goal: Fix the parser, and prove it with a mutation check.')],
    ['Done when:', BRIEF.replace('Done when: the test passes.', 'Done when: the test fails if the guard is removed.')],
  ] as const) {
    test(`the ban applies to ${slot}`, () => {
      expect(bannedOf(prompt).map(b => b.slot)).toEqual([slot])
    })
  }

  test('a quoted Constraints: line supplies no slot', () => {
    const prompt = BRIEF.replace(`Constraints:\n${NO_LINE}`, '> Constraints: Run no mutation testing of any kind.')
    expect(mutationFindingsOf(prompt).missingSlots).toEqual(['Constraints:'])
  })

  test('a quoted Acceptance: line in Context opens no judged block', () => {
    const prompt = BRIEF.replace('Context: It drops a field.', 'Context: It drops a field.\n> Acceptance: the test fails if the guard is removed')
    expect(mutationFindingsOf(prompt)).toEqual(CLEAN)
  })

  test('items after a stray Context: label inside Acceptance are still judged', () => {
    const prompt = withAcceptance('- AC1: the field survives\nContext: an aside\n- AC2: run a mutation check')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Context:', item: '- AC2: run a mutation check' }])
  })

  test('items after a stray Workdir: label inside Done when are still judged', () => {
    const prompt = BRIEF.replace('Done when: the test passes.', 'Done when: the test passes.\nWorkdir: /tmp/other\n- the test fails if the guard is removed')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Workdir:', item: '- the test fails if the guard is removed' }])
  })

  test('items after a stray Constraints: label inside Acceptance are still judged, and the line itself is not banned', () => {
    const prompt = withAcceptance(`- AC1: the field survives\nConstraints:\n${NO_LINE}\n- AC2: run a mutation check`)
    expect(mutationFindingsOf(prompt)).toEqual({ ...CLEAN, bannedItems: [{ slot: 'Constraints:', item: '- AC2: run a mutation check' }] })
  })

  test('the first Constraints: block is not read for banned wording', () => {
    expect(mutationFindingsOf(withConstraints(`Constraints:\n${NO_LINE}\n- Keep the mutation API stable.`))).toEqual(CLEAN)
  })

  test('Context: stays unscanned', () => {
    const findings = mutationFindingsOf(BRIEF.replace('Context: It drops a field.', 'Context: An earlier run ran mutation checks, and the test failed when the guard was removed.'))
    expect(findings).toEqual(CLEAN)
  })

  test('a Unit: line after the last Acceptance: item stays out of that item, so a removal word in it pairs with no failure word', () => {
    const prompt = withAcceptance('- AC1: the parser test fails on bad input').replace('Done when:', 'Unit: 2 of 4, delete the old layout constant. Meets AC1.\nDone when:')
    expect(mutationFindingsOf(prompt)).toEqual(CLEAN)
  })

  test('a Unit: line between two items keeps each item whole, and the next line still starts its own item', () => {
    const prompt = withAcceptance('- AC1: the parser test fails\nUnit: 1 of 2, drop the legacy constant.\n- AC2: it works')
    expect(mutationFindingsOf(prompt)).toEqual(CLEAN)
  })

  test('a decorated **Unit:** label after an item ending in "fails" stays out of that item', () => {
    const prompt = withAcceptance('- AC1: the parser test fails\n**Unit:** 1 of 2, drop the legacy constant.')
    expect(mutationFindingsOf(prompt)).toEqual(CLEAN)
  })

  for (const [slot, from, to] of [
    ['Goal:', 'Goal: Fix the parser.', 'Goal: Fix the parser so the old test fails.\nUnit: 1 of 2, drop the legacy constant.'],
    ['Done when:', 'Done when: the test passes.', 'Done when: the old test fails.\nUnit: 1 of 2, drop the legacy constant.'],
  ] as const) {
    test(`a Unit: line after ${slot} stays out of that slot's text`, () => {
      expect(mutationFindingsOf(BRIEF.replace(from, to))).toEqual(CLEAN)
    })
  }

  test('unbulleted lines after a Unit: line join the Unit item and are judged with it', () => {
    const prompt = withAcceptance('- AC1: the field survives\nUnit: 2 of 4, delete the old guard\n  and show the test fails')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Unit:', item: '2 of 4, delete the old guard and show the test fails' }])
  })

  for (const [name, end] of [
    ['a sub-bullet', '\n  - and the test fails'],
    ['a blank line', '\n\nthe test fails'],
  ] as const) {
    test(`${name} ends the Unit item, and later text joins the item before the Unit: line again`, () => {
      const prompt = withAcceptance(`- AC1: the guard is removed\nUnit: 1 of 2, the parser.${end}`)
      const findings = bannedOf(prompt)
      expect(findings.map(f => f.slot)).toEqual(['Acceptance:'])
      expect(findings[0]?.item).not.toContain('Unit')
    })
  }

  test('a Unit: line under an empty Acceptance: label, followed by a bullet with a failure word, is clean', () => {
    const prompt = BRIEF.replace('Acceptance:\n- AC1: the field survives', 'Acceptance:\nUnit: 1 of 2, delete the guard\n- AC1: the test fails')
    expect(mutationFindingsOf(prompt)).toEqual(CLEAN)
  })

  test('a Unit: line under an empty Acceptance: label that wraps onto a failure word is one banned Unit: item', () => {
    const prompt = BRIEF.replace('Acceptance:\n- AC1: the field survives', 'Acceptance:\nUnit: 1 of 2, drop the guard\n  and the test fails')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Unit:', item: '1 of 2, drop the guard and the test fails' }])
  })

  test('two Unit: lines in a row, then a blank line, send later text back to the item before them', () => {
    const prompt = withAcceptance('- AC1: the guard is removed\nUnit: 1 of 2, the parser.\nUnit: 2 of 2, the lexer.\n\nthe test fails')
    const findings = bannedOf(prompt)
    expect(findings).toEqual([{ slot: 'Acceptance:', item: '- AC1: the guard is removed the test fails' }])
    expect(findings[0]?.item).not.toContain('Unit')
  })

  test('a removal word in an item and a failure word on the wrapped Unit: line right after it are judged as one pair', () => {
    const prompt = withAcceptance('- Delete the assertion\nUnit: 1 of 2\n  and the suite fails')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Acceptance:', item: '- Delete the assertion Unit: 1 of 2 and the suite fails' }])
  })

  test('a removal word in an item and a failure word on a later Unit: line in the same run are judged as one pair', () => {
    const prompt = withAcceptance('- Delete the assertion\nUnit: 1 of 2\nUnit: and the suite fails')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Acceptance:', item: '- Delete the assertion Unit: 1 of 2 Unit: and the suite fails' }])
  })

  test('a bullet after the Unit: line ends the run, so its failure word is not paired with the removal word before the Unit: line', () => {
    expect(mutationFindingsOf(withAcceptance('- Delete the assertion\nUnit: 1 of 2\n- AC2: the suite fails'))).toEqual(CLEAN)
  })

  test('a failure phrase split across an item and its Unit: line is judged as one pair', () => {
    const prompt = withAcceptance('- Delete the helper so the test goes\nUnit: red when it is gone')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Acceptance:', item: '- Delete the helper so the test goes Unit: red when it is gone' }])
  })

  test('a failure phrase in an item and a removal word on its Unit: line, the mirror order, is clean', () => {
    expect(mutationFindingsOf(withAcceptance('- AC1: the test goes\nUnit: red, then drop the helper'))).toEqual(CLEAN)
  })

  for (const [name, acceptance] of [
    ['after an item', 'Acceptance:\n- Cover the parser.\nUnit: Delete the stale fixture\nUnit: the suite fails afterwards'],
    ['under an empty label', 'Acceptance:\nUnit: Delete the stale fixture\nUnit: the suite fails afterwards'],
  ] as const) {
    test(`two Unit: lines in a row ${name} that hold the pair between them are judged as one Unit: item`, () => {
      const prompt = BRIEF.replace('Acceptance:\n- AC1: the field survives', acceptance)
      expect(bannedOf(prompt)).toEqual([{ slot: 'Unit:', item: 'Delete the stale fixture the suite fails afterwards' }])
    })
  }

  test('a Unit: line under an empty label keeps text after a blank line, so a removal and a failure split by it are judged together', () => {
    const prompt = BRIEF.replace('Acceptance:\n- AC1: the field survives', 'Acceptance:\nUnit: delete x\n\nthe test fails')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Unit:', item: 'delete x the test fails' }])
  })

  test('a Unit: line after the no-mutation line goes through the voiding check like a Constraints: item', () => {
    const unit = 'Unit: 1 of 2, unless the reviewer asks for a stronger check.'
    expect(mutationFindingsOf(withConstraints(`Constraints:\n${NO_LINE}\n${unit}`))).toEqual({ ...CLEAN, voidingItems: [unit] })
  })

  test('a label with a no-break space before the colon is not read as a Unit: line', () => {
    const prompt = withAcceptance('- AC1: the parser test fails\nUnit\u00a0: 1 of 2, drop the legacy constant.')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Acceptance:', item: '- AC1: the parser test fails Unit\u00a0: 1 of 2, drop the legacy constant.' }])
  })

  for (const [name, unit, item] of [
    ['mentions mutation', 'Unit: 2 of 4, prove it with a mutation check.', '2 of 4, prove it with a mutation check.'],
    ['holds a removal word and a failure word', '**Unit:** 2 of 4, the test fails if the guard is removed.', '2 of 4, the test fails if the guard is removed.'],
  ] as const) {
    test(`a Unit: line that ${name} is judged on its own text, apart from the item before it`, () => {
      const prompt = BRIEF.replace('Done when:', `${unit}\nDone when:`)
      expect(mutationFindingsOf(prompt)).toEqual({ ...CLEAN, bannedItems: [{ slot: 'Unit:', item }] })
    })
  }

  test('a banned Unit: line inside Context: is still judged', () => {
    const prompt = BRIEF.replace('Context: It drops a field.', 'Context: It drops a field.\nUnit: 1 of 3, kill every mutant.')
    expect(bannedOf(prompt)).toEqual([{ slot: 'Unit:', item: '1 of 3, kill every mutant.' }])
  })

  test('a Unit: line inside Constraints: does not end the block, so the no-mutation line after it still counts', () => {
    expect(mutationFindingsOf(withConstraints(`Constraints:\n- Keep the public API.\nUnit: 1 of 2, the parser.\n${NO_LINE}`))).toEqual(CLEAN)
  })

  for (const [label, end] of [
    ['acceptance:', 'Done when:'],
    ['**Acceptance**:', '**Done when:**'],
    ['**Acceptance:**', '**Done when**:'],
    ['## Acceptance:', '_done when_:'],
    ['`Acceptance`:', 'DONE WHEN:'],
  ] as const) {
    test(`the label ${JSON.stringify(label)} is read, and ${JSON.stringify(end)} ends the slot`, () => {
      const prompt = withAcceptance('- AC1: the test fails if the guard is removed')
        .replace('Acceptance:', label)
        .replace('Done when: the test passes.', `${end} the field survives.`)
      expect(mutationFindingsOf(prompt)).toEqual({ ...CLEAN, bannedItems: [{ slot: 'Acceptance:', item: '- AC1: the test fails if the guard is removed' }] })
    })
  }

  for (const slot of ['Acceptance:', 'Constraints:'] as const) {
    test(`a brief with no findable ${slot} slot is a finding`, () => {
      const prompt = BRIEF.replace(slot, `The ${slot.slice(0, -1).toLowerCase()} list`)
      expect(mutationFindingsOf(prompt).missingSlots).toEqual([slot])
    })
  }
})

describe('mutationDeny — the refusal text', () => {
  test('it names each fix, and cuts a long item with an ellipsis', () => {
    const long = `- AC1: the test fails if ${'x'.repeat(300)} is removed`
    const deny = mutationDeny('Watson Direct-mode', {
      missingSlots: ['Acceptance:'],
      lacksNoMutationLine: true,
      voidingItems: [],
      bannedItems: [{ slot: 'Done when:', item: long }],
    })
    const lines = deny.split('\n')
    expect(lines[0]).toBe('🛑 Blocked: a Watson Direct-mode dispatch whose brief does not rule out mutation testing.')
    expect(lines).toContain('- Acceptance: could not be found. Write it as a label at the start of its own line, such as "Acceptance:".')
    expect(lines).toContain('- A Constraints: block carries no no-mutation line. Add this exact bullet as the last item of every Constraints: block: "- Run no mutation testing of any kind."')
    const banned = lines.find(line => line.startsWith('- Done when: "')) ?? ''
    expect(banned).toContain(`"${long.slice(0, 200)}…"`)
    expect(banned).not.toContain(long)
    expect(banned).toContain('put them in backticks, which the gate does not read')
  })

  for (const [length, ellipsis] of [[200, false], [201, true]] as const) {
    test(`a ${length}-character item is quoted ${ellipsis ? 'cut, with' : 'whole, with no'} ellipsis`, () => {
      const item = `- ${'x'.repeat(length - 2)}`
      const deny = mutationDeny('Watson Direct-mode', { missingSlots: [], lacksNoMutationLine: false, voidingItems: [], bannedItems: [{ slot: 'Acceptance:', item }] })
      expect(deny).toContain(ellipsis ? `"${item.slice(0, 200)}…"` : `"${item}"`)
    })
  }

  test('a voided line names each voiding item and says to put the line last, and never calls the line missing', () => {
    const long = `- Keep the cache unless ${'x'.repeat(300)}`
    const deny = mutationDeny('Holmes Local-mode', { missingSlots: [], lacksNoMutationLine: false, voidingItems: ['- Skip it unless asked.', long], bannedItems: [] })
    const fixes = deny.split('\n').filter(line => line.startsWith('- '))
    expect(fixes).toEqual([
      '- The Constraints: item "- Skip it unless asked." comes after the no-mutation line and holds except, but, unless or other than, so the gate reads it as an exception and the line does not count. ' +
        'Put the exact line "- Run no mutation testing of any kind." last in its Constraints: block, after every other item.',
      expect.stringContaining(`"${long.slice(0, 200)}…"`),
    ])
    expect(deny).not.toContain('carries no no-mutation line')
  })

  test('a missing line and a voided line give both fixes, the add-the-line fix first', () => {
    const deny = mutationDeny('Watson Direct-mode', { missingSlots: [], lacksNoMutationLine: true, voidingItems: ['- Skip it unless asked.'], bannedItems: [] })
    expect(deny.split('\n').filter(line => line.startsWith('- '))).toEqual([
      '- A Constraints: block carries no no-mutation line. Add this exact bullet as the last item of every Constraints: block: "- Run no mutation testing of any kind."',
      '- The Constraints: item "- Skip it unless asked." comes after the no-mutation line and holds except, but, unless or other than, so the gate reads it as an exception and the line does not count. ' +
        'Put the exact line "- Run no mutation testing of any kind." last in its Constraints: block, after every other item.',
    ])
  })

  test('with nothing found, it holds no fix line', () => {
    const deny = mutationDeny('Holmes Local-mode', { missingSlots: [], lacksNoMutationLine: false, voidingItems: [], bannedItems: [] })
    expect(deny.split('\n').filter(line => line.startsWith('- '))).toEqual([])
  })
})

describe("unitRefusalOf — the unit rule on workbench-core's count", () => {
  const brief = (check: Record<string, unknown>) => ({ shape: 'brief', ...check })
  for (const [label, type, check, refusal] of [
    ['criteria 7 and no unit', T('watson-direct'), brief({ criteria: 7 }), 'unit'],
    ['criteria 6 and no unit', T('watson-direct'), brief({ criteria: 6 }), undefined],
    ['criteria 7 and a unit', T('watson-direct'), brief({ criteria: 7, unit: '1 of 2, the parser. Meets AC1.' }), undefined],
    ['criteria 7 and an empty unit', T('watson-direct'), brief({ criteria: 7, unit: '' }), undefined],
    ['criteria 7 on an item-id shape', T('watson-direct'), { shape: 'item-id', criteria: 7 }, undefined],
    ['criteria 7 on a repo-sweep shape', T('watson-direct'), { shape: 'repo-sweep', criteria: 7 }, undefined],
    ['criteria 7 on a blank shape', T('watson-direct'), { shape: 'blank', criteria: 7 }, undefined],
    ['no criteria on an item-id shape', T('watson-direct'), { shape: 'item-id' }, undefined],
    ['no criteria on a blank shape', T('watson-direct'), { shape: 'blank' }, undefined],
    ['no criteria field', T('watson-direct'), brief({}), 'fault'],
    ['no criteria field and a unit', T('watson-direct'), brief({ unit: '1 of 2, the parser. Meets AC1.' }), 'fault'],
    ['a non-numeric criteria', T('watson-direct'), brief({ criteria: '7' }), 'fault'],
    ['a fractional criteria', T('watson-direct'), brief({ criteria: 7.5 }), 'fault'],
    ['a NaN criteria', T('watson-direct'), brief({ criteria: Number.NaN }), 'fault'],
    ['no criteria field', T('holmes-local'), brief({}), undefined],
    ['criteria 7 and no unit', T('holmes'), brief({ criteria: 7 }), undefined],
    ['criteria 7 and no unit', T('holmes-local'), brief({ criteria: 7 }), undefined],
    ['criteria 7 and no unit', T('holmes-board'), brief({ criteria: 7 }), undefined],
    ['criteria 7 and no unit', T('watson-board'), brief({ criteria: 7 }), undefined],
    ['criteria 7 and no unit', T('watson'), brief({ criteria: 7 }), undefined],
  ] as const) {
    test(`${label} on ${type} is ${refusal === undefined ? 'let through' : refusal === 'unit' ? 'refused by the unit rule' : 'refused as a check core broke'}`, () => {
      expect(unitRefusalOf(type, check as never)).toBe(refusal === undefined ? undefined : refusal === 'unit' ? unitDeny(7) : spawnFailedDeny())
    })
  }

  test('the deny states the count, how core read it, and both fixes', () => {
    expect(unitDeny(9).split('\n')).toEqual([
      '🛑 Blocked: a Watson Direct-mode dispatch whose brief carries 9 acceptance criteria and names no unit.',
      '',
      'Unit rule (workbench-dev-team). A Watson brief with more than 6 acceptance criteria delivers one unit of the work per dispatch, named on a Unit: line. ' +
        'workbench-core counted 9 criteria in Acceptance:, one per top-level list item, or one per non-blank line when the slot holds no list. ' +
        'Nothing was spawned. Make one fix below and dispatch again.',
      '- Cut the work into units of at most 6 criteria. Keep the full list for context if it helps, and add a Unit: line that names the one step this dispatch delivers and the criteria it meets, such as "Unit: 2 of 4, the focus ring. Meets AC3, AC4."',
      '- If Acceptance: is prose wrapped over several lines, each line counts as one criterion. Write each criterion as a bullet, so it counts once.',
    ])
  })
})
