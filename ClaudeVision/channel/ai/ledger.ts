// The monthly budget. A request books its worst case before it leaves, inside one
// transaction, so two requests at once cannot both take the last cents; the booking
// is replaced by the real cost when the API has answered.
import { Database } from 'bun:sqlite'
import { NANO, type Pricing } from './pricing'

export type Profile = 'offline' | 'economy' | 'balanced' | 'performance'
export type Settings = {
  engine: 'api' | 'claude-code'
  budgetUSD: number
  billingDay: number
  profile: Profile
  sonnetAllowed: boolean
  paidDisabled: boolean
  serverVoice: boolean
  defaultModel: string
  premiumModel: string
  liveMaxUSD: number
  liveMaxFrames: number
}
export const DEFAULTS: Settings = {
  engine: 'api', budgetUSD: 5, billingDay: 1, profile: 'economy', sonnetAllowed: false, paidDisabled: false,
  serverVoice: false, defaultModel: 'claude-haiku-5-5', premiumModel: 'claude-sonnet-5-6', liveMaxUSD: 0.25, liveMaxFrames: 60,
}
export const PER_MINUTE = 20
export const IMAGES_PER_MINUTE = 8
const LIVE_SESSION_GAP = 5 * 60_000

export type Refusal = 'budget' | 'disabled' | 'offline' | 'rate' | 'live_limit'
export type Booking = { ok: true; id: number; reserved: number } | { ok: false; reason: Refusal }

export type Outcome = {
  status: 'done' | 'failed' | 'estimated'
  cost: number
  input?: number; output?: number; cacheWrite?: number; cacheRead?: number
  imageTokens?: number; imageCost?: number; saved?: number; toolCalls?: number; ms?: number
}

export class Ledger {
  private db: Database

  constructor(path: string, private pricing: () => Pricing, private tz: string, private now: () => number = Date.now) {
    this.db = new Database(path, { create: true })
    this.db.exec('PRAGMA journal_mode = WAL')
    this.db.exec('PRAGMA busy_timeout = 5000')
    this.db.exec(`CREATE TABLE IF NOT EXISTS requests (
      id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL, day TEXT NOT NULL, model TEXT NOT NULL,
      kind TEXT NOT NULL, status TEXT NOT NULL, reserved INTEGER NOT NULL, cost INTEGER NOT NULL DEFAULT 0,
      input INTEGER NOT NULL DEFAULT 0, output INTEGER NOT NULL DEFAULT 0, cache_write INTEGER NOT NULL DEFAULT 0,
      cache_read INTEGER NOT NULL DEFAULT 0, image_tokens INTEGER NOT NULL DEFAULT 0, image_cost INTEGER NOT NULL DEFAULT 0,
      saved INTEGER NOT NULL DEFAULT 0, tool_calls INTEGER NOT NULL DEFAULT 0, ms INTEGER NOT NULL DEFAULT 0)`)
    this.db.exec('CREATE INDEX IF NOT EXISTS requests_day ON requests (day, ts)')
    this.db.exec('CREATE TABLE IF NOT EXISTS events (ts INTEGER NOT NULL, day TEXT NOT NULL, kind TEXT NOT NULL, n INTEGER NOT NULL)')
    this.db.exec('CREATE TABLE IF NOT EXISTS meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)')
    // A booking still open at start means the server stopped mid-request: it may have been billed.
    this.db.exec(`UPDATE requests SET status = 'estimated', cost = reserved WHERE status = 'reserved'`)
  }

  close() { this.db.close() }

  private get(key: string): string | undefined {
    return (this.db.query('SELECT value FROM meta WHERE key = ?').get(key) as { value: string } | null)?.value
  }
  private set(key: string, value: string) {
    this.db.query('INSERT INTO meta (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value').run(key, value)
  }

  settings(): Settings {
    return { ...DEFAULTS, ...JSON.parse(this.get('settings') ?? '{}') }
  }

  /** Only known keys with sensible values; nothing is changed if any of them is wrong. */
  update(patch: Record<string, unknown>): Settings {
    const next = this.settings()
    const models = this.pricing().models
    const number = (v: unknown, min: number, max: number) => typeof v === 'number' && Number.isFinite(v) && v >= min && v <= max
    const checks: Record<keyof Settings, (v: unknown) => boolean> = {
      engine: v => v === 'api' || v === 'claude-code',
      budgetUSD: v => number(v, 0, 1000),
      billingDay: v => number(v, 1, 28) && Number.isInteger(v),
      profile: v => ['offline', 'economy', 'balanced', 'performance'].includes(v as string),
      sonnetAllowed: v => typeof v === 'boolean',
      paidDisabled: v => typeof v === 'boolean',
      serverVoice: v => typeof v === 'boolean',
      defaultModel: v => typeof v === 'string' && !!models[v],
      premiumModel: v => typeof v === 'string' && !!models[v]?.premium,
      liveMaxUSD: v => number(v, 0, 100),
      liveMaxFrames: v => number(v, 1, 1000) && Number.isInteger(v),
    }
    for (const [key, value] of Object.entries(patch)) {
      const check = checks[key as keyof Settings]
      if (!Object.hasOwn(checks, key) || !check(value)) throw new Error(`bad setting: ${key}`)
      ;(next as Record<string, unknown>)[key] = value
    }
    this.set('settings', JSON.stringify(next))
    return next
  }

