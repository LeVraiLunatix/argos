// End to end, without Claude: a real MCP client plays the Claude Code session, a real
// WebSocket plays the phone, and the server in between is the one that ships.
import { test, expect } from 'bun:test'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'
import { existsSync, mkdtempSync, mkdirSync, readdirSync, readFileSync, rmSync, statSync, utimesSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { z } from 'zod'
import { fakeApi, jpeg } from './ai/fake-api'

const token = 'test-token-0123456789'
const ChannelNotice = z.object({
  method: z.literal('notifications/claude/channel'),
  params: z.object({ content: z.string(), meta: z.record(z.string(), z.string()) }),
})

async function session(extra: Record<string, string> = {}) {
  const home = mkdtempSync(join(tmpdir(), 'argos-'))
  const port = 20000 + Math.floor(Math.random() * 20000)
  const claude = new Client({ name: 'fake-claude', version: '1.0.0' })
  const heard: z.infer<typeof ChannelNotice>['params'][] = []
  claude.setNotificationHandler(ChannelNotice, n => { heard.push(n.params) })
  await claude.connect(new StdioClientTransport({
    command: process.execPath,
    args: ['run', join(import.meta.dir, 'server.ts')],
    env: {
      PATH: process.env.PATH ?? '', HOME: home, VISIONCLAUDE_HOST: '127.0.0.1',
      VISIONCLAUDE_PORT: String(port), VISIONCLAUDE_TOKEN: token, VISIONCLAUDE_NO_BROWSER: '1', ...extra,
    },
    stderr: 'ignore',
  }))
  const base = `http://127.0.0.1:${port}`
  for (let i = 0; i < 100 && !(await fetch(`${base}/health`).catch(() => null)); i++) await Bun.sleep(50)
  return {
    base, port, claude, heard, home, outbox: join(home, '.claude/channels/visionclaude/outbox'),
    stop: async () => { await claude.close(); rmSync(home, { recursive: true, force: true }) },
  }
}

/** Names and types, without the values. */
function shape(v: unknown): unknown {
  if (Array.isArray(v)) return v.length ? [shape(v[0])] : []
  if (v && typeof v === 'object') return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, shape(x)]))
  return typeof v
}

/** The phone: connects with the token and collects what the server sends. */
async function phone(port: number) {
  const inbox: any[] = []
  const ws = new WebSocket(`ws://127.0.0.1:${port}/ws`, { headers: { authorization: `Bearer ${token}` } } as any)
  ws.onmessage = e => inbox.push(JSON.parse(String(e.data)))
  await new Promise((ok, no) => { ws.onopen = ok; ws.onerror = no })
  return { ws, inbox }
}

async function until(done: () => boolean, ms = 5000) {
  for (const end = Date.now() + ms; !done(); await Bun.sleep(20)) {
    if (Date.now() > end) throw new Error('timed out')
  }
}

test('a question reaches the session and its reply reaches the phone', async () => {
  const s = await session()
  const p = await phone(s.port)
  try {
    p.ws.send(JSON.stringify({ id: 'q1', text: 'quelle heure est-il', source: 'rayban' }))
    await until(() => s.heard.length === 1)
    expect(s.heard[0].content).toBe('quelle heure est-il')
    expect(s.heard[0].meta.source).toBe('rayban')

    await s.claude.callTool({ name: 'reply', arguments: { text: 'Il est midi.' } })
    await until(() => p.inbox.some(m => m.type === 'reply'))
    expect(p.inbox.find(m => m.type === 'reply').text).toBe('Il est midi.')
  } finally { p.ws.close(); await s.stop() }
}, 20000)

test('a speech service that hangs does not hang the reply, and old audio is removed', async () => {
  let slow = true
  const voice = Bun.serve({
    port: 0, hostname: '127.0.0.1',
    async fetch() {
      if (slow) await Bun.sleep(5000)
      return new Response('mp3')
    },
  })
  const s = await session({
    ELEVENLABS_API_KEY: 'test-key', ARGOS_TTS_TIMEOUT_MS: '300',
    ARGOS_ELEVENLABS_URL: `http://127.0.0.1:${voice.port}`,
  })
  const p = await phone(s.port)
  try {
    const started = Date.now()
    await s.claude.callTool({ name: 'reply', arguments: { text: 'Sans voix.' } })
    await until(() => p.inbox.some(m => m.type === 'reply'))
    expect(Date.now() - started).toBeLessThan(3000)
    expect(p.inbox.find(m => m.type === 'reply').audio_url).toBeUndefined()

    mkdirSync(s.outbox, { recursive: true })
    for (const name of ['tts-1.mp3', 'Argos-perso.ipa']) {
      writeFileSync(join(s.outbox, name), 'x')
      utimesSync(join(s.outbox, name), new Date(0), new Date(0))
    }
    slow = false
    await s.claude.callTool({ name: 'reply', arguments: { text: 'Avec voix.' } })
    await until(() => p.inbox.filter(m => m.type === 'reply').length === 2)
    const files = readdirSync(s.outbox)
    expect(files).not.toContain('tts-1.mp3')
    expect(files).toContain('Argos-perso.ipa')
    const url = p.inbox.filter(m => m.type === 'reply')[1].audio_url as string
    expect((await fetch(s.base + url, { headers: { authorization: `Bearer ${token}` } })).status).toBe(200)
    expect((await fetch(`${s.base}${url}?token=wrong`)).status).toBe(401)
  } finally { p.ws.close(); voice.stop(true); await s.stop() }
}, 20000)

