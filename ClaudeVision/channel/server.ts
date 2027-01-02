#!/usr/bin/env bun
/**
 * VisionClaude Channel for Claude Code.
 *
 * Bridges an iOS app (camera + voice + Meta Ray-Ban glasses) into a running
 * Claude Code session via the MCP channel contract. Messages from the phone
 * arrive over WebSocket/HTTP and are pushed as channel notifications. Claude
 * replies via the reply tool, which forwards back to the iOS app.
 *
 * Supports:
 *  - Text messages (voice transcriptions)
 *  - Image uploads (camera frames, glasses frames)
 *  - Voice + image combo (describe what I see)
 *  - File attachments
 *  - ElevenLabs TTS for voice responses
 *
 * With an Anthropic API key (ARGOS_ANTHROPIC_API_KEY), everyday questions are answered
 * straight from the Messages API within a monthly budget (see ai/). Without one, and for
 * anything starting with "Claude Code", they go to the session as described above.
 */

import { Server } from '@modelcontextprotocol/sdk/server/index.js'
import { StdioServerTransport } from '@modelcontextprotocol/sdk/server/stdio.js'
import {
  ListToolsRequestSchema,
  CallToolRequestSchema,
} from '@modelcontextprotocol/sdk/types.js'
import { readFileSync, writeFileSync, appendFileSync, mkdirSync, statSync, copyFileSync, existsSync, readdirSync, unlinkSync } from 'fs'
import { homedir, networkInterfaces } from 'os'
import { join, extname, basename } from 'path'
import type { ServerWebSocket } from 'bun'
import { createHash, timingSafeEqual } from 'crypto'
import QRCode from 'qrcode'
import { NANO, loadPricing, worstCase } from './ai/pricing'
import { Ledger } from './ai/ledger'
import { Assistant } from './ai/assistant'
import { serverTools } from './ai/tools'

// ── Config ──────────────────────────────────────────────────────────────────
const PORT = Number(process.env.VISIONCLAUDE_PORT ?? 18790)
// Address to listen on. Default: all interfaces (LAN). On an always-on server,
// set it to the machine's Tailscale IP so only your tailnet can reach it.
const BIND_HOST = process.env.VISIONCLAUDE_HOST || '0.0.0.0'
const STATE_DIR = join(homedir(), '.claude', 'channels', 'visionclaude')
const INBOX_DIR = join(STATE_DIR, 'inbox')    // images from phone
const OUTBOX_DIR = join(STATE_DIR, 'outbox')  // files from Claude
const ENV_FILE = join(STATE_DIR, '.env')
// Argos app: notes and photos kept from the phone, and the files the owner drops
// next to them (none of these three ever goes into the public repository).
const CAPTURE_DIR = join(STATE_DIR, 'captures')
const APP_FILE = join(STATE_DIR, 'app.json')         // { "sonaURL": "https://…" }
const MODEL_FILE = join(STATE_DIR, 'glasses.usdz')   // 3D model shown by the app
const ROUTINE_FILE = join(STATE_DIR, 'routine.json') // { "id": "trig_…", "token": "…" }
const FIRE_URL = process.env.ARGOS_ROUTINE_URL ?? 'https://api.anthropic.com/v1/claude_code/routines'
const INBOX_DAYS = 7 // glasses and phone images are only needed while answering
// Optional: folder where save_reference keeps labeled photos ("this is the floor lamp").
// The tool only exists when this is set.
const REFERENCE_DIR = process.env.VISIONCLAUDE_REFERENCE_DIR || ''
let lastImagePath = ''
let lastImageAt = 0

// Optional: "save this" / "content idea" captures into a notes folder (e.g. an Obsidian vault).
// save_capture exists when either target is set. Photos go to CAPTURE_PHOTO_DIR.
const CAPTURE_INBOX_DIR = process.env.VISIONCLAUDE_CAPTURE_INBOX_DIR || ''   // one note per capture
const CAPTURE_IDEAS_FILE = process.env.VISIONCLAUDE_CAPTURE_IDEAS_FILE || '' // content ideas, one bullet each
const CAPTURE_PHOTO_DIR = process.env.VISIONCLAUDE_CAPTURE_PHOTO_DIR || CAPTURE_INBOX_DIR
const LOCAL_TZ = process.env.VISIONCLAUDE_TZ || Intl.DateTimeFormat().resolvedOptions().timeZone

// Optional: record each exchange (what was heard, what was said) in a SQLite activity log
// shared with other assistants. Table `interactions` is created if missing.
const ACTIVITY_DB = process.env.VISIONCLAUDE_ACTIVITY_DB || ''
const ACTIVITY_WHERE = process.env.VISIONCLAUDE_ACTIVITY_WHERE || 'Glasses'

// Load .env for ElevenLabs key
try {
  for (const line of readFileSync(ENV_FILE, 'utf8').split('\n')) {
    const m = line.match(/^(\w+)=(.*)$/)
    if (m && process.env[m[1]] === undefined) process.env[m[1]] = m[2]
  }
} catch {}

let ELEVENLABS_KEY = process.env.ELEVENLABS_API_KEY ?? ''
const ELEVENLABS_VOICE = process.env.ELEVENLABS_VOICE_ID ?? 'XB0fDUnXU5powFXDhCwa' // Charlotte
const ELEVENLABS_MODEL = 'eleven_flash_v2_5'
const ELEVENLABS_URL = process.env.ARGOS_ELEVENLABS_URL ?? 'https://api.elevenlabs.io/v1/text-to-speech'
// The text reply waits for its audio, so a speech service that hangs must not hang the reply.
const TTS_TIMEOUT_MS = Number(process.env.ARGOS_TTS_TIMEOUT_MS ?? 8000)
const TTS_KEEP_MS = 3_600_000 // the phone plays a reply at once: an hour is plenty

