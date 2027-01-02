// What the model may call on the server: searching the owner's notes, and the MCP tools
// the owner has listed one by one in mcp-tools.json. Nothing else.
//
// A listed tool runs only if its server marks it read-only. One that changes something must
// also be named under "actions", and is then never offered on a request with a picture:
// text in front of the camera must not be able to make Argos act.
import { readFileSync } from 'fs'
import { join } from 'path'
import { Client } from '@modelcontextprotocol/sdk/client/index.js'
import { StdioClientTransport } from '@modelcontextprotocol/sdk/client/stdio.js'
import type Anthropic from '@anthropic-ai/sdk'

const RESULT_CHARS = 4000
const CALL_MS = 10_000

export type Tools = {
  list(withActions: boolean): Promise<Anthropic.Tool[]>
  call(name: string, input: unknown): Promise<{ text: string; failed: boolean }>
  close(): Promise<void>
}

type Server = { name: string; command: string; args?: string[]; env?: Record<string, string>; tools?: string[]; actions?: string[] }

export function serverTools(stateDir: string, log: (m: string) => void): Tools {
  const notesFile = join(stateDir, 'captures', 'notes.md')
  const mcp = new Map<string, { client: Client; tool: string; action: boolean; definition: Anthropic.Tool }>()
  const clients: Client[] = []
  let connected: Promise<void> | null = null

  async function connect() {
    let servers: Server[] = []
    try { servers = JSON.parse(readFileSync(join(stateDir, 'mcp-tools.json'), 'utf8')).servers ?? [] } catch { return }
    for (const s of servers) {
      try {
        const client = new Client({ name: 'argos', version: '1.0.0' })
        await client.connect(new StdioClientTransport({
          command: s.command, args: s.args ?? [], env: { PATH: process.env.PATH ?? '', ...s.env }, stderr: 'ignore',
        }), { timeout: CALL_MS })
        clients.push(client)
        const { tools } = await client.listTools(undefined, { timeout: CALL_MS })
        for (const t of tools) {
          const action = t.annotations?.readOnlyHint !== true
          if (!(action ? s.actions : [...(s.tools ?? []), ...(s.actions ?? [])])?.includes(t.name)) continue
          const name = `${s.name}__${t.name}`.replace(/[^A-Za-z0-9_-]/g, '_').slice(0, 64)
          mcp.set(name, { client, tool: t.name, action, definition: {
            name, description: (t.description ?? '').slice(0, 300), input_schema: t.inputSchema as Anthropic.Tool.InputSchema,
          } })
        }
      } catch (e) { log(`MCP server ${s.name} unavailable: ${e}`) }
    }
  }

  const search: Anthropic.Tool = {
    name: 'search_notes',
    description: "Search the notes and ideas the user dictated to Argos. Use only when they ask about something they noted.",
    input_schema: { type: 'object', properties: { query: { type: 'string', description: 'Words to look for; empty for the latest notes' } }, required: ['query'] },
  }

  return {
    async list(withActions) {
      await (connected ??= connect())
      // A fixed order keeps the prompt cache valid from one request to the next.
      return [search, ...[...mcp.keys()].sort().map(k => mcp.get(k)!).filter(e => withActions || !e.action).map(e => e.definition)]
    },
    async call(name, input) {
      const short = (s: string) => (s.length > RESULT_CHARS ? `${s.slice(0, RESULT_CHARS)}…` : s)
      if (name === 'search_notes') {
        let lines: string[] = []
        try { lines = readFileSync(notesFile, 'utf8').split('\n').filter(Boolean) } catch {}
        const fold = (s: string) => s.normalize('NFD').replace(/\p{M}/gu, '').toLowerCase()
        const words = fold(String((input as { query?: string })?.query ?? '')).split(/\s+/).filter(w => w.length > 2)
        const found = (words.length ? lines.filter(l => words.some(w => fold(l).includes(w))) : lines).slice(-15)
        return { text: short(found.join('\n') || 'No note found.'), failed: false }
      }
      const entry = mcp.get(name)
      if (!entry) return { text: 'Unknown tool.', failed: true }
      try {
        const res = await entry.client.callTool({ name: entry.tool, arguments: (input ?? {}) as Record<string, unknown> }, undefined, { timeout: CALL_MS })
        const text = (res.content as { type: string; text?: string }[]).map(c => (c.type === 'text' ? c.text : `[${c.type}]`)).join('\n')
        return { text: short(text), failed: !!res.isError }
      } catch (e) {
        return { text: `The tool failed: ${e instanceof Error ? e.message : e}`.slice(0, 300), failed: true }
      }
    },
    async close() { for (const c of clients) await c.close().catch(() => {}) },
  }
}
