import { describe, expect, test } from 'claude-code/testing'

import type { Call, Facts, Ledger } from '../hooks/mods/verdict-guard'
import {
  APPROVAL_MARKS,
  CHECKS_ARGV,
  EMPTY_LEDGER,
  approvalFault,
  approvalOf,
  bodyFault,
  checksOf,
  disputeFault,
  factArgs,
  factOf,
  isBoardWrite,
  isWatched,
  judgeBoard,
  judgeDigestEdit,
  judgeDigestWrite,
  judgeNote,
  observe,
  vaultOf,
  verdictFailed,
  whyOf,
} from '../hooks/mods/verdict-guard'
import { complete, world } from './world'

const notFound = (path: string) => {
  const text = `Document not found: '${path}'. Find the path with search or list_documents.`
  return { isError: true, result: [{ type: 'text', text }], text }
}

const T = (name: string) => `workbench-dev-team:${name}`
const BOARD = (name: string) => `mcp__plugin_workbench-dev-team_workbench-board__${name}`
const MEM = (name: string) => `mcp__plugin_workbench-core_memory__${name}`
const FOUND = (key: string, state: string | null) =>
  JSON.stringify({ found: true, item: { key, repo: key.split('#')[0], number: Number(key.split('#')[1]), kind: 'issue', logical_state: state }, fields: { Status: 'In Review' }, field_catalog: [] })

const DESCRIBED = (repo: string, roles: Record<string, unknown>[]) =>
  JSON.stringify({ repo, governed: roles.length > 0, boards: roles.length > 0 ? [{ owner: 'o', number: 1, roles }] : [] })
const ROLES = [
  { name: 'lestrade', login: 'build-app[bot]', lane: ['triage'] },
  { name: 'watson', login: 'build-app[bot]', lane: ['development'] },
  { name: 'holmes', login: 'review-app[bot]', lane: ['review'] },
]
const LOGINS = { repo: 'o/r', roles: { lestrade: 'build-app[bot]', watson: 'build-app[bot]', holmes: 'review-app[bot]' } }

const READY: Ledger = { ...EMPTY_LEDGER, seq: 5, itemId: 'o/r#42', repo: 'o/r', issue: 42, status: 'review', lastGetItemAt: 5, feedbackSearches: 2 }
const FACTS: Facts = { pr: 9, decision: 'review', checks: 'pass', strikes: 0, approval: 'holmes' }

const APPROVE_BODY = [
  '✅ **Approved**',
  '',
  '## Review Summary',
  '- reviewed',
  '',
  '## 📋 Non-blocking follow-ups',
  '- None.',
  '',
  APPROVAL_MARKS.holmes,
].join('\n')

const PERSON_BODY = APPROVE_BODY.replace(APPROVAL_MARKS.holmes, `- .github/ci.yml: a rule needs a person\n\n${APPROVAL_MARKS.person}`)

const CHANGES_BODY = [
  '🔄 **Changes Requested**',
  '',
  '## Issues Found',
  '- a bug',
  '',
  "## What's Good",
  '- tests',
  '',
  '## 📋 Non-blocking follow-ups',
  '- None.',
  '',
  'Please address the above and re-request review.',
].join('\n')

const DISPUTE_BODY = [
  '<!-- holmes-ac-dispute -->',
  '@mikebronner AC #2 says "x" but the implementation does y.',
  '',
  '| Option | Pros | Cons | Grade |',
  '|---|---|---|---|',
  '| 1: keep | a | b | All met |',
  '| 2: amend | a | b | AC2 partly met: c |',
  '| 3: revert | a | b | AC2 not met: d |',
  '',
  '**Recommendation:** option 1 (all met), because it holds.',
].join('\n')

const STRIKE_BODY = ['🛑 **Escalating to @mikebronner — this review still found blockers.**', '', '## Issues Found This Round', '- x', '', "## What's Good", '- y'].join('\n')

const review = (decision: string, body: string, extra: Record<string, unknown> = {}): Call => ({
  tool: BOARD('submit_review'),
  item: 'o/r#42',
  role: 'holmes',
  pull_request: 9,
  decision,
  body,
  ...extra,
})
const comment = (body: string, extra: Record<string, unknown> = {}): Call => ({ tool: BOARD('add_comment'), item: 'o/r#42', role: 'holmes', pull_request: 9, body, ...extra })
const move = (to: string): Call => ({ tool: BOARD('move_item'), item: 'o/r#42', role: 'holmes', to })

describe('verdict guard — which tools it watches', () => {
  test('the four workbench-board write tools, under the plugin prefix, are board writes', () => {
    for (const name of ['submit_review', 'add_comment', 'move_item', 'create_issue']) expect([name, isBoardWrite(BOARD(name))]).toEqual([name, true])
  })

  test('board reads, other board writes, old The Index names and lookalikes are not board writes', () => {
    for (const tool of [BOARD('get_item'), BOARD('update_fields'), BOARD('move'), 'mcp__the-index__submit_review', 'mcp__the-index__move', 'mcp__plugin_workbench-dev-team_workbench-board__submit_review_x'])
      expect([tool, isBoardWrite(tool)]).toEqual([tool, false])
  })

  test('every workbench-board tool is watched, so get_item answers reach the ledger', () => {
    expect([isWatched(BOARD('get_item')), isWatched('mcp__the-index__get_item')]).toEqual([true, false])
  })
})