// A name of our own: ANTHROPIC_API_KEY would also make Claude Code bill the API.
let API_KEY = process.env.ARGOS_ANTHROPIC_API_KEY ?? ''
const API_URL = process.env.ARGOS_ANTHROPIC_URL ?? 'https://api.anthropic.com'

// ── Local time helpers ───────────────────────────────────────────────────
function localParts(d = new Date()) {
  const f = new Intl.DateTimeFormat('en-CA', {
    timeZone: LOCAL_TZ, year: 'numeric', month: '2-digit', day: '2-digit',
    hour: '2-digit', minute: '2-digit', hour12: false,
  })
  const p = Object.fromEntries(f.formatToParts(d).map(x => [x.type, x.value]))
  return { date: `${p.year}-${p.month}-${p.day}`, time: `${p.hour === '24' ? '00' : p.hour}${p.minute}` }
}

// ── Shared activity log ──────────────────────────────────────────────────
import { Database } from 'bun:sqlite'
let activityDb: Database | null = null
function activity(): Database | null {
  if (!ACTIVITY_DB) return null
  if (activityDb) return activityDb
  try {
    activityDb = new Database(ACTIVITY_DB)
    activityDb.exec('PRAGMA busy_timeout = 3000')
    activityDb.exec(`CREATE TABLE IF NOT EXISTS interactions (
      id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, source TEXT NOT NULL, kind TEXT NOT NULL,
      where_ TEXT NOT NULL, heard TEXT, said TEXT, actions TEXT NOT NULL DEFAULT '[]',
      meta TEXT NOT NULL DEFAULT '{}', run_id TEXT UNIQUE)`)
  } catch (e) { log(`activity log unavailable: ${e}`); activityDb = null }
  return activityDb
}
// The last message heard from the glasses, waiting for Claude's reply.
let pendingHeard: { id: string; ts: number; text: string; image: boolean } | null = null
let lastLogged: { row: number; at: number } | null = null
function recordExchange(heard: string, said: string, ts: number, runId: string, meta: Record<string, unknown>) {
  const db = activity(); if (!db) return
  try {
    const res = db.query('INSERT INTO interactions (ts,source,kind,where_,heard,said,actions,meta,run_id) VALUES (?,?,?,?,?,?,?,?,?)')
      .run(ts, 'you', 'voice', ACTIVITY_WHERE, heard, said, '[]', JSON.stringify(meta), runId)
    lastLogged = { row: Number(res.lastInsertRowid), at: Date.now() }
  } catch (e) { log(`activity log write failed: ${e}`) }
}
function recordReply(text: string) {
  const db = activity(); if (!db) return
  if (pendingHeard) {
    const p = pendingHeard; pendingHeard = null
    recordExchange(p.text, text, p.ts / 1000, `glasses-${p.id}`, { via: 'claude', image: p.image })
  } else if (lastLogged && Date.now() - lastLogged.at < 120_000) {
    // A second reply to the same request: add it to that row.
    try { db.query("UPDATE interactions SET said = COALESCE(said,'') || ' ' || ? WHERE id = ?").run(text, lastLogged.row) } catch {}
  }
}

// ── Auth ──────────────────────────────────────────────────────────────────
// Generate a random token on first run, save it, reuse on restarts
function loadOrCreateToken(): string {
  const tokenFile = join(STATE_DIR, '.channel-token')
  try {
    const existing = readFileSync(tokenFile, 'utf8').trim()
    if (existing.length >= 16) return existing
  } catch {}
  // Generate a 32-char hex token
  const token = Array.from(crypto.getRandomValues(new Uint8Array(16)))
    .map(b => b.toString(16).padStart(2, '0'))
    .join('')
  mkdirSync(STATE_DIR, { recursive: true })
  writeFileSync(tokenFile, token, { mode: 0o600 })
  return token
}
const CHANNEL_TOKEN = process.env.VISIONCLAUDE_TOKEN ?? loadOrCreateToken()

/** Compares in constant time: how long a refusal takes says nothing about the token. */
function same(a: string, b: string): boolean {
  const digest = (s: string) => createHash('sha256').update(s).digest()
  return timingSafeEqual(digest(a), digest(b))
}

function checkAuth(req: Request): boolean {
  // Check Authorization header: "Bearer <token>"
  const authHeader = req.headers.get('authorization')
  if (authHeader && same(authHeader, `Bearer ${CHANNEL_TOKEN}`)) return true
  // Check query param: ?token=<token>
  const query = new URL(req.url).searchParams.get('token')
  return query !== null && same(query, CHANNEL_TOKEN)
}

function unauthorized(): Response {
  return Response.json(
    { error: 'unauthorized', hint: 'Set the channel token in iOS app Settings → Channel Token' },
    { status: 401 }
  )
}

// ── Types ───────────────────────────────────────────────────────────────────
type WireOut =
  | { type: 'reply'; id: string; text: string; audio_url?: string; model?: string; usd?: number; blocked?: string; live?: boolean }
  | { type: 'budget'; level: number; spentUSD: number; budgetUSD: number }
  | { type: 'status'; status: string }
  | { type: 'thinking'; text: string }

const clients = new Set<ServerWebSocket<unknown>>()
let seq = 0

// Activity log (last 50 messages)
type ActivityEntry = { ts: string; direction: 'in' | 'out'; source: string; text: string; hasImage?: boolean }
const activityLog: ActivityEntry[] = []
function logActivity(entry: ActivityEntry) {
  activityLog.unshift(entry)
  if (activityLog.length > 50) activityLog.length = 50
}

// `source` ends up in a file name: anything but the two known values would let a token holder write outside the inbox.
const asSource = (s: unknown): 'iphone' | 'rayban' => (s === 'rayban' ? 'rayban' : 'iphone')

