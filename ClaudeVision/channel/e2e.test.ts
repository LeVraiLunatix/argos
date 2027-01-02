// End to end, without Claude: a real MCP client plays the Claude Code session, a real
// WebSocket plays the phone, and the server in between is the one that ships.
import { test, expect } from 'bun:test'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'
import { mkdtempSync, mkdirSync, readdirSync, rmSync, utimesSync, writeFileSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'
import { z } from 'zod'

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
    base, port, claude, heard, outbox: join(home, '.claude/channels/visionclaude/outbox'),
    stop: async () => { await claude.close(); rmSync(home, { recursive: true, force: true }) },
  }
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
