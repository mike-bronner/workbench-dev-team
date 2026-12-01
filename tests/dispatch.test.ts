import { describe, expect, test } from 'claude-code/testing'

import { DIGEST_LABEL, DISPATCH_CONTEXT, digestArgv, digestNoticeOf, dispatchOutcome, boardDispatchOf, indexDispatchOf, isForcedBackground } from '../hooks/mods/dispatch'
import { BRIEF, HOME, spawnInput, world } from './world'
import type { World } from './world'

const T = (name: string) => `workbench-dev-team:${name}`
const DISPATCHER = `${HOME}/.claude-workbench/bin/dispatch-agent.sh`

const agentCall = (subagentType: string, prompt: string, extra: Record<string, unknown> = {}) =>
  ({ tool: 'Agent', tool_use_id: 'toolu_1', description: 'a task', prompt, subagent_type: subagentType, ...extra }) as never

type Engine = { tool: { call: (e: never) => Promise<unknown> }; agent: { spawn: (e: never) => Promise<unknown> } }

async function dispatch($: Engine, w: World, call: Record<string, unknown>): Promise<void> {
  let release: () => void = () => undefined
  const released = new Promise<void>(resolve => (release = resolve))
  const reached = new Promise<void>(resolve => (w.hold = { reached: resolve, released }))
  const answer = $.tool.call(call as never)
  await reached
  const extra = { tool_use_id: call.tool_use_id, background: call.run_in_background === true, ...(call.model === undefined ? {} : { model: call.model }) }
  await $.agent.spawn(spawnInput(String(call.subagent_type), String(call.prompt), extra))
  release()
  await answer
  w.hold = undefined
}

type Answer = { deny?: string; result?: { status?: string; content?: { text: string }[] }; context?: string[] }