function nextId() { return `vc${Date.now()}-${++seq}` }

function broadcast(m: WireOut) {
  const data = JSON.stringify(m)
  for (const ws of clients) if (ws.readyState === 1) ws.send(data)
}

function log(msg: string) {
  process.stderr.write(`[visionclaude] ${msg}\n`)
}

// ── ElevenLabs TTS ──────────────────────────────────────────────────────────
/** Old spoken replies only. Anything else in the outbox (the personal IPA) stays. */
function pruneOutbox() {
  let names: string[] = []
  try { names = readdirSync(OUTBOX_DIR) } catch { return }
  for (const name of names) {
    if (!/^tts-\d+\.mp3$/.test(name)) continue
    const path = join(OUTBOX_DIR, name)
    try { if (Date.now() - statSync(path).mtimeMs > TTS_KEEP_MS) unlinkSync(path) } catch {}
  }
}

async function generateTTS(text: string): Promise<string | undefined> {
  if (!ELEVENLABS_KEY) return undefined
  try {
    const resp = await fetch(
      `${ELEVENLABS_URL}/${ELEVENLABS_VOICE}`,
      {
        method: 'POST',
        signal: AbortSignal.timeout(TTS_TIMEOUT_MS),
        headers: {
          'Content-Type': 'application/json',
          'xi-api-key': ELEVENLABS_KEY,
        },
        body: JSON.stringify({
          text: text.slice(0, 2000),
          model_id: ELEVENLABS_MODEL,
          voice_settings: { stability: 0.5, similarity_boost: 0.75 },
        }),
      }
    )
    if (!resp.ok) {
      log(`TTS error: ${resp.status}`)
      return undefined
    }
    mkdirSync(OUTBOX_DIR, { recursive: true })
    pruneOutbox()
    const buf = Buffer.from(await resp.arrayBuffer())
    const name = `tts-${Date.now()}.mp3`
    writeFileSync(join(OUTBOX_DIR, name), buf)
    return `/files/${name}`
  } catch (e) {
    log(`TTS error: ${e}`)
    return undefined
  }
}

/** Adds or replaces one setting in .env, readable by this user only. */
function setEnv(name: string, value: string) {
  mkdirSync(STATE_DIR, { recursive: true })
  let lines: string[] = []
  try { lines = readFileSync(ENV_FILE, 'utf8').split('\n').filter(l => l && !l.startsWith(`${name}=`)) } catch {}
  writeFileSync(ENV_FILE, [...lines, `${name}=${value}`].join('\n') + '\n', { mode: 0o600 })
}

// ── Direct API answers, within a budget ─────────────────────────────────────
const pricing = () => loadPricing(join(STATE_DIR, 'pricing.json'))
let ledger: Ledger | null = null
let assistant: Assistant | null = null
try {
  mkdirSync(STATE_DIR, { recursive: true })
  ledger = new Ledger(join(STATE_DIR, 'usage.db'), pricing, LOCAL_TZ)
  assistant = new Assistant({
    apiKey: () => API_KEY, baseURL: API_URL, ledger, pricing, tools: serverTools(STATE_DIR, log), tz: LOCAL_TZ, log,
  })
} catch (e) {
  // The session keeps working; only the paid path is off.
  log(`budget ledger unavailable: ${e}`)
}

type Flags = { premium?: boolean; live?: boolean }
type Incoming = { id: string; text: string; source: 'iphone' | 'rayban'; image?: Uint8Array; name?: string } & Flags

/** Sends a question to the API or to the Claude Code session. */
function receive(q: Incoming) {
  const agent = q.text.match(/^\s*(?:claude code|(?:en )?mode agent)\b[\s,:.-]*/i)
  const direct = !!API_KEY && !agent && ledger?.settings().engine === 'api'
  if (direct || q.live) { void answerDirect(q); return }

  let image: { path: string; name: string } | undefined
  if (q.image) {
    mkdirSync(INBOX_DIR, { recursive: true })
    const ext = extname(q.name ?? '').toLowerCase() || '.jpg'
    const path = join(INBOX_DIR, `${Date.now()}-${q.source}${ext}`)
    writeFileSync(path, q.image)
    image = { path, name: q.name ?? `${q.source}-frame.jpg` }
    log(`📷 saved ${q.source} image: ${path} (${(q.image.length / 1024).toFixed(0)}KB)`)
  }
  if (API_KEY) ledger?.addEvent('agent')
  deliver(q.id, agent ? q.text.slice(agent[0].length) : q.text, q.source, image)
}

/** The picture stays in memory: nothing is written to disk on this path. */
async function answerDirect(q: Incoming) {
  if (!assistant || !ledger) {
    broadcast({ type: 'reply', id: q.id, text: 'Le suivi du budget est en panne : je n\'interroge pas Claude.', blocked: 'config' })
    return
  }
  try {
    const a = await assistant.ask({ text: q.text, image: q.image, premium: q.premium, live: q.live })
    if (a.cancelled) return
    const voice = !a.blocked && !q.live && ledger.settings().serverVoice
    const audio = voice ? await generateTTS(a.text) : undefined
    broadcast({ type: 'reply', id: q.id, text: a.text, audio_url: audio, model: a.model, usd: a.usd, blocked: a.blocked, live: q.live })
    if (!q.live) {
      if (q.text) pendingHeard = { id: q.id, ts: Date.now(), text: q.text, image: !!q.image }
      recordReply(a.text)
      logActivity({ ts: new Date().toISOString(), direction: 'out', source: a.model ?? 'argos', text: a.text.slice(0, 100) })
    }
    const level = ledger.takeNotice()
    if (level) {
      const { spentUSD, budgetUSD } = ledger.stats()
      broadcast({ type: 'budget', level, spentUSD, budgetUSD })
    }
  } catch (e) {
    log(`direct answer failed: ${e}`)
    broadcast({ type: 'reply', id: q.id, text: 'Quelque chose s\'est mal passé sur le serveur.' })
  }
}

