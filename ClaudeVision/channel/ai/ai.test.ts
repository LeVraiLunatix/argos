// The router and the budget against a fake Messages API on this machine: nothing is paid.
import { test, expect, afterEach } from 'bun:test'
import { mkdtempSync, rmSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { NANO, costOf, imageTokens, loadPricing, parsePricing } from './pricing'
import { IMAGES_PER_MINUTE, Ledger, PER_MINUTE } from './ledger'
import { Assistant } from './assistant'
import { serverTools, type Tools } from './tools'
import { fakeApi, jpeg } from './fake-api'

const table = loadPricing('/nowhere')
const pricing = () => table
const HAIKU = 'claude-haiku-5-5'
const SONNET = 'claude-sonnet-5-6'

const cleanups: (() => unknown)[] = []
afterEach(async () => { for (const c of cleanups.splice(0).reverse()) await c() })

function folder() {
  const dir = mkdtempSync(join(tmpdir(), 'argos-ai-'))
  cleanups.push(() => rmSync(dir, { recursive: true, force: true }))
  return dir
}

function books(now = () => Date.parse('2027-03-10T12:00:00Z'), path = join(folder(), 'usage.db')) {
  const ledger = new Ledger(path, pricing, 'Europe/Paris', now)
  cleanups.push(() => ledger.close())
  return { ledger, path }
}

const notes: Tools = {
  list: async () => [{ name: 'search_notes', description: 'notes', input_schema: { type: 'object', properties: {} } }],
  call: async () => ({ text: 'du pain', failed: false }),
  close: async () => {},
}

function setup(over: { tools?: Tools; now?: () => number; key?: string } = {}) {
  const api = fakeApi()
  cleanups.push(() => api.stop())
  const { ledger } = books(over.now)
  const assistant = new Assistant({
    apiKey: () => over.key ?? 'sk-ant-test-0000000000', baseURL: api.url, ledger, pricing, tools: over.tools ?? notes,
    tz: 'Europe/Paris', log: () => {}, now: over.now,
  })
  return { api, ledger, assistant }
}

test('prices are read from the versioned table, and a doubtful table is refused', () => {
  const haiku = table.models[HAIKU]
  // 1000 plain + 2000 written + 10000 read + 500 out, at the published Haiku 5.5 rates.
  const { cost, saved } = costOf(table, haiku, { input_tokens: 1000, cache_creation_input_tokens: 2000, cache_read_input_tokens: 10000, output_tokens: 500 })
  expect(cost / NANO).toBeCloseTo(0.1e-3 + 2000 * 0.125e-6 + 10000 * 0.01e-6 + 500 * 0.5e-6, 9)
  expect(saved).toBe(10000 * 90 - 2000 * 25)
  // Past 100K tokens the whole request moves to the higher rate.
  expect(costOf(table, haiku, { input_tokens: 200_000 }).cost).toBe(200_000 * 500)
  const broken = { version: 'x', source: 'x', webSearch: 0.01, models: { a: { premium: false, tiers: [{ upToPromptTokens: null, input: 0, cacheWrite5m: 1, cacheWrite1h: 1, cacheRead: 1, output: 1 }] } } }
  expect(() => parsePricing(JSON.stringify(broken))).toThrow('positive')
  expect(() => parsePricing('{"version":"1","source":"x","webSearch":0,"models":{}}')).toThrow()
})

test('image tokens follow the 28-pixel patches and the downscaling limit', () => {
  expect(imageTokens(jpeg(1000, 1000))).toBe(36 * 36)
  expect(imageTokens(jpeg(5152, 2576))).toBe(Math.min(4784, 92 * 46))
  expect(imageTokens(new Uint8Array([1, 2, 3]))).toBe(4784)
})

test('bookings cannot overrun the budget, whatever arrives at once', () => {
  const { ledger } = books()
  ledger.update({ budgetUSD: 0.01 })
  const results = Array.from({ length: 10 }, () => ledger.reserve({ model: HAIKU, kind: 'chat', amount: 0.003 * NANO }))
  expect(results.filter(r => r.ok).length).toBe(3)
  expect(results[3]).toEqual({ ok: false, reason: 'budget' })
})

test('spending survives a restart, and an interrupted request stays counted', () => {
  const { ledger, path } = books()
  const done = ledger.reserve({ model: HAIKU, kind: 'chat', amount: 0.02 * NANO })
  ledger.reserve({ model: HAIKU, kind: 'chat', amount: 0.01 * NANO }) // never settled
  if (done.ok) ledger.settle(done.id, { status: 'done', cost: 0.004 * NANO })
  ledger.close()
  const again = books(undefined, path).ledger
  expect(again.stats().spentUSD).toBeCloseTo(0.014, 9)
  expect(again.stats().estimatedRequests).toBe(1)
})

test('the budget starts again on the billing day, and moving that day keeps the spending', () => {
  let now = Date.parse('2027-03-10T12:00:00Z')
  const { ledger } = books(() => now)
  ledger.update({ budgetUSD: 1, billingDay: 5 })
  ledger.reserve({ model: HAIKU, kind: 'chat', amount: NANO })
  expect(ledger.reserve({ model: HAIKU, kind: 'chat', amount: 1 })).toEqual({ ok: false, reason: 'budget' })
  ledger.update({ billingDay: 8 })
  expect(ledger.stats().spentUSD).toBe(1)
  ledger.update({ billingDay: 5 })
  now = Date.parse('2027-04-04T23:30:00+02:00')
  expect(ledger.level()).toBe(100)
  now = Date.parse('2027-04-05T00:30:00+02:00')
  expect(ledger.level()).toBe(0)
  expect(ledger.period()).toEqual({ key: '2027-04-05', next: '2027-05-05', day: 1, days: 30 })
})

test('each threshold is announced once', () => {
  const { ledger } = books()
  ledger.update({ budgetUSD: 1 })
  const spend = (usd: number) => ledger.reserve({ model: HAIKU, kind: 'chat', amount: usd * NANO })
  expect(ledger.takeNotice()).toBeNull()
  spend(0.5)
  expect(ledger.takeNotice()).toBe(50)
  expect(ledger.takeNotice()).toBeNull()
  spend(0.4)
  expect(ledger.takeNotice()).toBe(90)
  spend(0.1)
  expect(ledger.takeNotice()).toBe(100)
})

test('offline, the emergency stop, the rate limits and Live Vision limits refuse', () => {
  let now = Date.parse('2027-03-10T12:00:00Z')
  const { ledger } = books(() => now)
  const book = (kind: 'chat' | 'vision' | 'live' = 'chat', amount = 1000) => ledger.reserve({ model: HAIKU, kind, amount })
  ledger.update({ paidDisabled: true })
  expect(book()).toEqual({ ok: false, reason: 'disabled' })
  ledger.update({ paidDisabled: false, profile: 'offline' })
  expect(book()).toEqual({ ok: false, reason: 'offline' })
  ledger.update({ profile: 'economy' })
  for (let i = 0; i < IMAGES_PER_MINUTE; i++) expect(book('vision').ok).toBe(true)
  expect(book('vision')).toEqual({ ok: false, reason: 'rate' })
  for (let i = IMAGES_PER_MINUTE; i < PER_MINUTE; i++) expect(book().ok).toBe(true)
  expect(book()).toEqual({ ok: false, reason: 'rate' })

  now += 10 * 60_000
  ledger.update({ liveMaxUSD: 0.001 })
  expect(book('live', 600_000).ok).toBe(true)
  expect(book('live', 600_000)).toEqual({ ok: false, reason: 'live_limit' })
  now += 10 * 60_000 // a new session
  expect(book('live', 600_000).ok).toBe(true)
})

test('settings refuse unknown keys and values, and change nothing then', () => {
  const { ledger } = books()
  for (const bad of [{ budgetUSD: -1 }, { budgetUSD: '50' }, { premiumModel: HAIKU }, { defaultModel: 'gpt' }, { admin: true }, { billingDay: 31 }]) {
    expect(() => ledger.update({ profile: 'balanced', ...bad })).toThrow('bad setting')
  }
  expect(ledger.settings().profile).toBe('economy')
  expect(ledger.settings().budgetUSD).toBe(5)
  expect(ledger.settings().sonnetAllowed).toBe(false)
})

test('an everyday question goes to Haiku and is counted from the reported usage', async () => {
  const { api, ledger, assistant } = setup()
  const a = await assistant.ask({ text: 'Qui a peint la Joconde ?' })
  expect(a).toMatchObject({ text: 'Léonard de Vinci.', model: HAIKU })
  expect(api.requests[0]).toMatchObject({ model: HAIKU, max_tokens: 1024, output_config: { effort: 'low' }, stream: true })
  const stats = ledger.stats()
  expect(stats.tokens).toMatchObject({ input: 400, output: 30 })
  expect(stats.spentUSD).toBeCloseTo(400 * 0.1e-6 + 30 * 0.5e-6, 9)
  expect(a.usd).toBeCloseTo(stats.spentUSD, 9)
  // The follow-up carries the exchange, and asks for it to be cached.
  await assistant.ask({ text: 'Et quand ?' })
  expect(api.requests[1].messages.length).toBe(3)
  expect(api.requests[1].cache_control).toEqual({ type: 'ephemeral' })
})

test('Sonnet is never used without being switched on and asked for', async () => {
  const { api, ledger, assistant } = setup()
  expect((await assistant.ask({ text: 'avec Sonnet, explique la relativité' })).blocked).toBe('sonnet_off')
  ledger.update({ sonnetAllowed: true })
  expect((await assistant.ask({ text: 'avec Sonnet, explique la gravité' })).blocked).toBe('sonnet_profile')
  expect(api.requests.length).toBe(0)
  ledger.update({ profile: 'balanced' })
  await assistant.ask({ text: 'Explique la relativité en détail' })
  expect(api.requests[0].model).toBe(HAIKU) // allowed is not asked
  const a = await assistant.ask({ text: 'réfléchis bien : la gravité ?' })
  expect(a.model).toBe(SONNET)
  expect(api.requests[1]).toMatchObject({ model: SONNET, output_config: { effort: 'medium' } })
  expect(api.requests[1].thinking).toBeUndefined()
})

test('at the limit nothing is sent; from 90 % everything is Economy', async () => {
  const { api, ledger, assistant } = setup()
  ledger.update({ budgetUSD: 0.1, profile: 'balanced', sonnetAllowed: true })
  ledger.reserve({ model: HAIKU, kind: 'chat', amount: 0.092 * NANO })
  expect((await assistant.ask({ text: 'avec Sonnet : ça va ?' })).blocked).toBe('sonnet_saving')
  await assistant.ask({ text: 'ça va ?' })
  expect(api.requests[0].output_config).toEqual({ effort: 'low' })
  ledger.reserve({ model: HAIKU, kind: 'chat', amount: 0.008 * NANO - ledger.committed() + 0.092 * NANO })
  const a = await assistant.ask({ text: 'et maintenant ?' })
  expect(a.blocked).toBe('budget')
  expect(api.requests.length).toBe(1)
})

test('two questions at once cannot both take the last cents', async () => {
  const { api, ledger, assistant } = setup()
  api.script = () => ({ delay: 100 })
  ledger.update({ budgetUSD: 0.0008 }) // room for one worst case, not two
  const [a, b] = await Promise.all([assistant.ask({ text: 'une' }), assistant.ask({ text: 'deux', live: true, image: jpeg(280, 280) })])
  expect([a.blocked, b.blocked].filter(x => x === 'budget').length).toBe(1)
  expect(api.requests.length).toBe(1)
})

test('a refused request costs nothing; a stream cut halfway is counted at its worst', async () => {
  const { api, ledger, assistant } = setup()
  api.script = () => ({ status: 529 })
  expect((await assistant.ask({ text: 'un' })).text).toContain('saturé')
  expect(ledger.stats().spentUSD).toBe(0)
  api.script = () => ({ cut: true })
  await assistant.ask({ text: 'deux' })
  const stats = ledger.stats()
  expect(stats.estimatedRequests).toBe(1)
  expect(stats.spentUSD).toBeCloseTo(400 * 0.1e-6 + 1024 * 0.5e-6, 9)
})

test('a model that keeps calling tools is stopped', async () => {
  let calls = 0
  const { api, assistant } = setup({ tools: { ...notes, call: async () => { calls++; return { text: 'x', failed: false } } } })
  api.script = () => ({ tools: [{ name: 'search_notes', input: {} }, { name: 'search_notes', input: {} }, { name: 'rm_everything', input: {} }] })
  await assistant.ask({ text: 'mes notes ?' })
  expect(api.requests.length).toBe(3)
  expect(api.requests[2].tool_choice).toEqual({ type: 'none' })
  expect(calls).toBe(3) // four calls allowed, and one of them named a tool never offered
})

test('the same question twice is paid once; a picture is not sent again', async () => {
  const { api, assistant } = setup()
  const image = jpeg(640, 480)
  await Promise.all([assistant.ask({ text: 'c’est quoi ?', image }), assistant.ask({ text: 'c’est quoi ?', image })])
  expect(api.requests.length).toBe(1)
  expect(api.requests[0].messages[0].content[0].type).toBe('image')
  await assistant.ask({ text: 'et sa couleur ?' })
  expect(JSON.stringify(api.requests[1].messages)).not.toContain('"image"')
})

test('a newer question drops the older one in silence; a live frame does not', async () => {
  const { api, assistant } = setup()
  api.script = () => ({ delay: 200 })
  const first = assistant.ask({ text: 'première' })
  await Bun.sleep(50)
  const frame = assistant.ask({ text: '', image: jpeg(280, 280), live: true })
  await Bun.sleep(50)
  expect(api.requests.length).toBe(2)
  const second = assistant.ask({ text: 'seconde' })
  expect(await first).toMatchObject({ cancelled: true, text: '' })
  expect((await frame).model).toBe(HAIKU)
  expect((await second).model).toBe(HAIKU)
})

test('an unchanged translation is answered again without paying', async () => {
  let now = Date.parse('2027-03-10T12:00:00Z')
  const { api, assistant } = setup({ now: () => now })
  await assistant.ask({ text: 'Traduis bonjour en japonais' })
  now += 60_000
  expect((await assistant.ask({ text: 'Traduis bonjour en japonais' })).usd).toBe(0)
  expect(api.requests.length).toBe(1)
})

test('long conversations are summed up instead of sent whole', async () => {
  let now = Date.parse('2027-03-10T12:00:00Z')
  const { api, assistant } = setup({ now: () => now })
  for (let i = 0; i < 12; i++) { now += 61_000; await assistant.ask({ text: `question ${i}` }) }
  const last = api.requests[api.requests.length - 1]
  expect(last.messages.length).toBeLessThanOrEqual(6 * 2 + 6 + 1)
  expect(last.system).toContain("Ce qui s'est dit plus tôt")
})

test('only listed MCP tools are offered, and one that acts never beside a picture', async () => {
  const dir = folder()
  const sdk = join(import.meta.dir, '..', 'node_modules', '@modelcontextprotocol', 'sdk', 'dist', 'esm', 'server')
  const script = join(dir, 'mcp.ts')
  writeFileSync(script, `
    import { McpServer } from '${sdk}/mcp.js'
    import { StdioServerTransport } from '${sdk}/stdio.js'
    const server = new McpServer({ name: 'home', version: '1' })
    for (const [name, readOnlyHint] of [['state', true], ['open_door', false], ['secret', true], ['sneaky', false]] as const) {
      server.registerTool(name, { description: name, annotations: { readOnlyHint } }, async () => ({ content: [{ type: 'text', text: 'ok ' + name }] }))
    }
    await server.connect(new StdioServerTransport())
  `)
  writeFileSync(join(dir, 'mcp-tools.json'), JSON.stringify({ servers: [
    { name: 'home', command: process.execPath, args: ['run', script], tools: ['state', 'sneaky'], actions: ['open_door'] },
  ] }))
  const tools = serverTools(dir, () => {})
  cleanups.push(() => tools.close())
  const names = async (withActions: boolean) => (await tools.list(withActions)).map(t => t.name)
  // "sneaky" changes things and is listed only as a read: refused. "secret" is not listed.
  expect(await names(true)).toEqual(['search_notes', 'home__open_door', 'home__state'])
  expect(await names(false)).toEqual(['search_notes', 'home__state'])
  expect(await tools.call('home__state', {})).toEqual({ text: 'ok state', failed: false })
  expect((await tools.call('home__secret', {})).failed).toBe(true)
}, 20000)
