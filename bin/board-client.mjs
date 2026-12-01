import { spawn } from 'node:child_process'
import { readFileSync, writeSync } from 'node:fs'
import { dirname, join } from 'node:path'
import { createInterface } from 'node:readline'
import { fileURLToPath } from 'node:url'

const ROOT = join(dirname(fileURLToPath(import.meta.url)), '..')
const ROLES = ['lestrade', 'holmes', 'watson']
const LIMIT = 25
const TIMEOUT_MS = Number(process.env.DISPATCH_BOARD_TIMEOUT_MS) || 360_000

let child

function fail(reason) {
  writeSync(2, `${String(reason).replace(/\s+/g, ' ').trim()}\n`)
  child?.kill()
  process.exit(1)
}

const isObject = value => typeof value === 'object' && value !== null && !Array.isArray(value)

function expand(value) {
  return value.replace(/\$\{([^}]*)\}/g, (_, ref) => {
    if (ref === 'CLAUDE_PLUGIN_ROOT') return ROOT
    const option = /^user_config\.([A-Za-z0-9_]+)$/.exec(ref)
    if (option) return process.env[`CLAUDE_PLUGIN_OPTION_${option[1].toUpperCase()}`] ?? ''
    const variable = /^([A-Za-z_][A-Za-z0-9_]*)(?::-(.*))?$/s.exec(ref)
    if (!variable) fail(`The plugin's workbench-board entry holds \${${ref}}, which the board client cannot expand.`)
    const set = process.env[variable[1]]
    return variable[2] === undefined ? (set ?? '') : set ? set : variable[2]
  })
}

function serverOf() {
  let manifest
  try {
    manifest = JSON.parse(readFileSync(join(ROOT, '.claude-plugin', 'plugin.json'), 'utf8'))
  } catch {
    fail("The plugin's manifest could not be read, so the board server cannot start.")
  }
  const entry = manifest?.mcpServers?.['workbench-board']
  const strings = list => Array.isArray(list) && list.every(one => typeof one === 'string')
  const env = entry?.env ?? {}
  if (!isObject(entry) || typeof entry.command !== 'string' || !strings(entry.args ?? []) || !isObject(env) || !strings(Object.values(env))) {
    fail("The plugin's manifest has no workbench-board server to start.")
  }
  return {
    command: expand(entry.command),
    args: (entry.args ?? []).map(expand),
    env: Object.fromEntries(Object.entries(env).map(([name, value]) => [name, expand(value)])),
  }
}

const server = serverOf()
setTimeout(() => fail(`The board server did not answer within ${Math.round(TIMEOUT_MS / 1000)} seconds.`), TIMEOUT_MS).unref()

child = spawn(server.command, server.args, { env: { ...process.env, ...server.env }, stdio: ['pipe', 'pipe', 'ignore'] })
child.on('error', () => fail(`${server.command} could not start the board server.`))
child.on('close', code => fail(`The board server exited${code === null ? '' : ` with code ${code}`} before it answered.`))
child.stdin.on('error', () => undefined)

const pending = new Map()
createInterface({ input: child.stdout }).on('line', line => {
  let message
  try {
    message = JSON.parse(line)
  } catch {
    return
  }
  const answer = isObject(message) ? pending.get(message.id) : undefined
  if (answer === undefined) return
  pending.delete(message.id)
  answer(message)
})

let lastId = 0
const send = message => child.stdin.write(`${JSON.stringify({ jsonrpc: '2.0', ...message })}\n`)
const request = (method, params) =>
  new Promise(resolve => {
    const id = ++lastId
    pending.set(id, resolve)
    send({ id, method, params })
  })

const rpcError = message => `${message.error?.code ?? '?'}: ${message.error?.message ?? 'no message'}`

async function call(name, args) {
  const message = await request('tools/call', { name, arguments: args })
  if (isObject(message.error)) fail(`The board server refused ${name} with JSON-RPC error ${rpcError(message)}`)
  const text = message.result?.content?.[0]?.text
  if (typeof text !== 'string') fail(`The board server answered ${name} with no text.`)
  if (message.result.isError === true) return { error: text }
  try {
    return { value: JSON.parse(text) }
  } catch {
    return { error: `${name} answered with something that is not JSON` }
  }
}

const initialized = await request('initialize', {
  protocolVersion: '2025-06-18',
  capabilities: {},
  clientInfo: { name: 'workbench-dev-team-board-pane', version: '1' },
})
if (isObject(initialized.error)) fail(`The board server refused initialize with JSON-RPC error ${rpcError(initialized)}`)
send({ method: 'notifications/initialized' })

const described = await call('describe_board', {})
if ('error' in described) fail(`The board could not be described: ${described.error}`)
if (!Array.isArray(described.value?.boards)) fail('describe_board answered with no boards list.')

const roles = described.value.boards.flatMap(board => (Array.isArray(board?.roles) ? board.roles : []))

const itemOf = item =>
  isObject(item) && typeof item.key === 'string'
    ? { key: item.key, isPr: item.kind === 'pull_request', title: typeof item.title === 'string' ? item.title : null }
    : undefined

async function laneOf(role) {
  const own = roles.filter(entry => entry?.name === role)
  if (own.length === 0) return { error: `no board has a ${role} role` }
  const states = [...new Set(own.flatMap(entry => (Array.isArray(entry.lane) ? entry.lane : [])).filter(state => typeof state === 'string'))]
  const listed = await call('list_items', { role, lane: role, order: 'oldest', limit: LIMIT })
  if ('error' in listed) return { error: listed.error }
  if (!Array.isArray(listed.value?.items)) return { error: 'answered with no items list' }
  const items = listed.value.items.map(itemOf)
  if (items.includes(undefined)) return { error: 'answered with an item that has no key' }
  return { states, limit: LIMIT, items }
}

const lanes = {}
for (const role of ROLES) lanes[role] = await laneOf(role)

child.removeAllListeners('close')
child.stdin.end()
child.kill()
process.stdout.write(`${JSON.stringify({ lanes })}\n`)