describe('verdict guard — board writes (C1, C5–C8, C12–C14, C16)', () => {
  test('a well-formed approve on a fresh item in review passes', () => {
    expect(judgeBoard(READY, review('approve', APPROVE_BODY), FACTS)).toBeUndefined()
  })

  test('a well-formed request-changes below three strikes passes', () => {
    expect(judgeBoard(READY, review('request_changes', CHANGES_BODY), { ...FACTS, strikes: 2 })).toBeUndefined()
  })

  for (const [label, ledger, call, facts, rule] of [
    ['a write signed as another role', READY, review('approve', APPROVE_BODY, { role: 'watson' }), FACTS, 'C7'],
    ['a write before any get_item', { ...READY, itemId: undefined }, review('approve', APPROVE_BODY), FACTS, 'C8'],
    ['a write on an item no longer in review', { ...READY, status: 'done' }, review('approve', APPROVE_BODY), FACTS, 'C8'],
    ['a write on an item whose status could not be read', { ...READY, status: undefined }, review('approve', APPROVE_BODY), FACTS, 'C8'],
    ['a write on an item read before the helpers ran', { ...READY, lastAgentAt: 6 }, review('approve', APPROVE_BODY), FACTS, 'C8'],
    ['a write after one feedback search', { ...READY, feedbackSearches: 1 }, review('approve', APPROVE_BODY), FACTS, 'C16'],
    ['a review of another item', READY, review('approve', APPROVE_BODY, { item: 'o/r#43' }), FACTS, 'C7'],
    ['a second review', { ...READY, reviewed: 'request_changes' }, review('approve', APPROVE_BODY), FACTS, 'C7'],
    ['a review when no PR is linked', READY, review('approve', APPROVE_BODY), { ...FACTS, pr: null }, 'C13'],
    ['a review when the PR could not be resolved', READY, review('approve', APPROVE_BODY), { ...FACTS, pr: undefined }, 'C13'],
    ['a review naming a PR that is not the linked one', READY, review('approve', APPROVE_BODY, { pull_request: 420 }), FACTS, 'C13'],
    ['a review of a decision request', READY, review('approve', APPROVE_BODY), { ...FACTS, decision: 'decision-request' }, 'C14'],
    ['a review when the decision check could not run', READY, review('approve', APPROVE_BODY), { ...FACTS, decision: undefined }, 'C14'],
    ['an approve while a check is pending', READY, review('approve', APPROVE_BODY), { ...FACTS, checks: 'pending' }, 'C12'],
    ['an approve while a check fails', READY, review('approve', APPROVE_BODY), { ...FACTS, checks: 'fail' }, 'C12'],
    ['an approve when the checks could not be read', READY, review('approve', APPROVE_BODY), { ...FACTS, checks: undefined }, 'C12'],
    ['an approve with no follow-ups section', READY, review('approve', APPROVE_BODY.replace('## 📋 Non-blocking follow-ups', '')), FACTS, 'C5'],
    ['an approve with the request-changes head', READY, review('approve', APPROVE_BODY.replace('✅ **Approved**', '🔄 **Changes Requested**')), FACTS, 'C5'],
    ["a request-changes with no What's Good", READY, review('request_changes', CHANGES_BODY.replace("## What's Good", '')), FACTS, 'C5'],
    ['a request-changes at three strikes', READY, review('request_changes', CHANGES_BODY), { ...FACTS, strikes: 3 }, 'C1'],
    ['a request-changes when the strike count could not run', READY, review('request_changes', CHANGES_BODY), { ...FACTS, strikes: undefined }, 'C1'],
  ] as [string, Ledger, Call, Facts, string][]) {
    test(`${label} is refused under ${rule}`, () => {
      expect(judgeBoard(ledger, call, facts)).toContain(`Verdict guard (workbench-dev-team), ${rule}.`)
    })
  }

  test('the stale refusal tells Holmes to write nothing and report the stale exit', () => {
    expect(judgeBoard({ ...READY, status: 'done' }, move('approved'), FACTS)).toContain('⏭️ reviewed #<issue_number>')
  })

  test('the required checks decide an approve: failed and cancelled are blockers, pending waits, none required passes', () => {
    const approve = review('approve', APPROVE_BODY)
    expect(judgeBoard(READY, approve, { ...FACTS, checks: 'fail', why: { checks: 'build' } })).toContain('A failed required check is a blocker: request changes and name the failing job.')
    expect(judgeBoard(READY, approve, { ...FACTS, checks: 'cancelled', why: { checks: 'build' } })).toContain('Neither approve nor request changes, and count no strike. Escalate')
    expect(judgeBoard(READY, approve, { ...FACTS, checks: 'pending', why: { checks: 'build' } })).toContain('Do not approve yet: leave the item in review')
    expect(judgeBoard(READY, approve, { ...FACTS, checks: 'none' })).toBeUndefined()
  })

  test('a cancelled-check escalation passes while a required check is cancelled, and is held to its own shape', () => {
    const body = '<!-- holmes-ci-cancelled -->\n@mikebronner The required check build was cancelled on PR #9. Please re-run it.'
    const cancelled: Facts = { ...FACTS, checks: 'cancelled', why: { checks: 'build' } }
    expect(judgeBoard(READY, comment(body), cancelled)).toBeUndefined()
    expect(judgeBoard(READY, comment(body), { ...cancelled, strikes: undefined })).toBeUndefined()
    expect(judgeBoard(READY, comment(body), { ...FACTS, checks: 'pass' })).toContain('no required check on PR #9 is cancelled')
    expect(judgeBoard(READY, comment(body.replace('build', 'lint')), cancelled)).toContain('the cancelled job build')
    expect(judgeBoard(READY, comment(body.replace('Please re-run it.', 'Thoughts?')), cancelled)).toContain('a request to re-run the job')
    expect(judgeBoard(READY, comment(body.replace('@mikebronner ', '')), cancelled)).toContain('@mikebronner')
  })

  test('a move to escalated follows a cancelled-check escalation', () => {
    expect(observe(READY, comment('<!-- holmes-ci-cancelled -->\n@mikebronner re-run build'), {}, false).escalated).toBe(true)
  })

  test('with no memory tool, the feedback-search gate does not apply', () => {
    const none = { ...READY, feedbackSearches: 0 }
    expect(judgeBoard(none, review('approve', APPROVE_BODY), { ...FACTS, memoryAvailable: false })).toBeUndefined()
    expect(judgeBoard(none, review('approve', APPROVE_BODY), { ...FACTS, memoryAvailable: true })).toContain('C16')
  })

  test('a holmes-answer passes on a decision request, and is refused on finished work', () => {
    const answer = comment('<!-- holmes-answer -->\nOption 2, because it is smaller.')
    expect(judgeBoard(READY, answer, { ...FACTS, decision: 'decision-request' })).toBeUndefined()
    expect(judgeBoard(READY, answer, FACTS)).toContain('C14')
  })

  test('a well-formed AC-dispute escalation passes', () => {
    expect(judgeBoard(READY, comment(DISPUTE_BODY), FACTS)).toBeUndefined()
  })

  for (const [label, body] of [
    ['two option rows', DISPUTE_BODY.replace(/\n\| 3: revert[^\n]*/u, '')],
    ['no recommendation', DISPUTE_BODY.replace('**Recommendation:**', 'Recommendation:')],
    ['no table header', DISPUTE_BODY.replace('| Option | Pros | Cons | Grade |', '| Choice | Pros | Cons |')],
    ['the marker below the first line', `Hi\n${DISPUTE_BODY}`],
  ] as const) {
    test(`an AC-dispute escalation with ${label} is refused under C6`, () => {
      expect(judgeBoard(READY, comment(body), FACTS)).toContain('C6')
    })
  }

  test('a strike escalation passes at three strikes, and is refused below three or without its sections', () => {
    expect(judgeBoard(READY, comment(STRIKE_BODY), { ...FACTS, strikes: 3 })).toBeUndefined()
    expect(judgeBoard(READY, comment(STRIKE_BODY), { ...FACTS, strikes: 2 })).toContain('C1')
    expect(judgeBoard(READY, comment(STRIKE_BODY.replace('## Issues Found This Round', '')), { ...FACTS, strikes: 3 })).toContain('C6')
  })

  test('any other comment on the PR, or one on the issue, is refused', () => {
    expect(judgeBoard(READY, comment('LGTM'), FACTS)).toContain('C6')
    expect(judgeBoard(READY, comment('<!-- holmes-answer -->\nx', { pull_request: undefined }), FACTS)).toContain('C7')
  })

  test('an expansion comment passes only on an item a get_item found', () => {
    const expand = comment('<!-- expand-from: PR#9 -->\nmore', { item: 'o/r#30', pull_request: undefined })
    expect(judgeBoard({ ...READY, expandable: ['o/r#30'] }, expand, FACTS)).toBeUndefined()
    expect(judgeBoard(READY, expand, FACTS)).toContain('C7')
  })

  test('a follow-up issue passes once the item is fresh, and is held to the freshness rule', () => {
    const issue: Call = { tool: BOARD('create_issue'), role: 'holmes', repo: 'o/r', title: 't', body: 'b' }
    expect(judgeBoard(READY, issue, FACTS)).toBeUndefined()
    expect(judgeBoard({ ...READY, status: 'done' }, issue, FACTS)).toContain('C8')
  })

  for (const [to, ledger, ok] of [
    ['approved', { ...READY, reviewed: 'approve' }, true],
    ['approved', { ...READY, reviewed: 'request_changes' }, false],
    ['development', { ...READY, reviewed: 'request_changes' }, true],
    ['development', { ...READY, answered: true }, true],
    ['development', { ...READY, reviewed: 'approve' }, false],
    ['escalated', { ...READY, escalated: true }, true],
    ['escalated', READY, false],
    ['done', { ...READY, reviewed: 'approve' }, false],
    ['approved', { ...READY, reviewed: 'approve', moved: 'approved' }, false],
  ] as [string, Ledger, boolean][]) {
    test(`a move to ${to} after ${ledger.reviewed ?? (ledger.answered ? 'an answer' : ledger.escalated ? 'an escalation' : 'no verdict')}${ledger.moved ? ' and a move' : ''} ${ok ? 'passes' : 'is refused'}`, () => {
      const result = judgeBoard(ledger, move(to), FACTS)
      if (ok) expect(result).toBeUndefined()
      else expect(result).toContain('C7')
    })
  }

  test('a move to a Status column name instead of a logical state is refused', () => {
    expect(judgeBoard({ ...READY, reviewed: 'approve' }, move('Approved'), FACTS)).toContain('C7')
    expect(judgeBoard({ ...READY, reviewed: 'request_changes' }, move('In Progress'), FACTS)).toContain('C7')
  })

  test('the item is in review only by its logical state, so a column-named status is stale', () => {
    expect(judgeBoard({ ...READY, status: 'In Review' }, review('approve', APPROVE_BODY), FACTS)).toContain('C8')
  })

  test('a review with no pull_request is refused under C13', () => {
    expect(judgeBoard(READY, review('approve', APPROVE_BODY, { pull_request: undefined }), FACTS)).toContain('pull_request undefined is not the PR linked to #42')
  })

  test('a write with no role, even one signed agent: holmes, is refused under C7', () => {
    expect(judgeBoard(READY, review('approve', APPROVE_BODY, { role: undefined, agent: 'holmes' }), FACTS)).toContain('a board write signed as null')
  })

  test('a move with no linked PR is refused, so the broken state stays visible', () => {
    expect(judgeBoard({ ...READY, reviewed: 'approve' }, move('approved'), { ...FACTS, pr: null })).toContain('no PR for #42')
  })
})

