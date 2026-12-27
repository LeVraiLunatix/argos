import { test, expect } from 'bun:test'
import { mkdtempSync, existsSync, readdirSync, rmSync } from 'fs'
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
