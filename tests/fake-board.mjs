import { appendFileSync, readFileSync, writeFileSync } from 'node:fs'
import { createInterface } from 'node:readline'

const { FAKE_BOARD_SCENARIO: SCENARIO, FAKE_BOARD_LOG: LOG, FAKE_BOARD_PID: PID } = process.env

if (PID) writeFileSync(PID, String(process.pid))

function scenario() {
  try {
    return JSON.parse(readFileSync(SCENARIO, 'utf8'))
  } catch {
    return {}
  }
}

const DESCRIBED = {
  boards: [
    {
      owner: 'o',
      number: 1,
      roles: [
        { name: 'lestrade', lane: ['triage'] },
        { name: 'holmes', lane: ['review'] },
        { name: 'watson', lane: ['backlog', 'development'] },
      ],
    },
    { owner: 'p', number: 2, roles: [{ name: 'watson', lane: ['development', 'approved'] }] },
  ],
}

const reply = message => process.stdout.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`)

const world = scenario()
if (world.noise) process.stdout.write('npm notice: a line that is no JSON-RPC\n')

createInterface({ input: process.stdin }).on('line', line => {
  const request = JSON.parse(line)
  if (LOG) appendFileSync(LOG, `${JSON.stringify(request)}\n`)
  const { id, method, params = {} } = request
  if (method.startsWith('notifications/')) return
  if (method === 'initialize') {
    if (world.initialize) return reply({ id, error: world.initialize })
    return reply({ id, result: { protocolVersion: params.protocolVersion, capabilities: { tools: {} }, serverInfo: { name: 'fake-board', version: '1' } } })
  }
  const name = params.name
  const args = params.arguments ?? {}
  const tools = world.tools ?? {}
  const answer = tools[`${name}#${args.lane}`] ?? tools[name] ?? { result: name === 'describe_board' ? DESCRIBED : { items: [] } }
  if (answer.exit !== undefined) process.exit(answer.exit)
  if (answer.hang) return
  if (answer.rpcError) return reply({ id, error: answer.rpcError })
  if (answer.isError !== undefined) return reply({ id, result: { content: [{ type: 'text', text: answer.isError }], isError: true } })
  const text = typeof answer.raw === 'string' ? answer.raw : JSON.stringify(answer.result)
  return reply({ id, result: { content: [{ type: 'text', text }] } })
})