describe('verdict guard — approval policy (C5)', () => {
  test('the policy script decides the mark: only a first line of holmes lets Holmes approve alone', () => {
    expect(approvalOf('holmes\n')).toBe('holmes')
    for (const out of ['person\n- x: no rule matches it', '', 'holmesish', 'ok\nholmes', null, undefined]) expect(approvalOf(out)).toBe('person')
  })

  test('approvalFault wants the mark the policy names, on a line of its own, and never both marks', () => {
    expect(approvalFault(APPROVE_BODY, 'holmes')).toBeUndefined()
    expect(approvalFault(PERSON_BODY, 'person')).toBeUndefined()
    expect(approvalFault(APPROVE_BODY, 'person')).toBe(`lacks the approval-policy line ${APPROVAL_MARKS.person}`)
    expect(approvalFault(PERSON_BODY, 'holmes')).toBe(`lacks the approval-policy line ${APPROVAL_MARKS.holmes}`)
    expect(approvalFault(`${APPROVE_BODY}\n${APPROVAL_MARKS.person}`, 'person')).toContain('carries both approval-policy lines')
    expect(approvalFault(APPROVE_BODY.replace(APPROVAL_MARKS.holmes, `Note: ${APPROVAL_MARKS.holmes}`), 'holmes')).toContain('lacks')
  })

  test('an approve that claims Holmes is enough is refused when the policy needs a person, and names the paths', () => {
    const deny = judgeBoard(READY, review('approve', APPROVE_BODY), { ...FACTS, approval: 'person', why: { approval: '.github/ci.yml: a rule needs a person' } })
    expect(deny).toContain('Verdict guard (workbench-dev-team), C5.')
    expect(deny).toContain('a person must approve (.github/ci.yml: a rule needs a person)')
    expect(judgeBoard(READY, review('approve', PERSON_BODY), { ...FACTS, approval: 'person' })).toBeUndefined()
  })

  test('an approve that says a person must approve is refused when the policy lets Holmes approve alone', () => {
    expect(judgeBoard(READY, review('approve', PERSON_BODY), FACTS)).toContain("says Holmes's approval is enough")
  })

  test('with no policy answer the guard fails closed to a person', () => {
    expect(judgeBoard(READY, review('approve', APPROVE_BODY), { ...FACTS, approval: undefined })).toContain('C5')
    expect(judgeBoard(READY, review('approve', PERSON_BODY), { ...FACTS, approval: undefined })).toBeUndefined()
  })

  test('a request-changes needs no approval-policy line', () => {
    expect(judgeBoard(READY, review('request_changes', CHANGES_BODY), { ...FACTS, approval: undefined })).toBeUndefined()
  })
})

describe('verdict guard — body shapes', () => {
  test('bodyFault names each missing part', () => {
    expect(bodyFault('approve', APPROVE_BODY)).toBeUndefined()
    expect(bodyFault('approve', APPROVE_BODY.replace('## Review Summary', ''))).toContain('## Review Summary')
    expect(bodyFault('request_changes', CHANGES_BODY)).toBeUndefined()
    expect(bodyFault('request_changes', CHANGES_BODY.replace('## Issues Found', '## Problems'))).toContain('## Issues Found')
  })

  test('disputeFault accepts the shape and names a missing separator row', () => {
    expect(disputeFault(DISPUTE_BODY)).toBeUndefined()
    expect(disputeFault(DISPUTE_BODY.replace('|---|---|---|---|\n', ''))).toContain('separator')
  })
})