  /** The local calendar day, "2027-01-02". */
  private date(at: number): string {
    return new Intl.DateTimeFormat('en-CA', { timeZone: this.tz, year: 'numeric', month: '2-digit', day: '2-digit' }).format(at)
  }

  /** First day of the billing month that holds `at`, and of the next one. */
  period(at = this.now()): { key: string; next: string; day: number; days: number } {
    const [y, m, d] = this.date(at).split('-').map(Number)
    const start = this.settings().billingDay
    const from = Date.UTC(y, m - 1 - (d < start ? 1 : 0), start)
    const f = new Date(from)
    const to = Date.UTC(f.getUTCFullYear(), f.getUTCMonth() + 1, start)
    const iso = (t: number) => new Date(t).toISOString().slice(0, 10)
    return { key: iso(from), next: iso(to), day: Math.round((Date.UTC(y, m - 1, d) - from) / 86_400_000) + 1, days: Math.round((to - from) / 86_400_000) }
  }

  /** Spent, plus what requests still in flight may cost. */
  committed(period = this.period()): number {
    // By date, not by a stored month name: moving the billing day keeps what was spent.
    const row = this.db.query(`SELECT COALESCE(SUM(CASE status WHEN 'reserved' THEN reserved ELSE cost END), 0) AS total
      FROM requests WHERE day >= ? AND day < ?`).get(period.key, period.next) as { total: number }
    return row.total
  }

  budget(): number { return Math.round(this.settings().budgetUSD * NANO) }

  /** 0, 50, 75, 90 or 100. */
  level(): number {
    const budget = this.budget()
    const percent = budget > 0 ? (this.committed() / budget) * 100 : 100
    return [100, 90, 75, 50].find(l => percent >= l) ?? 0
  }

  /** The threshold just crossed, once per billing month. */
  takeNotice(): number | null {
    const key = `notified:${this.period().key}`
    const level = this.level()
    if (level <= Number(this.get(key) ?? 0)) return null
    this.set(key, String(level))
    return level
  }

  reserve(request: { model: string; kind: 'chat' | 'vision' | 'summary' | 'live'; amount: number }): Booking {
    return this.db.transaction((): Booking => {
      const s = this.settings()
      const now = this.now()
      const refuse = (reason: Refusal): Booking => ({ ok: false, reason })
      if (s.paidDisabled) return refuse('disabled')
      if (s.profile === 'offline') return refuse('offline')
      const count = (sql: string, ...args: (number | string)[]) => (this.db.query(sql).get(...args) as { n: number }).n
      if (count('SELECT COUNT(*) AS n FROM requests WHERE ts > ?', now - 60_000) >= PER_MINUTE) return refuse('rate')
      if (request.kind === 'vision' && count(`SELECT COUNT(*) AS n FROM requests WHERE kind IN ('vision','live') AND ts > ?`, now - 60_000) >= IMAGES_PER_MINUTE) return refuse('rate')
      if (request.kind === 'live') {
        // A Live Vision session lasts as long as its frames keep coming.
        let since = Number(this.get('live:since') ?? 0)
        if (now - Number(this.get('live:last') ?? 0) > LIVE_SESSION_GAP) { since = now; this.set('live:since', String(now)) }
        const spent = count(`SELECT COALESCE(SUM(CASE status WHEN 'reserved' THEN reserved ELSE cost END), 0) AS n FROM requests WHERE kind = 'live' AND ts >= ?`, since)
        const frames = count(`SELECT COUNT(*) AS n FROM requests WHERE kind = 'live' AND ts >= ?`, since)
        if (frames >= s.liveMaxFrames || spent + request.amount > s.liveMaxUSD * NANO) return refuse('live_limit')
        this.set('live:last', String(now))
      }
      if (this.committed(this.period(now)) + request.amount > this.budget()) return refuse('budget')
      const row = this.db.query(`INSERT INTO requests (ts, day, model, kind, status, reserved) VALUES (?, ?, ?, ?, 'reserved', ?)`)
        .run(now, this.date(now), request.model, request.kind, request.amount)
      return { ok: true, id: Number(row.lastInsertRowid), reserved: request.amount }
    }).immediate()
  }