describe('Board-mode Watson — the dispatcher runs in place of the Agent call', () => {
  for (const [line, label] of [
    ['dispatched watson pid=4242 log=/Users/tester/.claude-workbench/dev-team-logs/watson-42-x.log', 'dispatched'],
    ['SKIP\ta run dispatched on this item is still alive (pid 7)', 'SKIP'],
    ['ESCALATE\tthe item is wedged', 'ESCALATE'],
    ['REPRIEVE\thuman re-activated a previously-escalated item', 'REPRIEVE'],
  ] as const) {
    test(`a ${label} first line is the call's answer, and nothing is spawned`, async ($, on) => {
      const w = world(on, { run: argv => (argv[1] === DISPATCHER ? { exitCode: 0, stdout: `${line}\nsecond line\n`, stderr: '' } : undefined) })
      const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
      expect(answer.deny).toBeUndefined()
      expect(answer.result?.status).toBe('completed')
      expect(answer.result?.content?.map(c => c.text)).toEqual([line])
      expect(answer.context).toEqual([DISPATCH_CONTEXT])
      expect(w.runs).toEqual([['bash', DISPATCHER, 'watson', 'o/r#42']])
      expect(w.ran).toEqual([])
      expect(w.spawned).toEqual([])
    })
  }

  test('a mode type named directly, and blank lines around the token, dispatch too', async ($, on) => {
    const w = world(on, { run: () => ({ exitCode: 0, stdout: 'SKIP\tx\n', stderr: '' }) })
    await $.tool.call(agentCall(T('watson-board'), '\n  Item ID: o/r#7  \n'))
    await $.tool.call(agentCall(T('watson-direct'), 'Item ID: o/r#8'))
    expect(w.runs).toEqual([
      ['bash', DISPATCHER, 'watson', 'o/r#7'],
      ['bash', DISPATCHER, 'watson', 'o/r#8'],
    ])
    expect(w.ran).toEqual([])
  })

  test('a dispatcher that exits non-zero refuses the call with its reason, and spawns nothing', async ($, on) => {
    const w = world(on, { run: () => ({ exitCode: 1, stdout: '', stderr: 'dispatch-agent.sh: could not create a run folder\n' }) })
    const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
    expect(answer.deny).toContain('could not create a run folder')
    expect(answer.deny).toContain('Nothing was spawned')
    expect(w.ran).toEqual([])
  })

  test('a non-zero exit refuses the call even when the dispatcher printed a line', async ($, on) => {
    const w = world(on, { run: () => ({ exitCode: 2, stdout: 'usage: dispatch-agent.sh ...\n', stderr: '' }) })
    const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
    expect(answer.deny).toContain('usage: dispatch-agent.sh')
    expect(answer.result).toBeUndefined()
    expect(w.ran).toEqual([])
  })

  test('a dispatcher that cannot run refuses the call, never falls through to a spawn', async ($, on) => {
    const w = world(on, { run: () => new Error('ENOENT') })
    const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
    expect(answer.deny).toContain('the dispatcher could not run')
    expect(w.ran).toEqual([])
  })

  test('a dispatcher that prints nothing refuses the call', async ($, on) => {
    world(on, { run: () => ({ exitCode: 0, stdout: '\n', stderr: '' }) })
    const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
    expect(answer.deny).toContain('exit 0, no output')
  })

  test('with HOME unset the call is refused, and nothing runs', async ($, on) => {
    const w = world(on, { envFails: true })
    const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))) as Answer
    expect(answer.deny).toContain('HOME is not set')
    expect(w.runs).toEqual([])
    expect(w.ran).toEqual([])
  })

  // Direct mode, and everything that is not a main-session Watson token, is
  // left to the Agent tool exactly as before.
  for (const [label, type, prompt, extra] of [
    ['a Direct-mode brief', T('watson'), BRIEF, {}],
    ['a brief quoting the token', T('watson'), BRIEF.replace('It drops a field.', 'It drops a field, as Item ID: o/r#9 showed.'), {}],
    ['a bare id, which the dispatch gate judges', T('watson'), '42', {}],
    ['a numeric Item ID', T('watson'), 'Item ID: 42', {}],
    ['a UUID Item ID', T('watson'), 'Item ID: 3f2b1c4d-1a2b-4c3d-9e8f-001122334455', {}],
    ['a PVTI_ Item ID', T('watson'), 'Item ID: PVTI_lADOABC123', {}],
    ['Holmes with the token', T('holmes'), 'Item ID: o/r#42', {}],
    ['a generic agent with the token', 'general-purpose', 'Item ID: o/r#42', {}],
  ] as const) {
    test(`${label} reaches the Agent tool, and runs no dispatcher`, async ($, on) => {
      const w = world(on)
      const answer = (await $.tool.call(agentCall(type, prompt, extra))) as Answer
      expect(answer.deny).toBeUndefined()
      expect(w.runs.filter(argv => argv[1] === DISPATCHER)).toEqual([])
      expect(w.calls.map(c => c.prompt)).toEqual([prompt])
    })
  }

  test("a sub-agent's Watson token reaches the Agent tool, and runs no dispatcher", async ($, on) => {
    const w = world(on)
    await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42', { agentId: 'agent-7' }))
    expect(w.runs).toEqual([])
    expect(w.ran).toEqual(['Agent: '])
  })

  for (const [label, lane] of [
    ['rejects', () => new Error('callerLane rejects before session start')],
    ['answers main', () => 'main' as const],
    ['answers sub-agent', () => 'sub-agent' as const],
  ] as const) {
    test(`a call with an agentId never runs the dispatcher when callerLane ${label}`, async ($, on) => {
      const w = world(on, { lane, run: () => ({ exitCode: 0, stdout: 'dispatched watson pid=1 log=x\n', stderr: '' }) })
      const answer = (await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42', { agentId: 'agent-7' }))) as Answer
      expect(w.runs.filter(argv => argv[1] === DISPATCHER)).toEqual([])
      expect(answer.result?.content).toBeUndefined()
      expect(w.ran).toEqual(['Agent: '])
    })
  }

  test('a lane callerLane cannot give is read as the main session, so the dispatcher runs', async ($, on) => {
    const w = world(on, { lane: () => new Error('unknown'), run: () => ({ exitCode: 0, stdout: 'SKIP\tx\n', stderr: '' }) })
    await $.tool.call(agentCall(T('watson'), 'Item ID: o/r#42'))
    expect(w.runs).toEqual([['bash', DISPATCHER, 'watson', 'o/r#42']])
    expect(w.ran).toEqual([])
  })
})