describe('verdict guard — what the run did (observe)', () => {
  const call = (tool: string, fields: Record<string, unknown> = {}): Call => ({ tool, ...fields })

  const get = (item: string) => call(BOARD('get_item'), { item, role: 'holmes' })

  test('get_item of the item records its key, repo, issue and logical state, and when it was read', () => {
    const after = observe(EMPTY_LEDGER, get('o/r#42'), { text: FOUND('o/r#42', 'review') }, false)
    expect([after.itemId, after.repo, after.issue, after.status, after.lastGetItemAt]).toEqual(['o/r#42', 'o/r', 42, 'review', 1])
  })

  test('the status is the logical state, never the Status column', () => {
    const answer = JSON.parse(FOUND('o/r#42', null)) as { item: Record<string, unknown>; fields: Record<string, unknown> }
    answer.item.status = 'In Review'
    answer.fields.Status = 'In Review'
    expect(observe(EMPTY_LEDGER, get('o/r#42'), { text: JSON.stringify(answer) }, false).status).toBeUndefined()
  })

  test('get_item of another item leaves the status, and an unreadable or not-found answer leaves it unknown', () => {
    const own = observe(EMPTY_LEDGER, get('o/r#42'), { text: FOUND('o/r#42', 'review') }, false)
    expect(observe(own, get('o/r#43'), { text: FOUND('o/r#43', 'done') }, false).status).toBe('review')
    expect(observe(own, get('o/r#42'), { text: 'not json' }, false).status).toBeUndefined()
    expect(observe(own, get('o/r#42'), { text: JSON.stringify({ found: false, reason: 'not_on_board', item: 'o/r#42' }) }, false).status).toBeUndefined()
  })

  test('a get_item on another key that answers found:true makes that key expandable, and found:false does not', () => {
    const own = observe(EMPTY_LEDGER, get('o/r#42'), { text: FOUND('o/r#42', 'review') }, false)
    const found = observe(own, get('o/r#30'), { text: FOUND('o/r#30', 'backlog') }, false)
    expect([found.expandable, found.itemId, found.lastGetItemAt]).toEqual([['o/r#30'], 'o/r#42', 1])
    expect(observe(own, get('o/r#31'), { text: JSON.stringify({ found: false, reason: 'no_such_item', item: 'o/r#31' }) }, false).expandable).toEqual([])
    expect(observe(own, get('o/r#32'), { text: FOUND('o/r#32', 'backlog') }, true).expandable).toEqual([])
  })

  test('describe_board records each role login for the repo it was asked about', () => {
    const described = (repo: string, roles: Record<string, unknown>[]) => observe(EMPTY_LEDGER, call(BOARD('describe_board'), { repo }), { text: DESCRIBED(repo, roles) }, false)
    expect(described('o/r', ROLES).logins).toEqual(LOGINS)
    expect(described('o/r', [{ name: 'watson', login: null }, ...ROLES.slice(2)]).logins).toEqual({ repo: 'o/r', roles: { holmes: 'review-app[bot]' } })
    expect(described('o/r', []).logins).toBeUndefined()
    expect(observe(EMPTY_LEDGER, call(BOARD('describe_board'), { repo: 'o/r' }), { text: 'not json' }, false).logins).toBeUndefined()
    expect(observe(EMPTY_LEDGER, call(BOARD('describe_board'), { repo: 'o/r' }), { text: DESCRIBED('o/r', ROLES) }, true).logins).toBeUndefined()
  })

  test('a move_item records its target state', () => {
    expect(observe(READY, call(BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'approved' }), { text: '{}' }, false).moved).toBe('approved')
  })

  test('an Agent call marks the helpers as later than the last read', () => {
    const read = observe(EMPTY_LEDGER, get('o/r#42'), { text: FOUND('o/r#42', 'review') }, false)
    const after = observe(read, call('Agent'), {}, false)
    expect(after.lastAgentAt > after.lastGetItemAt).toBe(true)
  })

  test('every attempted search in the feedback folder counts, an errored one too, and no other search', () => {
    let ledger = observe(EMPTY_LEDGER, call(MEM('search'), { folder: 'feedback', query: 'repo' }), { text: '[]' }, false)
    ledger = observe(ledger, call(MEM('search'), { query: 'repo' }), { text: '[]' }, false)
    ledger = observe(ledger, call(MEM('search'), { folder: 'feedback', query: 'x' }), { isError: true, text: 'down' }, true)
    expect(ledger.feedbackSearches).toBe(2)
  })

  test('the memory server\'s not-found error, quoted as it really answers, records the path as free', () => {
    const path = 'dev-team/review-learnings/o-r-pr9-2026-10-30-101500-a1b2c3.md'
    let ledger = observe(EMPTY_LEDGER, call(MEM('read'), { path }), notFound(path), true)
    ledger = observe(ledger, call(MEM('read'), { path: 'other.md' }), { text: '# a note' }, false)
    ledger = observe(ledger, call(MEM('read'), { path: 'locked.md' }), { isError: true, result: [{ type: 'text', text: 'Internal error: index locked' }], text: 'Internal error: index locked' }, true)
    ledger = observe(ledger, call('Bash', { command: 'openssl rand -hex 3' }), { result: { stdout: 'a1b2c3\n' } }, false)
    ledger = observe(ledger, call('Bash', { command: 'date +%H%M%S' }), { result: { stdout: '101500\n' } }, false)
    ledger = observe(ledger, call('Bash', { command: 'echo a1b2c4' }), { result: { stdout: 'a1b2c4\n' } }, false)
    expect([ledger.notFound, ledger.tokens, ledger.times]).toEqual([[path], ['a1b2c3'], ['101500']])
  })

  test('a checkout open records its path, and close forgets it', () => {
    const open = observe(EMPTY_LEDGER, call('Bash', { command: '/p/bin/holmes-checkout.sh open o/r 9 /s' }), { result: { stdout: '/s/holmes.abc123\n' } }, false)
    expect(open.checkouts).toEqual(['/s/holmes.abc123'])
    expect(observe(open, call('Bash', { command: '/p/bin/holmes-checkout.sh close /s/holmes.abc123' }), { result: { stdout: '' } }, false).checkouts).toEqual([])
  })
})

describe('verdict guard — learning notes (C2)', () => {
  const PATH = 'dev-team/review-learnings/o-r-pr9-2026-10-30-101500-a1b2c3.md'
  const NOTED: Ledger = { ...READY, notFound: [PATH], tokens: ['a1b2c3'], times: ['101500'] }
  const note = (path: string, tags: unknown = ['dev-team', 'review-learnings', 'holmes', 'correctness']): Call => ({ tool: MEM('write'), path, frontmatter: { tags }, content: 'x' })

  test('a note named from printed values, on a path read as free, with a category, passes', () => {
    expect(judgeNote(NOTED, note(PATH))).toBeUndefined()
  })

  for (const [label, ledger, call] of [
    ['a path not in the note shape', NOTED, note('dev-team/review-learnings/o-r-pr9-today.md')],
    ['a time date never printed', { ...NOTED, times: ['101501'] }, note(PATH)],
    ['a token openssl never printed', { ...NOTED, tokens: ['ffffff'] }, note(PATH)],
    ['a path no read proved free', { ...NOTED, notFound: [] }, note(PATH)],
    ['no category tag', NOTED, note(PATH, ['dev-team', 'holmes'])],
  ] as [string, Ledger, Call][]) {
    test(`${label} is refused under C2`, () => {
      expect(judgeNote(ledger, call)).toContain('C2')
    })
  }

  test('a note for an item that left review is refused under C8', () => {
    expect(judgeNote({ ...NOTED, status: 'done' }, note(PATH))).toContain('C8')
  })

  test('a write outside review-learnings is not this rule', () => {
    expect(judgeNote(READY, note('progress/x.md'))).toBeUndefined()
  })
})

