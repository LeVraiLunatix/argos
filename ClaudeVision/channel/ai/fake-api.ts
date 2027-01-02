// A stand-in for the Messages API, for the tests: it streams what the real one streams.

export type Script = { status?: number; delay?: number; cut?: boolean; tools?: { name: string; input: unknown }[]; text?: string }

export function fakeApi() {
  const api = {
    url: '',
    requests: [] as any[],
    script: (_request: any): Script => ({}),
    stop: () => {},
  }
  const server = Bun.serve({
    port: 0, hostname: '127.0.0.1',
    async fetch(req) {
      const body = await req.json() as any
      api.requests.push(structuredClone(body))
      const s = api.script(body)
      if (s.delay) await Bun.sleep(s.delay)
      if (s.status) return Response.json({ type: 'error', error: { type: 'overloaded_error', message: 'busy' } }, { status: s.status })
      const events: [string, object][] = [['message_start', { message: {
        id: 'msg_test', type: 'message', role: 'assistant', model: body.model, content: [], stop_reason: null, stop_sequence: null,
        usage: { input_tokens: 400, output_tokens: 1, cache_creation_input_tokens: 0, cache_read_input_tokens: 0 },
      } }]]
      const blocks = s.tools && body.tool_choice?.type !== 'none'
        ? s.tools.map((t, i) => ({ start: { type: 'tool_use', id: `toolu_${api.requests.length}_${i}`, name: t.name, input: {} }, delta: { type: 'input_json_delta', partial_json: JSON.stringify(t.input) } }))
        : [{ start: { type: 'text', text: '' }, delta: { type: 'text_delta', text: s.text ?? 'Léonard de Vinci.' } }]
      blocks.forEach((b, index) => events.push(
        ['content_block_start', { index, content_block: b.start }],
        ['content_block_delta', { index, delta: b.delta }],
        ['content_block_stop', { index }],
      ))
      events.push(
        ['message_delta', { delta: { stop_reason: blocks[0].start.type === 'tool_use' ? 'tool_use' : 'end_turn', stop_sequence: null }, usage: { output_tokens: 30 } }],
        ['message_stop', {}],
      )
      const sse = (list: typeof events) => list.map(([type, data]) => `event: ${type}\ndata: ${JSON.stringify({ type, ...data })}\n\n`).join('')
      // Cut: the start of the answer arrives, then the connection ends without the rest.
      return new Response(sse(s.cut ? events.slice(0, 3) : events), { headers: { 'content-type': 'text/event-stream' } })
    },
  })
  api.url = `http://127.0.0.1:${server.port}`
  api.stop = () => server.stop(true)
  return api
}

/** The smallest thing that looks like a JPEG of this size to the token counter. */
export function jpeg(width: number, height: number): Uint8Array {
  return new Uint8Array([0xff, 0xd8, 0xff, 0xc0, 0x00, 0x11, 0x08, height >> 8, height & 255, width >> 8, width & 255, 0x03, 0, 0, 0, 0])
}