describe('background by default — a main-session dev-team dispatch', () => {
  const ROUTED: Record<string, string> = { watson: 'watson-direct', holmes: 'holmes-local', lestrade: 'lestrade', 'holmes-local': 'holmes-local' }
  for (const type of ['watson', 'holmes', 'lestrade', 'holmes-local']) {
    test(`${type} with no run_in_background spawns in the background, and the call reaches the engine as the model wrote it`, async ($, on) => {
      const w = world(on)
      const call = agentCall(T(type), BRIEF)
      await dispatch($ as never, w, call)
      expect(w.calls).toEqual([call])
      expect(w.backgrounds).toEqual([true])
      expect(w.spawned.map(s => [s.subagentType, s.model])).toEqual([[T(ROUTED[type] ?? ''), 'claude-opus-5-5[1m]']])
    })
  }

  test('the spawn keeps the type, prompt and model a direct spawn of the same brief gets', async ($, on) => {
    const w = world(on)
    for (const type of ['watson', 'holmes', 'lestrade']) {
      await dispatch($ as never, w, agentCall(T(type), BRIEF, { tool_use_id: `toolu_call_${type}` }))
      await $.agent.spawn(spawnInput(T(type), BRIEF))
    }
    const [watsonCall, watsonDirect, holmesCall, holmesDirect, lestradeCall, lestradeDirect] = w.spawned
    expect(watsonCall).toEqual(watsonDirect)
    expect(holmesCall).toEqual(holmesDirect)
    expect(lestradeCall).toEqual(lestradeDirect)
    expect(holmesCall?.prompt).not.toBe(BRIEF)
  })

  test('a call that asked for the foreground spawns in the foreground', async ($, on) => {
    const w = world(on)
    await dispatch($ as never, w, agentCall(T('watson'), BRIEF, { run_in_background: false }))
    expect(w.calls.map(c => c.run_in_background)).toEqual([false])
    expect(w.backgrounds).toEqual([false])
  })

  test('a call that asked for the background stays there', async ($, on) => {
    const w = world(on)
    await dispatch($ as never, w, agentCall(T('holmes'), BRIEF, { run_in_background: true }))
    expect(w.calls.map(c => c.run_in_background)).toEqual([true])
    expect(w.backgrounds).toEqual([true])
  })

  test('a generic agent, and holmes-lens, are left as the call set them', async ($, on) => {
    const w = world(on)
    await dispatch($ as never, w, agentCall('general-purpose', BRIEF))
    await dispatch($ as never, w, agentCall(T('holmes-lens'), BRIEF, { tool_use_id: 'toolu_2' }))
    expect(w.calls.map(c => c.run_in_background)).toEqual([undefined, undefined])
    expect(w.backgrounds).toEqual([false, false])
  })

  test("a sub-agent's dev-team dispatch is left as the call set it", async ($, on) => {
    const w = world(on)
    await dispatch($ as never, w, agentCall(T('holmes'), BRIEF, { agentId: 'agent-3' }))
    expect(w.calls.map(c => c.run_in_background)).toEqual([undefined])
    expect(w.backgrounds).toEqual([false])
  })

  test('the mark ends with its call, so a later spawn under the same id is not put in the background', async ($, on) => {
    const w = world(on)
    await dispatch($ as never, w, agentCall(T('watson'), BRIEF))
    await $.agent.spawn(spawnInput(T('watson'), BRIEF, { tool_use_id: 'toolu_1', background: false }))
    expect(w.backgrounds).toEqual([true, false])
  })

  test('a spawn under another id, while a marked call is in flight, runs in the foreground', async ($, on) => {
    const w = world(on)
    let release: () => void = () => undefined
    const released = new Promise<void>(resolve => (release = resolve))
    const reached = new Promise<void>(resolve => (w.hold = { reached: resolve, released }))
    const answer = $.tool.call(agentCall(T('watson'), BRIEF))
    await reached
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF, { tool_use_id: 'toolu_other', background: false }))
    await $.agent.spawn(spawnInput(T('watson'), BRIEF, { tool_use_id: 'toolu_1', background: false }))
    release()
    await answer
    expect(w.backgrounds).toEqual([false, true])
  })

  test('a marked call that throws leaves no mark, so a spawn under its id runs in the foreground', async ($, on) => {
    const w = world(on)
    w.agentCall = 'throw'
    const thrown = await $.tool.call(agentCall(T('watson'), BRIEF)).then(
      () => false,
      () => true,
    )
    expect(thrown).toBe(true)
    expect(w.calls.map(c => c.tool_use_id)).toContain('toolu_1')
    await $.agent.spawn(spawnInput(T('watson'), BRIEF, { tool_use_id: 'toolu_1', background: false }))
    expect(w.backgrounds).toEqual([false])
  })
})