  settle(id: number, o: Outcome) {
    this.db.query(`UPDATE requests SET status = ?, cost = ?, input = ?, output = ?, cache_write = ?, cache_read = ?,
      image_tokens = ?, image_cost = ?, saved = ?, tool_calls = ?, ms = ? WHERE id = ? AND status = 'reserved'`)
      .run(o.status, Math.max(0, Math.round(o.cost)), o.input ?? 0, o.output ?? 0, o.cacheWrite ?? 0, o.cacheRead ?? 0,
        o.imageTokens ?? 0, Math.round(o.imageCost ?? 0), Math.round(o.saved ?? 0), o.toolCalls ?? 0, o.ms ?? 0, id)
  }

  /** Requests answered without the API: on the iPhone ("local") or by Claude Code ("agent"). */
  addEvent(kind: 'local' | 'agent', n = 1) {
    this.db.query('INSERT INTO events (ts, day, kind, n) VALUES (?, ?, ?, ?)').run(this.now(), this.date(this.now()), kind, n)
  }

  /** Every figure comes from the rows above. Amounts are in dollars. */
  stats() {
    const p = this.period()
    const $ = (n: number) => n / NANO
    const one = (sql: string, ...args: (string | number)[]) => this.db.query(sql).get(...args) as Record<string, number>
    const all = (sql: string, ...args: (string | number)[]) => this.db.query(sql).all(...args) as Record<string, any>[]
    const cost = `CASE status WHEN 'reserved' THEN reserved ELSE cost END`
    const total = one(`SELECT COUNT(*) AS requests, COALESCE(SUM(input),0) AS input, COALESCE(SUM(output),0) AS output,
      COALESCE(SUM(cache_write),0) AS cacheWrite, COALESCE(SUM(cache_read),0) AS cacheRead, COALESCE(SUM(image_tokens),0) AS imageTokens,
      COALESCE(SUM(image_cost),0) AS imageCost, COALESCE(SUM(saved),0) AS saved, COALESCE(SUM(tool_calls),0) AS toolCalls,
      COALESCE(SUM(status = 'estimated'),0) AS estimated FROM requests WHERE day >= ? AND day < ?`, p.key, p.next)
    const spent = this.committed(p)
    const events = Object.fromEntries(all('SELECT kind, SUM(n) AS n FROM events WHERE day >= ? AND day < ? GROUP BY kind', p.key, p.next).map(r => [r.kind, r.n]))
    return {
      period: p,
      budgetUSD: this.settings().budgetUSD,
      spentUSD: $(spent),
      remainingUSD: $(Math.max(0, this.budget() - spent)),
      projectedUSD: $(Math.round(spent / p.day * p.days)),
      level: this.level(),
      requests: total.requests,
      estimatedRequests: total.estimated,
      tokens: { input: total.input, output: total.output, cacheWrite: total.cacheWrite, cacheRead: total.cacheRead, image: total.imageTokens },
      visionUSD: $(total.imageCost),
      cacheSavedUSD: $(total.saved),
      toolCalls: total.toolCalls,
      local: events.local ?? 0,
      agent: events.agent ?? 0,
      days: all(`SELECT day, COUNT(*) AS requests, SUM(${cost}) AS c FROM requests WHERE day >= ? AND day < ? GROUP BY day ORDER BY day`, p.key, p.next)
        .map(r => ({ date: r.day as string, usd: $(r.c), requests: r.requests as number })),
      models: all(`SELECT model, COUNT(*) AS requests, SUM(${cost}) AS c FROM requests WHERE day >= ? AND day < ? GROUP BY model ORDER BY c DESC`, p.key, p.next)
        .map(r => ({ model: r.model as string, requests: r.requests as number, usd: $(r.c) })),
      kinds: all(`SELECT kind, COUNT(*) AS requests, SUM(${cost}) AS c FROM requests WHERE day >= ? AND day < ? GROUP BY kind`, p.key, p.next)
        .map(r => ({ kind: r.kind as string, requests: r.requests as number, usd: $(r.c) })),
      recent: all(`SELECT ts, model, kind, status, ${cost} AS c, input + cache_write + cache_read AS input, output, ms
        FROM requests ORDER BY id DESC LIMIT 20`)
        .map(r => ({ at: r.ts as number, model: r.model as string, kind: r.kind as string, status: r.status as string, usd: $(r.c), input: r.input as number, output: r.output as number, ms: r.ms as number })),
    }
  }
}
