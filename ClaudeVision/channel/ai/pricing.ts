// What each model costs. Money is counted in nano-dollars (1 $ = 1e9) so that every
// price per token is a whole number and sums never drift.
import { readFileSync, existsSync } from 'fs'

export type Rates = { upTo: number; input: number; cacheWrite5m: number; cacheWrite1h: number; cacheRead: number; output: number }
export type Model = { label: string; premium: boolean; tiers: Rates[] }
export type Pricing = { version: string; source: string; webSearch: number; models: Record<string, Model> }

export type Usage = {
  input_tokens?: number | null
  output_tokens?: number | null
  cache_creation_input_tokens?: number | null
  cache_read_input_tokens?: number | null
  cache_creation?: { ephemeral_5m_input_tokens?: number; ephemeral_1h_input_tokens?: number } | null
  server_tool_use?: { web_search_requests?: number } | null
}

export const NANO = 1_000_000_000

const RATE_KEYS = ['input', 'cacheWrite5m', 'cacheWrite1h', 'cacheRead', 'output'] as const

/** Throws on anything doubtful: with a wrong table the budget means nothing. */
export function parsePricing(text: string): Pricing {
  const raw = JSON.parse(text)
  const bad = (what: string): never => { throw new Error(`pricing table: ${what}`) }
  /** USD per million tokens → nano-dollars per token. */
  const rate = (v: unknown, what: string) => {
    if (typeof v !== 'number' || !(v > 0) || !Number.isFinite(v)) bad(`${what} must be a positive number`)
    return Math.ceil((v as number) * 1000 - 1e-9)
  }
  if (typeof raw.version !== 'string' || typeof raw.source !== 'string') bad('version and source are required')
  const models: Record<string, Model> = {}
  for (const [id, m] of Object.entries<any>(raw.models ?? {})) {
    if (!Array.isArray(m.tiers) || m.tiers.length === 0) bad(`${id} has no tier`)
    const tiers: Rates[] = m.tiers.map((t: any) => {
      const out = { upTo: t.upToPromptTokens === null ? Infinity : t.upToPromptTokens } as Rates
      if (typeof out.upTo !== 'number' || !(out.upTo > 0)) bad(`${id} has a bad prompt threshold`)
      for (const k of RATE_KEYS) out[k] = rate(t[k], `${id}.${k}`)
      return out
    })
    if (tiers[tiers.length - 1].upTo !== Infinity) bad(`${id} needs a tier without upper bound`)
    if (typeof m.premium !== 'boolean') bad(`${id}.premium is required`)
    models[id] = { label: String(m.label ?? id), premium: m.premium, tiers }
  }
  if (!Object.values(models).some(m => !m.premium)) bad('no everyday model')
  if (typeof raw.webSearch !== 'number' || raw.webSearch < 0) bad('webSearch is required')
  return { version: raw.version, source: raw.source, webSearch: Math.ceil(raw.webSearch * NANO), models }
}

/** The owner's own table replaces the one shipped with the server. */
export function loadPricing(override: string, bundled = `${import.meta.dir}/pricing.json`): Pricing {
  return parsePricing(readFileSync(existsSync(override) ? override : bundled, 'utf8'))
}

function tier(model: Model, promptTokens: number): Rates {
  return model.tiers.find(t => promptTokens <= t.upTo) ?? model.tiers[model.tiers.length - 1]
}

/** The most a request can cost, before it is sent. */
export function worstCase(model: Model, promptTokens: number, maxTokens: number): number {
  const t = tier(model, promptTokens)
  return promptTokens * Math.max(t.input, t.cacheWrite5m) + maxTokens * t.output
}

/** What the API's own usage figures add up to. */
export function costOf(pricing: Pricing, model: Model, usage: Usage): { cost: number; saved: number; imageRate: number } {
  const input = usage.input_tokens ?? 0
  const read = usage.cache_read_input_tokens ?? 0
  const written = usage.cache_creation_input_tokens ?? 0
  const hour = usage.cache_creation?.ephemeral_1h_input_tokens ?? 0
  const short = Math.max(written - hour, 0)
  const t = tier(model, input + read + written)
  const cost = input * t.input + short * t.cacheWrite5m + hour * t.cacheWrite1h + read * t.cacheRead
    + (usage.output_tokens ?? 0) * t.output + (usage.server_tool_use?.web_search_requests ?? 0) * pricing.webSearch
  // What the cache saved against sending it all as plain input, writes included.
  const saved = read * (t.input - t.cacheRead) - short * (t.cacheWrite5m - t.input) - hour * (t.cacheWrite1h - t.input)
  return { cost, saved, imageRate: t.input }
}

/** Claude sees images as 28×28 patches; above the limits it scales them down first. */
export function imageTokens(jpeg: Uint8Array): number {
  const most = 4784
  let i = 2
  while (jpeg[0] === 0xff && jpeg[1] === 0xd8 && i + 9 < jpeg.length) {
    if (jpeg[i] !== 0xff) break
    const marker = jpeg[i + 1]
    if (marker >= 0xc0 && marker <= 0xcf && marker !== 0xc4 && marker !== 0xc8 && marker !== 0xcc) {
      let h = (jpeg[i + 5] << 8) | jpeg[i + 6], w = (jpeg[i + 7] << 8) | jpeg[i + 8]
      const scale = Math.min(1, 2576 / Math.max(w, h, 1))
      w = Math.round(w * scale); h = Math.round(h * scale)
      return Math.min(most, Math.ceil(w / 28) * Math.ceil(h / 28))
    }
    i += 2 + ((jpeg[i + 2] << 8) | jpeg[i + 3])
  }
  return most // unreadable header: assume the worst
}