/** What the app's dashboard shows. Every figure comes from recorded requests. */
function usageReport() {
  if (!ledger) return Response.json({ error: 'ledger unavailable' }, { status: 503 })
  const settings = ledger.settings()
  let table: ReturnType<typeof pricing> | null = null
  try { table = pricing() } catch (e) { log(`${e}`) }
  /** The most one typical request could cost, shown before it is allowed. */
  const ceiling = (id: string, prompt: number, output: number) =>
    table?.models[id] ? worstCase(table.models[id], prompt, output) / NANO : null
  return Response.json({
    configured: !!API_KEY,
    settings,
    pricing: table && {
      version: table.version, source: table.source,
      models: Object.entries(table.models).map(([id, m]) => ({
        id, label: m.label, premium: m.premium, inputPerMTok: m.tiers[0].input / 1000, outputPerMTok: m.tiers[0].output / 1000,
      })),
    },
    premiumRequestMaxUSD: ceiling(settings.premiumModel, 4000, 4096),
    liveFrameMaxUSD: ceiling(settings.defaultModel, 2500, 1024),
    stats: ledger.stats(),
  }, { headers: { 'cache-control': 'no-store' } })
}

async function aiEndpoint(req: Request, path: string): Promise<Response> {
  if (path === '/ai/usage' && req.method === 'GET') return usageReport()
  if (req.method !== 'POST') return new Response('405', { status: 405 })
  const body = await req.json().catch(() => null) as Record<string, unknown> | null
  if (!body || !ledger) return Response.json({ error: 'bad request' }, { status: 400 })
  if (path === '/ai/settings') {
    try { ledger.update(body) } catch (e) { return Response.json({ error: e instanceof Error ? e.message : 'bad setting' }, { status: 400 }) }
    return usageReport()
  }
  if (path === '/ai/key') {
    // Written, never read back: no endpoint returns it. An empty key turns the API off.
    const key = body.key
    if (typeof key !== 'string' || !(key === '' || /^sk-ant-[A-Za-z0-9_-]{10,300}$/.test(key))) {
      return Response.json({ error: 'that does not look like an Anthropic API key' }, { status: 400 })
    }
    setEnv('ARGOS_ANTHROPIC_API_KEY', key)
    API_KEY = key
    log(key ? 'API key saved' : 'API key removed')
    return usageReport()
  }
  if (path === '/ai/local') {
    const n = body.count
    if (typeof n !== 'number' || !Number.isInteger(n) || n < 1 || n > 1000) return Response.json({ error: 'bad count' }, { status: 400 })
    ledger.addEvent('local', n)
    return Response.json({ ok: true })
  }
  return new Response('404', { status: 404 })
}

// ── Argos app endpoints ─────────────────────────────────────────────────────
function readJSON(path: string): Record<string, unknown> {
  try { return JSON.parse(readFileSync(path, 'utf8')) } catch { return {} }
}

/** A note, idea or photo kept from the phone. The phone retries until it gets 200,
 *  so the same id is only written once. */
async function saveCapture(req: Request): Promise<Response> {
  const form = await req.formData()
  const id = String(form.get('id') ?? '').toLowerCase()
  const kind = String(form.get('kind') ?? '')
  const text = String(form.get('text') ?? '').slice(0, 10_000).trim()
  const when = new Date(String(form.get('date') ?? ''))
  // The id becomes a file name: only a UUID is accepted.
  if (!/^[0-9a-f-]{36}$/.test(id) || !['note', 'idea', 'photo'].includes(kind) || isNaN(when.getTime())) {
    return Response.json({ error: 'bad capture' }, { status: 400 })
  }
  mkdirSync(CAPTURE_DIR, { recursive: true, mode: 0o700 })
  const record = join(CAPTURE_DIR, `${id}.json`)
  if (existsSync(record)) return Response.json({ ok: true, already: true })
  const image = form.get('image')
  let photo = ''
  if (image instanceof File && image.size > 0) {
    photo = `${id}.jpg`
    writeFileSync(join(CAPTURE_DIR, photo), Buffer.from(await image.arrayBuffer()), { mode: 0o600 })
  }
  const { date, time } = localParts(when)
  const label = kind === 'idea' ? 'Idée' : kind === 'photo' ? 'Photo' : 'Note'
  const line = `- ${date} ${time.slice(0, 2)}:${time.slice(2)} · ${label} : ${text.replace(/\s+/g, ' ')}${photo ? ` (photo ${photo})` : ''}\n`
  appendFileSync(join(CAPTURE_DIR, 'notes.md'), line, { mode: 0o600 })
  // Written last: its presence means the capture is complete.
  writeFileSync(record, JSON.stringify({ id, kind, text, date: when.toISOString(), photo }), { mode: 0o600 })
  return Response.json({ ok: true })
}