describe('verdict guard — the top-lessons digest (C15)', () => {
  const digest = (counts: [string, number | string][], approvals = 100, meta = 'Fixing the instance is not the class.') =>
    [
      '# Top Review Lessons — read before coding or triaging',
      '',
      `**Clean first-pass approvals:** ${approvals}`,
      '',
      '> **Scope:** a digest.',
      '',
      '## The meta-rule',
      '',
      meta,
      '',
      '---',
      '',
      ...counts.flatMap(([name, n], i) => [`## ${i + 1}. ${name} — ${n} ${n === 1 ? 'event' : 'events'}`, '', `- a rule for ${name}`, '']),
      '---',
      '',
      '## Maintaining this digest',
      '',
      'Rules, not history.',
      '',
    ].join('\n')
  const CURRENT = `---\nname: Dev-Team Top Review Lessons\n---\n\n${digest([['correctness', 10], ['nitpick', 4]])}`

  test('a write that adds a rule, ranked, with the protected blocks carried through, passes', () => {
    expect(judgeDigestWrite(digest([['correctness', 11], ['nitpick', 4]]).replace('- a rule for nitpick', '- a rule for nitpick\n- a new rule'), CURRENT)).toBeUndefined()
  })

  for (const [label, content] of [
    ['a write whose only change is a count', digest([['correctness', 11], ['nitpick', 4]])],
    ['a write out of rank order', digest([['nitpick', 4], ['correctness', 11]])],
    ['a write that changes the approvals count', digest([['correctness', 11], ['nitpick', 4]], 101).replace('nitpick\n', 'nitpick\n- new\n')],
    ['a write that changes the meta-rule block', digest([['correctness', 11], ['nitpick', 4]], 100, 'Changed.')],
    ['a write that drops the Maintaining section', digest([['correctness', 11], ['nitpick', 4]]).replace(/## Maintaining this digest[\s\S]*$/u, '- new\n')],
  ] as const) {
    test(`${label} is refused`, () => {
      expect(judgeDigestWrite(content, CURRENT)).toContain('C15')
    })
  }

  test('with no digest yet, a ranked write passes and an unranked one is refused', () => {
    expect(judgeDigestWrite(digest([['correctness', 1]]), undefined)).toBeUndefined()
    expect(judgeDigestWrite(digest([['correctness', 1], ['nitpick', 2]]), undefined)).toContain('C15')
  })

  test('a count-bump edit that keeps the ranking passes, and one that breaks it is refused', () => {
    expect(judgeDigestEdit('## 2. nitpick — 4 events', '## 2. nitpick — 5 events', CURRENT)).toBeUndefined()
    expect(judgeDigestEdit('## 2. nitpick — 4 events', '## 2. nitpick — 11 events', CURRENT)).toContain('C15')
  })

  test('a count-bump edit below an approximate ~N heading passes when the ranking holds, and is refused when it breaks', () => {
    const approx = `---\nname: Dev-Team Top Review Lessons\n---\n\n${digest([['correctness', '~108'], ['test-honesty', 89], ['nitpick', 13]])}`
    expect(judgeDigestEdit('## 2. test-honesty — 89 events', '## 2. test-honesty — 90 events', approx)).toBeUndefined()
    expect(judgeDigestEdit('## 2. test-honesty — 89 events', '## 2. test-honesty — 109 events', approx)).toContain('test-honesty (109) ranks below correctness (108)')
    expect(judgeDigestEdit('## 1. correctness — ~108 events', '## 1. correctness — ~88 events', approx)).toContain('test-honesty (89) ranks below correctness (88)')
  })

  test('a ranked write with an approximate ~N heading passes, and one out of rank order is refused', () => {
    const approx = digest([['correctness', '~108'], ['nitpick', 4]])
    expect(judgeDigestWrite(digest([['correctness', '~108'], ['nitpick', 5]]).replace('- a rule for nitpick', '- a rule for nitpick\n- a new rule'), approx)).toBeUndefined()
    expect(judgeDigestWrite(digest([['nitpick', 4], ['correctness', '~108']]), approx)).toContain('correctness (108) ranks below nitpick (4)')
  })

  test('a heading whose count the guard cannot read is refused by name, not as a ranking break', () => {
    const odd = `---\nname: Dev-Team Top Review Lessons\n---\n\n${digest([['correctness', 'about 108'], ['test-honesty', 89]])}`
    const edit = judgeDigestEdit('## 2. test-honesty — 89 events', '## 2. test-honesty — 90 events', odd)
    expect(edit).toContain('the digest heading "## 1. correctness — about 108 events" is malformed')
    expect(edit).not.toContain('would break the ranking')
    const write = judgeDigestWrite(digest([['correctness', 11], ['nitpick', '4ish']]), CURRENT)
    expect(write).toContain('the digest heading "## 2. nitpick — 4ish events" is malformed')
    expect(write).not.toContain('would not be ranked')
    expect(judgeDigestEdit('## 2. nitpick — 4 events', '## 2. nitpick — four events', CURRENT)).toContain('"## 2. nitpick — four events" is malformed')
  })

  test('an edit of a digest the guard could not read is refused', () => {
    expect(judgeDigestEdit('a', 'b', undefined)).toContain('C15')
  })
})

describe('verdict guard — what the guard runs', () => {
  test('checksOf reads gh pr checks --required --json: failed, cancelled, pending, passed, none required, and unreadable', () => {
    const rows = (...buckets: string[]) => JSON.stringify(buckets.map((bucket, i) => ({ name: `job${i}`, bucket })))
    expect(checksOf({ exitCode: 1, stdout: rows('pass', 'fail', 'pending'), stderr: '' })).toEqual({ checks: 'fail', names: ['job1'] })
    expect(checksOf({ exitCode: 1, stdout: rows('pass', 'cancel'), stderr: '' })).toEqual({ checks: 'cancelled', names: ['job1'] })
    expect(checksOf({ exitCode: 8, stdout: rows('pending', 'pass'), stderr: '' })).toEqual({ checks: 'pending', names: ['job0'] })
    expect(checksOf({ exitCode: 0, stdout: rows('pass', 'skipping'), stderr: '' })).toEqual({ checks: 'pass', names: [] })
    expect(checksOf({ exitCode: 1, stdout: '', stderr: "no required checks reported on the 'x' branch" })).toEqual({ checks: 'none', names: [] })
    expect(checksOf({ exitCode: 4, stdout: '', stderr: 'auth' }).checks).toBeUndefined()
  })

  test('the guard asks gh for the required checks only, so a failed optional check never reaches it', () => {
    expect(CHECKS_ARGV(9, 'o/r')).toEqual(['gh', 'pr', 'checks', '9', '-R', 'o/r', '--required', '--json', 'name,bucket'])
  })

  test('factArgs gives each script the arguments its CLI takes, with the role logins from describe_board', () => {
    const ledger = { ...READY, logins: LOGINS }
    expect(factArgs('holmes-find-pr.sh', 'o/r', 42, ledger)).toEqual({ args: ['o/r', '42'] })
    expect(factArgs('holmes-decision-request.sh', 'o/r', 9, ledger)).toEqual({ args: ['o/r', '9', 'lestrade=build-app[bot]', 'watson=build-app[bot]', 'holmes=review-app[bot]'] })
    expect(factArgs('holmes-strike-count.sh', 'o/r', 9, ledger)).toEqual({ args: ['o/r', '9', 'review-app[bot]'] })
    expect(factArgs('holmes-approval-policy.sh', 'o/r', 9, ledger)).toEqual({ args: ['o/r', '9'] })
    expect(factArgs('holmes-strike-count.sh', 'O/R', 9, ledger)).toEqual({ args: ['O/R', '9', 'review-app[bot]'] })
  })

  test('factArgs names the missing logins, and never reads them from another repo', () => {
    expect(factArgs('holmes-decision-request.sh', 'o/r', 9, READY)).toEqual({ missing: 'the lestrade, watson, holmes logins are missing, because no describe_board for o/r answered in this run' })
    expect(factArgs('holmes-strike-count.sh', 'o/r', 9, { ...READY, logins: { ...LOGINS, repo: 'o/other' } })).toEqual({ missing: 'the holmes login is missing, because no describe_board for o/r answered in this run' })
    expect(factArgs('holmes-decision-request.sh', 'o/r', 9, { ...READY, logins: { repo: 'o/r', roles: { holmes: 'review-app[bot]' } } })).toEqual({ missing: 'the lestrade, watson logins are missing, because describe_board for o/r named none' })
    expect(factArgs('holmes-approval-policy.sh', 'o/r', 9, READY)).toEqual({ args: ['o/r', '9'] })
    const missing = { missing: 'the holmes login is missing' }
    expect([factOf(missing), whyOf(missing)]).toEqual([undefined, 'the holmes login is missing'])
  })

  test('factOf reads a script: 0 is its line, 1 is none, anything else is unknown', () => {
    expect(factOf({ exitCode: 0, stdout: '9\n' })).toBe('9')
    expect(factOf({ exitCode: 1, stdout: '' })).toBeNull()
    expect(factOf({ exitCode: 2, stdout: '' })).toBeUndefined()
    expect(factOf(undefined)).toBeUndefined()
  })

  test('vaultOf resolves the vault as the dispatcher does: the variable, then core memory_path, then the default', () => {
    expect(vaultOf('/env/vault', '{"memory_path":"/core/vault"}', '/h')).toBe('/env/vault')
    expect(vaultOf(undefined, '{"memory_path":"/core/vault"}', '/h')).toBe('/core/vault')
    expect(vaultOf('', 'not json', '/h')).toBe('/h/Documents/Claude/Memory')
  })
})

describe('verdict guard — wired into tool.call', () => {
  const ITEM = FOUND('o/r#42', 'review')
  const NOTE = 'dev-team/review-learnings/o-r-pr9-2026-10-30-101500-a1b2c3.md'
  const DIGEST = [
    '---',
    'name: Dev-Team Top Review Lessons',
    '---',
    '',
    '# Top Review Lessons — read before coding or triaging',
    '',
    '**Clean first-pass approvals:** 100',
    '',
    '## 1. correctness — 10 events',
    '',
    '- a rule',
    '',
  ].join('\n')
  type Scripts = { decision?: string; strikes?: string; policy?: string; buckets?: string[]; failing?: string }
  const scripts = (o: Scripts) => (argv: readonly string[]) => {
    const script = (argv[1] ?? '').split('/').pop() ?? ''
    if (script === o.failing) return { exitCode: 2, stdout: '', stderr: `gh: HTTP 502 in ${script}` }
    if (script === 'holmes-find-pr.sh') return { exitCode: 0, stdout: '9\n', stderr: '' }
    if (script === 'holmes-decision-request.sh') return { exitCode: 0, stdout: `${o.decision ?? 'review'}\n`, stderr: '' }
    if (script === 'holmes-strike-count.sh') return { exitCode: 0, stdout: `${o.strikes ?? '0'}\n`, stderr: '' }
    if (script === 'holmes-approval-policy.sh') return { exitCode: 0, stdout: `${o.policy ?? 'holmes'}\n`, stderr: '' }
    if (argv[0] === 'gh' && argv[2] === 'checks') {
      const buckets = o.buckets ?? ['pass']
      return { exitCode: buckets.includes('pending') ? 8 : 0, stdout: JSON.stringify(buckets.map((bucket, i) => ({ name: `job${i}`, bucket }))), stderr: '' }
    }
    return undefined
  }
  const answers = (input: Record<string, unknown>) => {
    if (input.tool === BOARD('get_item')) return { result: ITEM, text: ITEM }
    if (input.tool === BOARD('describe_board')) return { result: DESCRIBED('o/r', ROLES), text: DESCRIBED('o/r', ROLES) }
    if (input.tool === MEM('read') && typeof input.path === 'string' && input.path.startsWith('dev-team/review-learnings/')) return notFound(input.path)
    if (input.tool === 'Bash' && input.command === 'date +%H%M%S') return { result: { stdout: '101500\n', stderr: '', interrupted: false } }
    if (input.tool === 'Bash' && input.command === 'openssl rand -hex 3') return { result: { stdout: 'a1b2c3\n', stderr: '', interrupted: false } }
    return undefined
  }
  const holmesBoard = (o: Scripts = {}) => ({
    lane: () => 'top-level-agent' as const,
    env: { CLAUDE_CODE_AGENT: T('holmes-board'), WORKBENCH_MEMORY_PATH: '/vault' },
    roots: ['/scratch/session'],
    run: scripts(o),
    tools: answers,
  })
  const call = (tool: string, fields: Record<string, unknown> = {}) => ({ tool, tool_use_id: 'toolu_1', ...fields }) as never
  const reached = (w: ReturnType<typeof world>, tool: string) => w.calls.filter(c => c.tool === tool).length
  type Caller = { tool: { call: (e: never) => Promise<unknown> } }
  const denyOf = async ($: Caller, tool: string, fields: Record<string, unknown> = {}) => ((await $.tool.call(call(tool, fields))) as { deny?: string }).deny

  async function prepare($: Caller, isDescribed = true) {
    if (isDescribed) await $.tool.call(call(BOARD('describe_board'), { repo: 'o/r' }))
    await $.tool.call(call(BOARD('get_item'), { item: 'o/r#42', role: 'holmes' }))
    await $.tool.call(call(MEM('search'), { query: 'o/r', folder: 'feedback' }))
    await $.tool.call(call(MEM('search'), { query: 'parser', folder: 'feedback' }))
  }

  test('the whole prescribed Board-mode run, with real answer shapes, has no step refused', async ($, on) => {
    const w = world(on, holmesBoard())
    w.files.set('/vault/dev-team/top-lessons.md', DIGEST)
    const steps: [string, Record<string, unknown>][] = [
      [BOARD('describe_board'), { repo: 'o/r' }],
      [BOARD('get_item'), { item: 'o/r#42', role: 'holmes' }],
      ['Agent', { subagent_type: T('holmes-lens'), prompt: 'lens 1', description: 'd' }],
      ['Agent', { subagent_type: T('holmes-lens'), prompt: 'lens 2', description: 'd' }],
      [BOARD('get_item'), { item: 'o/r#42', role: 'holmes' }],
      [MEM('search'), { query: 'o/r', folder: 'feedback' }],
      [MEM('search'), { query: 'parser', folder: 'feedback' }],
      [BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY }],
      [BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'approved' }],
      [BOARD('create_issue'), { role: 'holmes', repo: 'o/r', title: 'Umbrella', body: 'b' }],
      ['Bash', { command: 'date +%H%M%S', description: 'd' }],
      ['Bash', { command: 'openssl rand -hex 3', description: 'd' }],
      [MEM('read'), { path: NOTE }],
      [MEM('write'), { path: NOTE, frontmatter: { tags: ['dev-team', 'review-learnings', 'holmes', 'clean-approve'] }, content: 'x' }],
      [MEM('edit'), { path: 'dev-team/top-lessons.md', old_text: '**Clean first-pass approvals:** 100', new_text: '**Clean first-pass approvals:** 101' }],
    ]
    for (const [tool, fields] of steps) expect([tool, await denyOf($ as never, tool, fields)]).toEqual([tool, undefined])
    expect(w.calls.length).toBe(steps.length)
  })

  test('the whole decision-request flow, answer then move, has no step refused', async ($, on) => {
    const w = world(on, holmesBoard({ decision: 'decision-request' }))
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('add_comment'), { item: 'o/r#42', role: 'holmes', pull_request: 9, body: '<!-- holmes-answer -->\nOption 2, because it is smaller.' })).toBeUndefined()
    expect(await denyOf($ as never, BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'development' })).toBeUndefined()
    expect([reached(w, BOARD('add_comment')), reached(w, BOARD('move_item'))]).toEqual([1, 1])
  })

  test('the whole prescribed Local-mode run has no step refused', async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('holmes-local') }, tools: answers })
    const path = 'dev-team/review-learnings/workbench-dev-team-local-2026-10-30-101500-a1b2c3.md'
    const steps: [string, Record<string, unknown>][] = [
      [MEM('search'), { query: 'workbench-dev-team', folder: 'feedback' }],
      [MEM('search'), { query: 'parser', folder: 'feedback' }],
      ['Bash', { command: 'git status --short', description: 'd' }],
      ['Bash', { command: 'git diff HEAD', description: 'd' }],
      ['Agent', { subagent_type: T('holmes-lens'), prompt: 'lens', description: 'd' }],
      ['Bash', { command: 'date +%H%M%S', description: 'd' }],
      ['Bash', { command: 'openssl rand -hex 3', description: 'd' }],
      [MEM('read'), { path }],
      [MEM('write'), { path, frontmatter: { tags: ['dev-team', 'review-learnings', 'holmes', 'correctness'] }, content: 'x' }],
    ]
    for (const [tool, fields] of steps) expect([tool, await denyOf($ as never, tool, fields)]).toEqual([tool, undefined])
    expect(w.calls.length).toBe(steps.length)
  })

  for (const [script, decision, reason] of [
    ['holmes-find-pr.sh', 'approve', 'could not resolve the PR'],
    ['holmes-decision-request.sh', 'approve', 'could not tell whether this PR is a decision request'],
    ['holmes-strike-count.sh', 'request_changes', 'could not compute the strike count'],
  ] as const) {
    test(`${script} exiting 2 refuses the verdict, with its reason`, async ($, on) => {
      const w = world(on, holmesBoard({ failing: script }))
      await prepare($ as never)
      const deny = await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision, body: decision === 'approve' ? APPROVE_BODY : CHANGES_BODY })
      expect(deny).toContain(reason)
      expect(deny).toContain(`exit 2: gh: HTTP 502 in ${script}`)
      expect(reached(w, BOARD('submit_review'))).toBe(0)
    })
  }

  for (const [decision, body, run] of [
    ['request_changes', CHANGES_BODY, ['holmes-find-pr.sh', 'holmes-decision-request.sh', 'holmes-strike-count.sh']],
    ['approve', APPROVE_BODY, ['holmes-find-pr.sh', 'holmes-decision-request.sh', 'holmes-approval-policy.sh']],
  ] as const) {
    test(`a ${decision} runs each script with the arguments factArgs builds, which test-holmes-scripts.sh runs through the real CLI`, async ($, on) => {
      const w = world(on, holmesBoard())
      await prepare($ as never)
      expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision, body })).toBeUndefined()
      const ledger = { ...EMPTY_LEDGER, logins: LOGINS }
      const ran = w.runs.filter(argv => argv[0] === 'bash').map(argv => [(argv[1] ?? '').split('/').pop(), ...argv.slice(2)])
      expect(ran).toEqual(run.map(script => [script, ...(factArgs(script, 'o/r', script === 'holmes-find-pr.sh' ? 42 : 9, ledger) as { args: string[] }).args]))
      expect(ran[1]).toEqual(['holmes-decision-request.sh', 'o/r', '9', 'lestrade=build-app[bot]', 'watson=build-app[bot]', 'holmes=review-app[bot]'])
    })
  }

  for (const [label, describedRepo] of [
    ['no describe_board', undefined],
    ['a describe_board for another repo', 'o/other'],
  ] as const) {
    test(`with ${label}, a verdict is refused under C14, naming the missing logins, and no script runs without them`, async ($, on) => {
      const w = world(on, holmesBoard())
      if (describedRepo !== undefined) await $.tool.call(call(BOARD('describe_board'), { repo: describedRepo }))
      await prepare($ as never, false)
      const deny = await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'request_changes', body: CHANGES_BODY })
      expect(deny).toContain('C14')
      expect(deny).toContain('the lestrade, watson, holmes logins are missing, because no describe_board for o/r answered in this run')
      expect(reached(w, BOARD('submit_review'))).toBe(0)
      expect(w.runs.some(argv => /holmes-(decision-request|strike-count)\.sh$/u.test(argv[1] ?? ''))).toBe(false)
    })
  }

  test('an approve runs the policy script on the linked PR, and its person answer decides the mark', async ($, on) => {
    const w = world(on, holmesBoard({ policy: 'person\n- src/auth/a.ts: a rule needs a person' }))
    await prepare($ as never)
    const deny = await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })
    expect(deny).toContain('a person must approve (src/auth/a.ts: a rule needs a person)')
    expect(w.runs.find(argv => (argv[1] ?? '').endsWith('holmes-approval-policy.sh'))?.slice(2)).toEqual(['o/r', '9'])
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: PERSON_BODY })).toBeUndefined()
    expect(reached(w, BOARD('submit_review'))).toBe(1)
  })

  test('a request-changes never runs the policy script, so its failure cannot refuse the review', async ($, on) => {
    const w = world(on, holmesBoard({ failing: 'holmes-approval-policy.sh' }))
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'request_changes', body: CHANGES_BODY })).toBeUndefined()
    expect(reached(w, BOARD('submit_review'))).toBe(1)
    expect(w.runs.some(argv => (argv[1] ?? '').endsWith('holmes-approval-policy.sh'))).toBe(false)
  })

  test('a policy script that fails makes the guard want the person mark', async ($, on) => {
    const w = world(on, holmesBoard({ failing: 'holmes-approval-policy.sh' }))
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toContain('exit 2: gh: HTTP 502 in holmes-approval-policy.sh')
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: PERSON_BODY })).toBeUndefined()
    expect(reached(w, BOARD('submit_review'))).toBe(1)
  })

  test('with the vault down, two errored feedback searches still let the verdict through', async ($, on) => {
    const w = world(on, { ...holmesBoard(), tools: (input: Record<string, unknown>) => (input.tool === MEM('search') ? { isError: true, result: [{ type: 'text', text: 'down' }], text: 'down' } : answers(input)) })
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toBeUndefined()
    expect(reached(w, BOARD('submit_review'))).toBe(1)
  })

  test('without the two feedback searches, the review is refused and never reaches the engine', async ($, on) => {
    const w = world(on, holmesBoard())
    await $.tool.call(call(BOARD('get_item'), { item: 'o/r#42', role: 'holmes' }))
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toContain('C16')
    expect(reached(w, BOARD('submit_review'))).toBe(0)
  })

  test('a fourth round of request-changes is refused, and the strike escalation then passes', async ($, on) => {
    const w = world(on, holmesBoard({ strikes: '3' }))
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'request_changes', body: CHANGES_BODY })).toContain('C1')
    expect(await denyOf($ as never, BOARD('add_comment'), { item: 'o/r#42', role: 'holmes', pull_request: 9, body: STRIKE_BODY })).toBeUndefined()
    expect(await denyOf($ as never, BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'escalated' })).toBeUndefined()
    expect([reached(w, BOARD('submit_review')), reached(w, BOARD('add_comment')), reached(w, BOARD('move_item'))]).toEqual([0, 1, 1])
  })

  for (const [label, buckets, refused] of [
    ['a failed required check', ['pass', 'fail'], 'A failed required check is a blocker'],
    ['a cancelled required check', ['cancel'], '<!-- holmes-ci-cancelled -->'],
    ['a pending required check', ['pending'], 'Do not approve yet'],
    ['no required checks', [], undefined],
  ] as const) {
    test(`an approve with ${label} ${refused === undefined ? 'passes' : 'is refused'}`, async ($, on) => {
      const w = world(on, holmesBoard({ buckets: [...buckets] }))
      await prepare($ as never)
      const deny = await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })
      if (refused === undefined) expect(deny).toBeUndefined()
      else expect(deny).toContain(refused)
      expect(w.runs.find(argv => argv[0] === 'gh')).toEqual(['gh', 'pr', 'checks', '9', '-R', 'o/r', '--required', '--json', 'name,bucket'])
    })
  }

  test('a cancelled required check: the approve is refused, the escalation and the move pass, and no strike is counted', async ($, on) => {
    const w = world(on, holmesBoard({ buckets: ['pass', 'cancel'] }))
    await prepare($ as never)
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toContain('was cancelled (job1)')
    const body = '<!-- holmes-ci-cancelled -->\n@mikebronner The required check job1 was cancelled on PR #9. Please re-run it, then the review continues.'
    expect(await denyOf($ as never, BOARD('add_comment'), { item: 'o/r#42', role: 'holmes', pull_request: 9, body })).toBeUndefined()
    expect(await denyOf($ as never, BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'escalated' })).toBeUndefined()
    expect([reached(w, BOARD('submit_review')), reached(w, BOARD('add_comment')), reached(w, BOARD('move_item'))]).toEqual([0, 1, 1])
    expect(w.runs.some(argv => (argv[1] ?? '').endsWith('holmes-strike-count.sh'))).toBe(false)
  })

  test('a cancelled-check escalation with no cancelled check is refused, and the move after it too', async ($, on) => {
    const w = world(on, holmesBoard())
    await prepare($ as never)
    const body = '<!-- holmes-ci-cancelled -->\n@mikebronner The required check job0 was cancelled. Please re-run it.'
    expect(await denyOf($ as never, BOARD('add_comment'), { item: 'o/r#42', role: 'holmes', pull_request: 9, body })).toContain('no required check on PR #9 is cancelled')
    expect(await denyOf($ as never, BOARD('move_item'), { item: 'o/r#42', role: 'holmes', to: 'escalated' })).toContain('C7')
    expect([reached(w, BOARD('add_comment')), reached(w, BOARD('move_item'))]).toEqual([0, 0])
  })

  test('a helper spawned after the last read makes the next write wait for a fresh get_item', async ($, on) => {
    const w = world(on, holmesBoard())
    await prepare($ as never)
    await $.tool.call(call('Agent', { subagent_type: T('holmes-lens'), prompt: 'lens', description: 'd' }))
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toContain('C8')
    await $.tool.call(call(BOARD('get_item'), { item: 'o/r#42', role: 'holmes' }))
    expect(await denyOf($ as never, BOARD('submit_review'), { item: 'o/r#42', role: 'holmes', pull_request: 9, decision: 'approve', body: APPROVE_BODY })).toBeUndefined()
    expect(reached(w, BOARD('submit_review'))).toBe(1)
  })

  test('a checkout the run left open under a scratch root is removed when the run completes', async ($, on) => {
    const w = world(on, {
      ...holmesBoard(),
      tools: (input: Record<string, unknown>) =>
        input.tool === 'Bash' ? { result: { stdout: '/scratch/session/holmes.abc123\n', stderr: '', interrupted: false } } : answers(input),
    })
    await $.tool.call(call('Bash', { command: '/plugin/bin/holmes-checkout.sh open o/r 9 /scratch/session', description: 'd' }))
    await complete($ as never)
    expect(w.runs).toContainEqual(['rm', '-rf', '--', '/scratch/session/holmes.abc123'])
  })

  test('a recorded checkout whose parent is not a scratch root is left alone', async ($, on) => {
    const w = world(on, {
      ...holmesBoard(),
      tools: (input: Record<string, unknown>) =>
        input.tool === 'Bash' ? { result: { stdout: '/scratch/session/deeper/holmes.abc123\n', stderr: '', interrupted: false } } : answers(input),
    })
    await $.tool.call(call('Bash', { command: '/plugin/bin/holmes-checkout.sh open o/r 9 /scratch/session/deeper', description: 'd' }))
    await complete($ as never)
    expect(w.runs.filter(argv => argv[0] === 'rm')).toEqual([])
  })

  test("Holmes Local writing the digest is refused; its own note is not this guard's", async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('holmes-local') } })
    expect(await denyOf($ as never, MEM('edit'), { path: 'dev-team/top-lessons.md', old_text: 'a', new_text: 'b' })).toContain('C15')
    expect(await denyOf($ as never, MEM('write'), { path: 'dev-team/review-learnings/local-x.md', content: 'x' })).toBeUndefined()
    expect(reached(w, MEM('write'))).toBe(1)
  })

  test("Holmes external writing the digest is refused, as in Local mode; its own note is not this guard's", async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('holmes-external') } })
    expect(await denyOf($ as never, MEM('write'), { path: 'dev-team/top-lessons.md', content: 'x' })).toContain('C15')
    expect(await denyOf($ as never, MEM('edit'), { path: 'dev-team/top-lessons.md', old_text: 'a', new_text: 'b' })).toContain('C15')
    expect(await denyOf($ as never, MEM('write'), { path: 'dev-team/review-learnings/external-x.md', content: 'x' })).toBeUndefined()
    expect(reached(w, MEM('write'))).toBe(1)
  })

  test('when the mod cannot tell which Holmes run called, the call passes and the gap is logged', async ($, on) => {
    const w = world(on, { lane: () => new Error('lane unknown'), env: { CLAUDE_CODE_AGENT: T('holmes-board') } })
    expect(await denyOf($ as never, MEM('search'), { query: 'x', folder: 'feedback' })).toBeUndefined()
    expect(w.shown.some(line => line.includes('could not tell which agent made a call'))).toBe(true)
  })

  for (const [name, env] of [
    ['no agent type', {}],
    ['a type outside the dev-team', { CLAUDE_CODE_AGENT: 'general-purpose' }],
  ] as const) {
    test(`a call with ${name} passes quietly when the lane cannot be read`, async ($, on) => {
      const w = world(on, { lane: () => new Error('lane unknown'), env })
      expect(await denyOf($ as never, MEM('search'), { query: 'x', folder: 'feedback' })).toBeUndefined()
      expect(w.shown.some(line => line.includes('could not tell which agent made a call'))).toBe(false)
    })
  }

  test("another agent's board write is not judged", async ($, on) => {
    const w = world(on, { lane: () => 'top-level-agent', env: { CLAUDE_CODE_AGENT: T('watson-board') } })
    expect(await denyOf($ as never, BOARD('move_item'), { item: 'o/r#42', role: 'watson', to: 'review' })).toBeUndefined()
    expect(reached(w, BOARD('move_item'))).toBe(1)
  })
})

describe('verdict guard — a guard failure', () => {
  test('the refusal carries the error that caused it', () => {
    expect(verdictFailed(new Error('state store unreachable'))).toContain('(state store unreachable)')
    expect(verdictFailed('plain text')).toContain('(plain text)')
  })
})
