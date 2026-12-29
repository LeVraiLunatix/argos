import { test, expect } from 'bun:test'
import { mkdtempSync, existsSync, readdirSync, rmSync, readFileSync, writeFileSync, mkdirSync } from 'fs'
import { tmpdir } from 'os'
import { join } from 'path'

test('a forged `source` cannot write outside the inbox', async () => {
  const home = mkdtempSync(join(tmpdir(), 'argos-'))
  const port = 20000 + Math.floor(Math.random() * 20000)
  const token = 'test-token-0123456789'
  const server = Bun.spawn(['bun', 'run', join(import.meta.dir, 'server.ts')], {
    env: {
      ...process.env,
      HOME: home,
      VISIONCLAUDE_HOST: '127.0.0.1',
      VISIONCLAUDE_PORT: String(port),
      VISIONCLAUDE_TOKEN: token,
      VISIONCLAUDE_NO_BROWSER: '1',
    },
    stdin: 'pipe', // the MCP transport: keep it open
    stdout: 'ignore',
    stderr: 'ignore',
  })
  try {
    const base = `http://127.0.0.1:${port}`
    for (let i = 0; i < 100 && !(await fetch(`${base}/health`).catch(() => null)); i++) await Bun.sleep(50)

    const form = new FormData()
    form.set('source', '../../../../../../pwned')
    form.set('image', new File(['x'], 'a.json'))
    const res = await fetch(`${base}/upload`, { method: 'POST', headers: { authorization: `Bearer ${token}` }, body: form })

    expect(res.status).toBe(204)
    const files = readdirSync(join(home, '.claude/channels/visionclaude/inbox'))
    expect(files).toHaveLength(1)
    expect(files[0]).toEndWith('-iphone.json')
    expect(existsSync(join(home, 'pwned.json'))).toBe(false)
  } finally {
    server.kill()
    rmSync(home, { recursive: true, force: true })
  }
}, 15000)

async function start(extra: Record<string, string> = {}) {
  const home = mkdtempSync(join(tmpdir(), 'argos-'))
  const port = 20000 + Math.floor(Math.random() * 20000)
  const token = 'test-token-0123456789'
  const server = Bun.spawn(['bun', 'run', join(import.meta.dir, 'server.ts')], {
    env: {
      ...process.env, HOME: home, VISIONCLAUDE_HOST: '127.0.0.1', VISIONCLAUDE_PORT: String(port),
      VISIONCLAUDE_TOKEN: token, VISIONCLAUDE_NO_BROWSER: '1', ...extra,
    },
    stdin: 'pipe', stdout: 'ignore', stderr: 'ignore',
  })
  const base = `http://127.0.0.1:${port}`
  for (let i = 0; i < 100 && !(await fetch(`${base}/health`).catch(() => null)); i++) await Bun.sleep(50)
  const state = join(home, '.claude/channels/visionclaude')
  mkdirSync(state, { recursive: true })
  return {
    base, state, auth: { authorization: `Bearer ${token}` },
    stop: () => { server.kill(); rmSync(home, { recursive: true, force: true }) },
  }
}

test('captures are kept once, and only under a safe name', async () => {
  const s = await start()
  try {
    const send = (id: string) => {
      const form = new FormData()
      form.set('id', id)
      form.set('kind', 'note')
      form.set('text', 'acheter du pain')
      form.set('date', '2026-12-29T10:00:00Z')
      form.set('image', new File(['jpeg'], 'p.jpg'))
      return fetch(`${s.base}/capture`, { method: 'POST', headers: s.auth, body: form })
    }
    const id = '0f8fad5b-d9cb-469f-a165-70867728950e'
    expect((await send(id)).status).toBe(200)
    expect((await send(id.toUpperCase())).status).toBe(200)
    expect((await send('../../../../../../../../pwned-pwned-pwned')).status).toBe(400)
    const notes = readFileSync(join(s.state, 'captures/notes.md'), 'utf8')
    expect(notes.split('acheter du pain')).toHaveLength(2)
    expect(existsSync(join(s.state, `captures/${id}.jpg`))).toBe(true)
    expect((await fetch(`${s.base}/capture`, { method: 'POST', body: new FormData() })).status).toBe(401)
  } finally { s.stop() }
}, 15000)

test('the model and app settings need the token and may be absent', async () => {
  const s = await start()
  try {
    expect((await fetch(`${s.base}/model`)).status).toBe(401)
    expect((await fetch(`${s.base}/model`, { headers: s.auth })).status).toBe(404)
    expect(await (await fetch(`${s.base}/app-config`, { headers: s.auth })).json()).toEqual({ tasks: false })
    writeFileSync(join(s.state, 'glasses.usdz'), 'model')
    writeFileSync(join(s.state, 'app.json'), '{"sonaURL":"https://sona.example"}')
    expect(await (await fetch(`${s.base}/model`, { headers: s.auth })).text()).toBe('model')
    expect(await (await fetch(`${s.base}/app-config`, { headers: s.auth })).json()).toEqual({ sonaURL: 'https://sona.example', tasks: false })
  } finally { s.stop() }
}, 15000)

test('a background task fires the routine with its token, or says it is not set up', async () => {
  let seen: { path: string; auth: string | null; body: unknown } | null = null
  const fake = Bun.serve({
    port: 0, hostname: '127.0.0.1',
    async fetch(req) {
      seen = { path: new URL(req.url).pathname, auth: req.headers.get('authorization'), body: await req.json() }
      return Response.json({ claude_code_session_url: 'https://claude.ai/code/session_1' })
    },
  })
  const s = await start({ ARGOS_ROUTINE_URL: `http://127.0.0.1:${fake.port}` })
  try {
    const run = () => fetch(`${s.base}/task`, { method: 'POST', headers: s.auth, body: JSON.stringify({ text: 'compare trois forfaits' }) })
    expect((await run()).status).toBe(501)
    writeFileSync(join(s.state, 'routine.json'), '{"id":"trig_abc123","token":"secret"}')
    const res = await run()
    expect(await res.json()).toEqual({ ok: true, url: 'https://claude.ai/code/session_1' })
    expect(seen!).toEqual({ path: '/trig_abc123/fire', auth: 'Bearer secret', body: { text: 'compare trois forfaits' } })
  } finally { s.stop(); fake.stop() }
}, 15000)