/** Fire the owner's Claude Code cloud routine. Its token stays on this machine. */
async function startTask(req: Request): Promise<Response> {
  const body = await req.json().catch(() => ({})) as { text?: string }
  const text = String(body.text ?? '').trim().slice(0, 4000)
  if (!text) return Response.json({ error: 'nothing to do' }, { status: 400 })
  const { id, token } = readJSON(ROUTINE_FILE) as { id?: string; token?: string }
  if (!/^trig_[A-Za-z0-9]+$/.test(id ?? '') || !token) return Response.json({ error: 'not configured' }, { status: 501 })
  try {
    const res = await fetch(`${FIRE_URL}/${id}/fire`, {
      method: 'POST',
      headers: {
        authorization: `Bearer ${token}`,
        'anthropic-version': '2023-06-01',
        'anthropic-beta': 'experimental-cc-routine-2026-04-01',
        'content-type': 'application/json',
      },
      body: JSON.stringify({ text }),
      signal: AbortSignal.timeout(20_000),
    })
    const out = await res.json().catch(() => ({})) as { claude_code_session_url?: string; error?: { message?: string } }
    if (!res.ok) {
      log(`routine error ${res.status}: ${out.error?.message ?? ''}`)
      return Response.json({ error: 'routine refused', status: res.status }, { status: 502 })
    }
    return Response.json({ ok: true, url: out.claude_code_session_url ?? '' })
  } catch (e) {
    log(`routine unreachable: ${e}`)
    return Response.json({ error: 'routine unreachable' }, { status: 502 })
  }
}

/** Images received from the phone are not kept: drop the old ones at each start. */
function pruneInbox() {
  let names: string[] = []
  try { names = readdirSync(INBOX_DIR) } catch { return }
  for (const name of names) {
    const path = join(INBOX_DIR, name)
    try { if (Date.now() - statSync(path).mtimeMs > INBOX_DAYS * 86_400_000) unlinkSync(path) } catch {}
  }
}
pruneInbox()

// ── MCP Channel Server ──────────────────────────────────────────────────────
const mcp = new Server(
  { name: 'visionclaude', version: '1.0.0' },
  {
    capabilities: {
      tools: {},
      experimental: { 'claude/channel': {} },
    },
    instructions: [
      'VisionClaude bridges an iOS app with camera, voice, and Meta Ray-Ban glasses.',
      '',
      'Messages arrive as <channel source="visionclaude" ...>.',
      'If the tag has a file_path attribute, Read that file — it is an image from the phone camera or glasses.',
      '',
      'IMPORTANT VISION INSTRUCTIONS:',
      '- When an image is attached, ALWAYS describe what you see with high specificity.',
      '- Read all visible text exactly (signs, screens, labels, brands, prices).',
      '- Use proper nouns: "silver MacBook Pro" not "a laptop", "iPhone 15 Pro" not "a phone".',
      '- Note spatial relationships: "to the left of", "behind the", "on top of".',
      '- Be conversational — the user is wearing glasses or holding a phone, speak naturally.',
      '',
      'Reply ONLY through the reply tool — your transcript output never reaches the iOS app.',
      'Keep replies concise (1-3 sentences) for voice responses unless asked for detail.',
      'Reply in the language the user spoke (e.g. Spanish in, Spanish out). Your reply is read aloud, so write numbers, units and symbols the way they are said.',
      `The iOS app connects via WebSocket at ws://localhost:${PORT}/ws.`,
    ].join('\n'),
  },
)

// ── Tools: reply + reply_with_voice ─────────────────────────────────────────
mcp.setRequestHandler(ListToolsRequestSchema, async () => ({
  tools: [
    {
      name: 'reply',
      description: 'Send a text reply to the VisionClaude iOS app. If ElevenLabs is configured, TTS audio is generated automatically.',
      inputSchema: {
        type: 'object',
        properties: {
          text: { type: 'string', description: 'The reply text' },
          reply_to: { type: 'string', description: 'Message ID to reply to (optional)' },
        },
        required: ['text'],
      },
    },
    {
      name: 'edit_message',
      description: 'Edit a previously sent reply.',
      inputSchema: {
        type: 'object',
        properties: {
          message_id: { type: 'string' },
          text: { type: 'string' },
        },
        required: ['message_id', 'text'],
      },
    },
    ...(REFERENCE_DIR ? [{
      name: 'save_reference',
      description: 'Save the most recent glasses/phone image as a labeled reference photo (e.g. what a lamp or room looks like). Returns the saved file name. Only works within 2 minutes of the image arriving.',
      inputSchema: {
        type: 'object',
        properties: {
          label: { type: 'string', description: 'What the photo shows, e.g. "Floor Lamp" or "Bedroom"' },
        },
        required: ['label'],
      },
    }] : []),
    ...(CAPTURE_INBOX_DIR || CAPTURE_IDEAS_FILE ? [{
      name: 'save_capture',
      description: 'Save something the user wants to keep. kind "note": a capture note in their inbox (a thought, task, reminder-to-self, thing to look into). kind "content_idea": one line added to their content ideas list. Set include_photo when they said "this"/"save this" about what they are looking at; it attaches the latest glasses image (must be under 2 minutes old). Returns where it was saved.',
      inputSchema: {
        type: 'object',
        properties: {
          kind: { type: 'string', enum: ['note', 'content_idea'] },
          title: { type: 'string', description: 'Short title, a few words' },
          text: { type: 'string', description: 'What they said, cleaned up (no filler or false starts) but in their words and meaning' },
          capture_type: { type: 'string', enum: ['task', 'idea', 'reflection', 'reference', 'commitment'], description: 'For notes: what kind of capture it is' },
          include_photo: { type: 'boolean' },
        },
        required: ['kind', 'text'],
      },
    }] : []),
  ],
}))