test('a wrong token is refused, and a forged speech key cannot add settings', async () => {
  const s = await session()
  try {
    const auth = { authorization: `Bearer ${token}` }
    const post = (path: string, body: string, headers = auth) => fetch(s.base + path, { method: 'POST', headers, body })
    expect((await post('/message', '{"text":"x"}', { authorization: 'Bearer nope' })).status).toBe(401)
    expect((await post('/message', 'not json')).status).toBe(400)
    expect((await post('/config/tts', JSON.stringify({ key: 'abc\nVISIONCLAUDE_TOKEN=stolen' }))).status).toBe(400)
    expect((await post('/config/tts', JSON.stringify({ key: 'sk_valid-key_123' }))).status).toBe(200)
  } finally { await s.stop() }
}, 20000)

test('with an API key, questions are answered within the budget and the session is left alone', async () => {
  const api = fakeApi()
  const s = await session({ ARGOS_ANTHROPIC_API_KEY: 'sk-ant-test-0000000000', ARGOS_ANTHROPIC_URL: api.url })
  const p = await phone(s.port)
  const auth = { authorization: `Bearer ${token}` }
  const usage = async () => (await fetch(`${s.base}/ai/usage`, { headers: auth })).json() as Promise<any>
  const post = (path: string, body: object, headers = auth) => fetch(s.base + path, { method: 'POST', headers, body: JSON.stringify(body) })
  try {
    p.ws.send(JSON.stringify({ id: 'q1', text: 'qui a peint la Joconde', source: 'rayban', image: Buffer.from(jpeg(640, 480)).toString('base64') }))
    await until(() => p.inbox.some(m => m.type === 'reply'))
    expect(p.inbox.find(m => m.type === 'reply')).toMatchObject({ text: 'Léonard de Vinci.', model: 'claude-haiku-5-5' })
    expect(s.heard.length).toBe(0)
    // The picture went to the API from memory: none was written to disk.
    expect(existsSync(join(s.home, '.claude/channels/visionclaude/inbox'))).toBe(false)

    p.ws.send(JSON.stringify({ id: 'q2', text: 'Claude Code, range mes notes', source: 'iphone' }))
    await until(() => s.heard.length === 1)
    expect(s.heard[0].content).toBe('range mes notes')

    await post('/ai/local', { count: 3 })
    const report = await usage()
    expect(report.configured).toBe(true)
    expect(report.stats).toMatchObject({ requests: 1, local: 3, agent: 1 })
    expect(report.stats.spentUSD).toBeGreaterThan(0)
    expect(report.stats.kinds[0].kind).toBe('vision')
    expect(report.premiumRequestMaxUSD).toBeGreaterThan(0.04)
    expect(JSON.stringify(report)).not.toContain('sk-ant')
    // The app's tests decode a sample of this report: it must keep the same shape.
    const sample = join(import.meta.dir, '../ios/Tests/usage.json')
    if (process.env.UPDATE_SAMPLE) writeFileSync(sample, JSON.stringify(report, null, 1) + '\n')
    expect(shape(report)).toEqual(shape(JSON.parse(readFileSync(sample, 'utf8'))))

    // The emergency stop: nothing leaves for the API any more, and the phone is told why.
    expect((await post('/ai/settings', { paidDisabled: true })).status).toBe(200)
    p.ws.send(JSON.stringify({ id: 'q3', text: 'et sa date ?', source: 'iphone' }))
    await until(() => p.inbox.some(m => m.id === 'q3'))
    expect(p.inbox.find(m => m.id === 'q3').blocked).toBe('disabled')
    expect(api.requests.length).toBe(1)

    expect((await post('/ai/settings', { budgetUSD: 9999 })).status).toBe(400)
    expect((await post('/ai/settings', { paidDisabled: false }, { authorization: 'Bearer nope' })).status).toBe(401)
    expect((await fetch(`${s.base}/ai/usage`)).status).toBe(401)
    expect((await post('/ai/key', { key: 'sk-ant-abc\nVISIONCLAUDE_TOKEN=stolen' })).status).toBe(400)

    // A budget nearly used up: the request is refused, and the phone is told once which threshold passed.
    const spent = (await usage()).stats.spentUSD
    await post('/ai/settings', { paidDisabled: false, budgetUSD: spent * 1.25 })
    p.ws.send(JSON.stringify({ id: 'q4', text: 'merci', source: 'iphone' }))
    await until(() => p.inbox.some(m => m.type === 'budget'))
    expect(p.inbox.find(m => m.id === 'q4').blocked).toBe('budget')
    expect(p.inbox.find(m => m.type === 'budget')).toMatchObject({ level: 75 })
    expect(api.requests.length).toBe(1)
  } finally { p.ws.close(); api.stop(); await s.stop() }
}, 20000)

test('the key sent from the app is stored privately, used at once, and never returned', async () => {
  const api = fakeApi()
  const s = await session({ ARGOS_ANTHROPIC_URL: api.url })
  const p = await phone(s.port)
  const auth = { authorization: `Bearer ${token}` }
  try {
    const saved = await fetch(`${s.base}/ai/key`, { method: 'POST', headers: auth, body: JSON.stringify({ key: 'sk-ant-api03-abcdefghij' }) })
    const text = await saved.text()
    expect(JSON.parse(text).configured).toBe(true)
    expect(text).not.toContain('abcdefghij')
    const env = join(s.home, '.claude/channels/visionclaude/.env')
    expect(statSync(env).mode & 0o777).toBe(0o600)
    p.ws.send(JSON.stringify({ id: 'k1', text: 'bonjour', source: 'iphone' }))
    await until(() => p.inbox.some(m => m.type === 'reply'))
    expect(api.requests.length).toBe(1)
  } finally { p.ws.close(); api.stop(); await s.stop() }
}, 20000)