describe('dispatch — the pure rules', () => {
  test('boardDispatchOf takes only a whole `Item ID: <owner/repo#n>` to a Watson type, and gives the key', () => {
    expect(boardDispatchOf(T('watson'), 'Item ID: o/r#42')).toBe('o/r#42')
    expect(boardDispatchOf(T('watson'), ' Item ID:  mike-bronner/workbench_dev.team#7 ')).toBe('mike-bronner/workbench_dev.team#7')
    expect(boardDispatchOf(T('watson'), 'Item ID: o/r#42\nplease')).toBeUndefined()
    expect(boardDispatchOf(T('holmes'), 'Item ID: o/r#42')).toBeUndefined()
    expect(boardDispatchOf('watson', 'Item ID: o/r#42')).toBeUndefined()
    expect(boardDispatchOf(undefined, 'Item ID: o/r#42')).toBeUndefined()
    expect(indexDispatchOf).toBe(boardDispatchOf)
  })

  for (const prompt of [
    'Item ID: 42',
    '42',
    'Item ID: 3f2b1c4d-1a2b-4c3d-9e8f-001122334455',
    'Item ID: PVTI_lADOABC123',
    'PVTI_abc',
    'Item ID: o/r#0',
    'Item ID: o/r#',
    'Item ID: o/r',
    'Item ID: r#5',
    'Item ID: o/r/x#5',
    'Item ID: o/r#5a',
    'Item ID: o/r #5',
  ]) {
    test(`boardDispatchOf gives no key for ${JSON.stringify(prompt)}`, () => {
      expect(boardDispatchOf(T('watson'), prompt)).toBeUndefined()
    })
  }

  test('dispatchOutcome takes the first non-blank line, and refuses a non-zero exit', () => {
    expect(dispatchOutcome({ exitCode: 0, stdout: '\n\nSKIP\tx\nmore\n', stderr: '' })).toEqual({ line: 'SKIP\tx' })
    expect(dispatchOutcome({ exitCode: 2, stdout: '', stderr: 'usage: x\n' })).toHaveProperty('deny')
  })

  test('isForcedBackground leaves an explicit choice alone', () => {
    expect(isForcedBackground(T('watson'), undefined)).toBe(true)
    expect(isForcedBackground(T('watson'), false)).toBe(false)
    expect(isForcedBackground(T('watson'), true)).toBe(false)
    expect(isForcedBackground('Explore', undefined)).toBe(false)
  })
})