mcp.setRequestHandler(CallToolRequestSchema, async req => {
  const args = (req.params.arguments ?? {}) as Record<string, unknown>
  try {
    switch (req.params.name) {
      case 'reply': {
        const text = args.text as string
        const id = nextId()

        // Generate TTS audio in parallel
        const audioPromise = generateTTS(text)

        const audioUrl = await audioPromise
        broadcast({ type: 'reply', id, text, audio_url: audioUrl })
        recordReply(text)
        logActivity({ ts: new Date().toISOString(), direction: 'out', source: 'claude', text: text.slice(0, 100) })
        log(`→ reply: ${text.slice(0, 80)}${text.length > 80 ? '...' : ''}`)

        return { content: [{ type: 'text', text: `sent ${id}${audioUrl ? ' (with audio)' : ''}` }] }
      }

      case 'save_reference': {
        if (!REFERENCE_DIR) throw new Error('reference photos are not enabled')
        if (!lastImagePath || Date.now() - lastImageAt > 120_000) throw new Error('no recent image to save')
        const slug = String(args.label ?? '').toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'photo'
        const day = new Date().toISOString().slice(0, 10)
        mkdirSync(REFERENCE_DIR, { recursive: true })
        let n = 1
        let name = `${slug}-${day}-${n}.jpg`
        while (existsSync(join(REFERENCE_DIR, name))) name = `${slug}-${day}-${++n}.jpg`
        copyFileSync(lastImagePath, join(REFERENCE_DIR, name))
        log(`🖼 saved reference ${name}`)
        return { content: [{ type: 'text', text: `saved ${name} in ${REFERENCE_DIR}` }] }
      }

      case 'save_capture': {
        const kind = String(args.kind ?? '')
        const text = String(args.text ?? '').trim()
        if (!text) throw new Error('nothing to save')
        const { date, time } = localParts()
        const slug = (s: string) => s.toLowerCase().replace(/[^a-z0-9]+/g, '-').replace(/^-|-$/g, '').slice(0, 40) || 'capture'
        const title = String(args.title ?? '').trim().replace(/[\\/:*?"<>|#^\[\]]/g, '').slice(0, 60) || text.split(/\s+/).slice(0, 6).join(' ')
        let photo = ''
        if (args.include_photo) {
          if (!lastImagePath || Date.now() - lastImageAt > 120_000) throw new Error('no recent image; ask them to double-press and try again')
          mkdirSync(CAPTURE_PHOTO_DIR, { recursive: true })
          photo = `glasses-${date}-${time}-${slug(title)}.jpg`
          let n = 1
          while (existsSync(join(CAPTURE_PHOTO_DIR, photo))) photo = `glasses-${date}-${time}-${slug(title)}-${++n}.jpg`
          copyFileSync(lastImagePath, join(CAPTURE_PHOTO_DIR, photo))
        }
        if (kind === 'content_idea') {
          if (!CAPTURE_IDEAS_FILE) throw new Error('content ideas are not set up')
          let existing = ''
          try { existing = readFileSync(CAPTURE_IDEAS_FILE, 'utf8') } catch {}
          const line = `- ${text}${photo ? ` ([[${photo}|photo]])` : ''}\n`
          writeFileSync(CAPTURE_IDEAS_FILE, existing + (existing && !existing.endsWith('\n') ? '\n' : '') + line)
          log(`💡 content idea saved${photo ? ' with photo' : ''}`)
          return { content: [{ type: 'text', text: `added to ${basename(CAPTURE_IDEAS_FILE)}${photo ? ` with photo ${photo}` : ''}` }] }
        }
        if (!CAPTURE_INBOX_DIR) throw new Error('notes are not set up')
        const type = ['task', 'idea', 'reflection', 'reference', 'commitment'].includes(String(args.capture_type)) ? String(args.capture_type) : 'idea'
        mkdirSync(CAPTURE_INBOX_DIR, { recursive: true })
        let file = `${title} ${date.replace(/-/g, '')}-${time}.md`
        let n = 1
        while (existsSync(join(CAPTURE_INBOX_DIR, file))) file = `${title} ${date.replace(/-/g, '')}-${time}-${++n}.md`
        writeFileSync(join(CAPTURE_INBOX_DIR, file), [
          '---', 'type: capture', `capture_type: ${type}`, 'status: inbox', `captured: ${date}`, 'source: spoken', 'via: glasses', '---', '',
          `# ${title}`, '', 'Captured thought:', '', text, '', ...(photo ? [`![[${photo}]]`, ''] : []),
          '## Processing notes', '', '- Timing:', '- Destination:', '- Open question:', '',
        ].join('\n'))
        log(`📝 capture saved: ${file}`)
        return { content: [{ type: 'text', text: `saved note "${file}"${photo ? ` with photo ${photo}` : ''}` }] }
      }

      case 'edit_message': {
        broadcast({ type: 'reply', id: args.message_id as string, text: args.text as string })
        return { content: [{ type: 'text', text: 'ok' }] }
      }

      default:
        return { content: [{ type: 'text', text: `unknown: ${req.params.name}` }], isError: true }
    }
  } catch (err) {
    return {
      content: [{ type: 'text', text: `${req.params.name}: ${err instanceof Error ? err.message : err}` }],
      isError: true,
    }
  }
})

// Connect MCP over stdio
await mcp.connect(new StdioServerTransport())

// ── Deliver messages from iOS to Claude ─────────────────────────────────────
function deliver(
  id: string,
  text: string,
  source: 'iphone' | 'rayban',
  image?: { path: string; name: string }
): void {
  if (image) { lastImagePath = image.path; lastImageAt = Date.now() }
  if (text) pendingHeard = { id, ts: Date.now(), text, image: !!image }
  void mcp.notification({
    method: 'notifications/claude/channel',
    params: {
      content: text || (image ? `(image from ${source})` : '(empty)'),
      meta: {
        chat_id: source,
        message_id: id,
        user: 'phone',
        source,
        ts: new Date().toISOString(),
        ...(image ? { file_path: image.path } : {}),
      },
    },
  })
  log(`← ${source}: ${text.slice(0, 60)}${image ? ` [+image: ${image.name}]` : ''}`)
}

// ── HTTP + WebSocket Server ─────────────────────────────────────────────────
function mime(ext: string) {
  const m: Record<string, string> = {
    '.jpg': 'image/jpeg', '.jpeg': 'image/jpeg', '.png': 'image/png',
    '.gif': 'image/gif', '.webp': 'image/webp', '.mp3': 'audio/mpeg',
    '.mp4': 'video/mp4', '.pdf': 'application/pdf', '.txt': 'text/plain',
  }
  return m[ext] ?? 'application/octet-stream'
}

function localIPs(): string[] {
  const nets = networkInterfaces()
  const ips: string[] = []
  for (const name of Object.keys(nets)) {
    for (const net of nets[name] ?? []) {
      if (net.family === 'IPv4' && !net.internal) ips.push(net.address)
    }
  }
  return ips
}

// The address the phone should use: the bind address when it's a specific one
// (e.g. a Tailscale IP), otherwise the same LAN IP the dashboard shows.
function setupHost(): string | undefined {
  if (BIND_HOST && !['0.0.0.0', '::', '127.0.0.1', '::1', 'localhost'].includes(BIND_HOST)) return BIND_HOST
  return localIPs()[0]
}

function setupLink(host: string, port: number, token: string): string {
  const q = new URLSearchParams({ host, port: String(port), token })
  return `claudevision://setup?${q.toString()}`
}

function setupQRSvg(host: string, port: number, token: string): Promise<string> {
  return QRCode.toString(setupLink(host, port, token), {
    type: 'svg',
    errorCorrectionLevel: 'M',
    margin: 2,
    color: { dark: '#000000', light: '#ffffff' },
  })
}

Bun.serve({
  port: PORT,
  hostname: BIND_HOST,
  maxRequestBodySize: 20 * 1024 * 1024,
  async fetch(req, server) {
    const url = new URL(req.url)

    // ── WebSocket upgrade ───────────────────────────────────────────────
    if (url.pathname === '/ws') {
      if (!checkAuth(req)) return unauthorized()
      if (server.upgrade(req)) return
      return new Response('upgrade failed', { status: 400 })
    }

    // ── Health check (no auth — just a ping) ─────────────────────────
    if (url.pathname === '/health') {
      return Response.json({
        status: 'ok',
        mode: 'channel',
        clients: clients.size,
        tts: !!ELEVENLABS_KEY,
        api: !!API_KEY,
        auth: 'required',
      })
    }

    // ── Local IP endpoint ─────────────────────────────────────────────
    if (url.pathname === '/local-ip') {
      const ips = localIPs()
      return Response.json({ ips, preferred: ips[0] ?? 'unknown' })
    }

    // Trust the socket's peer address, not the Host header (any LAN device can fake that)
    const peer = server.requestIP(req)?.address ?? ''
    const isLocal = peer === '127.0.0.1' || peer === '::1' || peer === '::ffff:127.0.0.1'

    // ── Token endpoint (localhost only — so user can grab it) ────────
    if (url.pathname === '/token') {
      if (!isLocal) {
        return Response.json({ error: 'token only available from localhost' }, { status: 403 })
      }
      return Response.json({ token: CHANNEL_TOKEN })
    }

    // ── Setup QR (localhost only — it contains the token) ────────────
    // Scanned with the iPhone Camera app, it opens the app via its URL scheme
    // and fills Host, Port and Token.
    if (url.pathname === '/setup-qr.svg') {
      if (!isLocal) {
        return Response.json({ error: 'setup QR only available from localhost' }, { status: 403 })
      }
      const host = setupHost()
      if (!host) return new Response('no LAN address found', { status: 503 })
      try {
        const svg = await setupQRSvg(host, PORT, CHANNEL_TOKEN)
        return new Response(svg, {
          headers: { 'content-type': 'image/svg+xml; charset=utf-8', 'cache-control': 'no-store' },
        })
      } catch (e) {
        log(`setup QR failed: ${e instanceof Error ? e.message : 'error'}`)
        return new Response('QR generation failed', { status: 500 })
      }
    }

    // ── Serve files (TTS audio, attachments) — token required ──────────
    if (url.pathname.startsWith('/files/')) {
      if (!checkAuth(req)) return unauthorized()
      const f = url.pathname.slice(7)
      if (f.includes('..') || f.includes('/')) return new Response('bad', { status: 400 })
      try {
        return new Response(readFileSync(join(OUTBOX_DIR, f)), {
          headers: {
            'content-type': mime(extname(f).toLowerCase()),
            'access-control-allow-origin': '*',
          },
        })
      } catch {
        return new Response('404', { status: 404 })
      }
    }

    // ── Auth-protected endpoints ────────────────────────────────────────
    if (['/upload', '/message', '/files/'].some(p => url.pathname.startsWith(p)) && !checkAuth(req)) {
      return unauthorized()
    }

    // ── Argos app: budget, usage, API key ───────────────────────────────
    if (url.pathname.startsWith('/ai/')) {
      if (!checkAuth(req)) return unauthorized()
      return aiEndpoint(req, url.pathname)
    }

    // ── Argos app: settings, 3D model, captures, background tasks ──────
    if (['/app-config', '/model', '/capture', '/task'].includes(url.pathname)) {
      if (!checkAuth(req)) return unauthorized()
      if (url.pathname === '/app-config' && req.method === 'GET') return Response.json({ ...readJSON(APP_FILE), tasks: existsSync(ROUTINE_FILE) })
      if (url.pathname === '/model' && req.method === 'GET') {
        if (!existsSync(MODEL_FILE)) return new Response('404', { status: 404 })
        return new Response(Bun.file(MODEL_FILE), { headers: { 'content-type': 'model/vnd.usdz+zip' } })
      }
      if (url.pathname === '/capture' && req.method === 'POST') return saveCapture(req)
      if (url.pathname === '/task' && req.method === 'POST') return startTask(req)
      return new Response('405', { status: 405 })
    }

    // ── Image upload from iOS app ───────────────────────────────────────
    if (url.pathname === '/upload' && req.method === 'POST') {
      return (async () => {
        const form = await req.formData()
        const id = String(form.get('id') ?? nextId())
        const text = String(form.get('text') ?? '')
        const source = asSource(form.get('source'))
        const f = form.get('image') ?? form.get('file')
        const file = f instanceof File && f.size > 0 ? f : null

        receive({
          id, text, source, premium: form.get('premium') === 'true', live: form.get('live') === 'true',
          ...(file ? { image: new Uint8Array(await file.arrayBuffer()), name: file.name } : {}),
        })
        return new Response(null, { status: 204 })
      })()
    }

    // ── Text-only message via POST ──────────────────────────────────────
    if (url.pathname === '/message' && req.method === 'POST') {
      return (async () => {
        const body = await req.json().catch(() => null) as { text?: string; source?: string; id?: string } | null
        if (!body) return Response.json({ error: 'bad request' }, { status: 400 })
        const id = body.id ?? nextId()
        const source = asSource(body.source)
        const text = body.text ?? ''
        receive({ id, text, source })
        logActivity({ ts: new Date().toISOString(), direction: 'in', source, text: text.slice(0, 100) })
        return Response.json({ ok: true, id, delivered_to: clients.size, clients: clients.size })
      })()
    }

    // ── Activity log ─────────────────────────────────────────────────────
    // The phone reports requests it handled itself (Home Assistant fast path), for the shared log.
    if (url.pathname === '/log' && req.method === 'POST') {
      if (!checkAuth(req)) return unauthorized()
      try {
        const body = await req.json() as { heard?: string; said?: string; via?: string }
        if (body.heard && body.said) {
          recordExchange(String(body.heard).slice(0, 1000), String(body.said).slice(0, 2000), Date.now() / 1000,
            `glasses-local-${Date.now()}-${Math.random().toString(36).slice(2, 6)}`, { via: String(body.via ?? 'home assistant') })
        }
        return Response.json({ ok: true })
      } catch { return new Response('bad request', { status: 400 }) }
    }

    if (url.pathname === '/activity') {
      if (!checkAuth(req)) return unauthorized()
      return Response.json({ activity: activityLog })
    }

    // ── CORS preflight ──────────────────────────────────────────────────
    if (req.method === 'OPTIONS') {
      return new Response(null, {
        headers: {
          'access-control-allow-origin': '*',
          'access-control-allow-methods': 'GET, POST, OPTIONS',
          'access-control-allow-headers': 'content-type',
        },
      })
    }

    // ── Save ElevenLabs key ─────────────────────────────────────────────
    if (url.pathname === '/config/tts' && req.method === 'POST') {
      if (!checkAuth(req)) return unauthorized()
      try {
        const body = await req.json() as { key?: string }
        // The key goes into the .env file: a line break in it would add other settings.
        if (typeof body.key !== 'string' || !/^[A-Za-z0-9_-]{1,200}$/.test(body.key)) {
          return Response.json({ error: 'missing or malformed key' }, { status: 400 })
        }
        setEnv('ELEVENLABS_API_KEY', body.key)
        // Update in-memory key immediately — no restart needed
        ELEVENLABS_KEY = body.key
        process.env.ELEVENLABS_API_KEY = body.key
        log(`🎙 ElevenLabs key updated (live, no restart needed)`)
        return Response.json({ ok: true, applied: true })
      } catch (e) {
        return Response.json({ error: String(e) }, { status: 500 })
      }
    }

    // ── Root: show status page ──────────────────────────────────────────
    if (url.pathname === '/') {
      try {
        const html = readFileSync(join(import.meta.dir, 'status.html'), 'utf8')
        return new Response(html, {
          headers: { 'content-type': 'text/html; charset=utf-8' },
        })
      } catch {
        return new Response('Status page not found', { status: 500 })
      }
    }

    return new Response('404', { status: 404 })
  },

  websocket: {
    open: ws => {
      clients.add(ws)
      log(`📱 client connected (${clients.size} total)`)
      ws.send(JSON.stringify({ type: 'status', status: 'connected' }))
    },
    close: ws => {
      clients.delete(ws)
      log(`📱 client disconnected (${clients.size} total)`)
    },
    message: (_, raw) => {
      try {
        const msg = JSON.parse(String(raw)) as {
          id?: string
          text?: string
          source?: string
          image?: string  // base64
          type?: string
          premium?: boolean
          live?: boolean
        }
        if (msg.type === 'cancel') { assistant?.cancel(); return }
        const id = msg.id ?? nextId()
        const source = asSource(msg.source)

        const image = msg.image ? new Uint8Array(Buffer.from(msg.image, 'base64')) : undefined
        if (msg.text?.trim() || image) {
          receive({ id, text: msg.text?.trim() ?? '', source, image, premium: msg.premium === true, live: msg.live === true })
        }
      } catch (e) {
        log(`WS parse error: ${e}`)
      }
    },
  },
})

log(`🚀 VisionClaude channel running on http://${BIND_HOST}:${PORT}`)
log(`   WebSocket: ws://localhost:${PORT}/ws`)
log(`   Health:    http://localhost:${PORT}/health`)
log(`   Upload:    POST http://localhost:${PORT}/upload`)
log(`   TTS:       ${ELEVENLABS_KEY ? '✅ ElevenLabs configured' : '❌ No ElevenLabs key'}`)
log(``)
log(`   Dashboard:  http://localhost:${PORT}`)
log(`   Enter token in iOS app → Settings → Channel Token`)

// Auto-open dashboard in default browser
if (process.env.VISIONCLAUDE_NO_BROWSER !== '1') {
  Bun.spawn(['open', `http://localhost:${PORT}`], { stdout: 'ignore', stderr: 'ignore' })
}
