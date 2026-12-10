import { randomUUID } from 'node:crypto'

export function connectActivity(ctx, request, preview) {
  // Keep a per-turn lease alive during long requests.
  const runs = new Map()
  function publish(run, phase) {
    const packet = { action: 'run', run: run.id, phase, thinking: run.thinking,
      calls: Object.fromEntries([...run.calls].filter(([, name]) => !name.startsWith('broski_'))) }
    run.pending = run.pending.then(() => request(packet)).catch(() => {})
  }
  // Forward phase changes only. Reasoning content stays inside the harness.
  ctx.on('agent/assistant-stream', ({ agent, frame }) => {
    const run = runs.get(agent.session.id)
    if (!run || run.calls.size || frame.type !== 'chunk') return
    const type = frame.chunk.type
    if (!['reasoning-delta', 'text-delta', 'tool-call-delta'].includes(type)) return
    const thinking = type === 'reasoning-delta'
    if (thinking === run.thinking) return
    run.thinking = thinking
    publish(run, 'model')
  }, { global: true })
  function finish(key) {
    const run = runs.get(key)
    if (!run) return
    clearInterval(run.timer)
    runs.delete(key)
    publish(run, 'end')
  }
  ctx.on('session/event', (session, event) => {
    const key = session.id
    if (event.type === 'turn/start') {
      finish(key)
      const run = { id: randomUUID(), thinking: true, calls: new Map(), inputs: new Map(), pending: Promise.resolve() }
      runs.set(key, run)
      publish(run, 'start')
      run.timer = setInterval(() => publish(run, 'heartbeat'), 15000)
      run.timer.unref()
      return
    }
    const run = runs.get(key)
    if (!run) return
    if (event.type === 'turn/end') return finish(key)
    if (event.type === 'tool/call') {
      const { callId, name, arguments: raw } = event.data
      if (['read','edit','write','apply_patch','str_replace_editor','web_search'].includes(name)) {
        let args = {}
        try { args = typeof raw === 'string' ? JSON.parse(raw) : raw ?? {} } catch {}
        run.inputs.set(callId, { name, args })
      }
      run.thinking = false
      run.calls.set(callId, name)
      publish(run, 'tools')
    }
    if (event.type === 'tool/result') {
      const id = event.data.message?.toolCallId
      const known = run.calls.delete(id)
      const failed = event.data.message?.isError === true
      if (known || failed) {
        run.thinking = run.calls.size === 0
        publish(run, failed ? 'toolError' : 'tools')
      }
      const call = run.inputs.get(id)
      run.inputs.delete(id)
      if (call) void preview(call, event.data).catch(() => {})
    }
  })
  ctx.on('dispose', () => { for (const key of runs.keys()) finish(key) })
}