describe('Holmes Board-mode spawn — the digest ceiling check runs first', () => {
  const isDigestRun = (argv: readonly string[]) => argv[2] === '--compact-digest'
  const digestRuns = (w: { runs: string[][] }) => w.runs.filter(isDigestRun)
  const WARNING = '⚠️ /v/dev-team/top-lessons.md is 16000 bytes, over its 15000-byte ceiling, and compaction cannot bring it under.'
  const promptOf = (w: { spawned: { prompt: string }[] }) => w.spawned[0]?.prompt ?? ''

  test('a Holmes Item ID spawn runs the check, and a digest within the ceiling adds nothing', async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    expect(digestRuns(w)).toHaveLength(1)
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-board')])
    expect(promptOf(w)).not.toContain(DIGEST_LABEL)
  })

  test('the check runs the plugin\'s own bundled dispatcher, never the installed copy', async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    const [argv] = digestRuns(w)
    expect(argv?.[0]).toBe('bash')
    expect(argv?.[1]?.endsWith('/bin/dispatch-agent.sh')).toBe(true)
    expect(argv?.[1]).not.toBe(DISPATCHER)
    expect(argv?.[1]).not.toContain('.claude-workbench')
    expect(digestArgv('/p')).toEqual(['bash', '/p/bin/dispatch-agent.sh', '--compact-digest'])
  })

  test('with HOME unset the check does not run, and the prompt says it could not', async ($, on) => {
    const w = world(on, { isHomeUnset: true })
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    expect(digestRuns(w)).toEqual([])
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-board')])
    expect(promptOf(w)).toContain(`${DIGEST_LABEL} ⚠️ the top-lessons digest ceiling check could not run (no process)`)
  })

  test('a digest that cannot come under puts its warning in the prompt, and the run still starts', async ($, on) => {
    const w = world(on, { run: argv => (argv[2] === '--compact-digest' ? { exitCode: 1, stdout: `DIGEST\t${WARNING}\n`, stderr: '' } : undefined) })
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    expect(w.spawned.map(s => s.subagentType)).toEqual([T('holmes-board')])
    expect(promptOf(w).startsWith('Item ID: o/r#5\n\n')).toBe(true)
    expect(promptOf(w)).toContain(`${DIGEST_LABEL} ${WARNING} Quote this line in your report.`)
    expect(promptOf(w)).not.toContain('DIGEST\t')
  })

  test('a check that cannot run says so in the prompt', async ($, on) => {
    const w = world(on, { run: argv => (argv[2] === '--compact-digest' ? new Error('ENOENT') : undefined) })
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    expect(promptOf(w)).toContain(`${DIGEST_LABEL} ⚠️ the top-lessons digest ceiling check could not run (no process)`)
  })

  test('a check that exits non-zero with no output says so in the prompt', async ($, on) => {
    const w = world(on, { run: argv => (argv[2] === '--compact-digest' ? { exitCode: 127, stdout: '', stderr: 'No such file\n' } : undefined) })
    await $.agent.spawn(spawnInput(T('holmes'), 'Item ID: o/r#5'))
    expect(promptOf(w)).toContain('could not run (exit 127)')
  })

  test('no other mode runs the check', async ($, on) => {
    const w = world(on)
    await $.agent.spawn(spawnInput(T('holmes'), BRIEF))
    await $.agent.spawn(spawnInput(T('lestrade'), 'Item ID: o/r#5'))
    await $.agent.spawn(spawnInput(T('watson'), BRIEF))
    expect(digestRuns(w)).toEqual([])
  })

  test('digestNoticeOf is silent on exit 0 and keeps the warning text without its tag', () => {
    expect(digestNoticeOf({ exitCode: 0, stdout: 'DIGEST\tcompacted x\n' })).toBeUndefined()
    expect(digestNoticeOf({ exitCode: 1, stdout: '\nDIGEST\tover\n' })).toBe(`${DIGEST_LABEL} over Quote this line in your report.`)
    expect(digestNoticeOf(undefined)).toContain('could not run (no process)')
  })
})
