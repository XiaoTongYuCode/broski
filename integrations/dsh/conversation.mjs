import { randomUUID } from 'node:crypto'

// One conversation per Web host. Never route microphone input to an unrelated
// browser tab or to a CLI task just because it was the last session to run.
export function connectConversation(ctx, request) {
  let sessionId, disposed = false, polling = false
  const client = randomUUID()
  const streams = new Map()
  let pending = Promise.resolve()
  function send(packet) {
    pending = pending.then(() => request(packet)).catch(() => {})
  }
  function flush(stream, final = false) {
    clearTimeout(stream.timer)
    stream.timer = undefined
    if (stream.delta || final) send({ action: 'caption', run: stream.id, text: stream.delta, final })
    stream.delta = ''
  }
  ctx.on('agent/assistant-stream', ({ agent, frame }) => {
    const stream = streams.get(agent.session.id)
    if (!stream || frame.type !== 'chunk' || frame.chunk.type !== 'text-delta') return
    stream.delta += frame.chunk.text
    stream.streamed = true
    stream.timer ??= setTimeout(() => flush(stream), 90)
  }, { global: true })
  ctx.on('session/event', (session, event) => {
    const key = session.id
    if (event.type === 'turn/start') {
      const old = streams.get(key)
      if (old) clearTimeout(old.timer)
      streams.set(key, { id: randomUUID(), delta: '', streamed: false })
    }
    const stream = streams.get(key)
    if (!stream) return
    if (event.type === 'assistant/message') {
      if (!stream.streamed) {
        stream.delta += (event.data.message.content ?? []).filter(p => p.type === 'text').map(p => p.text).join('\n')
      }
      stream.delta += '\n'
      flush(stream)
      stream.streamed = false
    }
    if (event.type === 'turn/end') {
      if (['blocked','error','interrupted'].includes(event.data.reason?.kind)) {
        stream.delta += '\n本轮未完成，请在 DSH 查看详情。'
      }
      flush(stream, true)
      streams.delete(key)
    }
  })

  async function poll() {
    if (disposed || polling) return
    polling = true
    try {
      const controller = ctx.get('sessionController')
      if (!controller) return
      const { command } = await request({ action: 'voicePoll', client, busy: streams.has(sessionId) })
      if (!command || disposed) return
      let error
      try {
        if (command.cancel) {
          if (sessionId) await controller.cancel({ sessionId })
        } else {
          if (!sessionId) {
            const workspaces = ctx.get('workspaceRegistry')?.list() ?? []
            const workspace = workspaces.find(w => w.path === process.cwd()) ?? (workspaces.length === 1 ? workspaces[0] : undefined)
            const created = await controller.create({ sessionId: randomUUID(), ...(workspace ? { workspaceId: workspace.id } : {}) })
            sessionId = created.sessionId
          }
          await controller.prompt({
            sessionId, requestId: command.id, mode: 'queue',
            content: [{ type: 'text', text: command.text }]
          }, new AbortController().signal)
        }
      } catch (e) {
        error = 'DSH 未接收，请检查会话、模型和权限后重试。'
        ctx.logger?.warn?.('Broski voice admission failed: ' + (e.code ?? e.name))
      }
      await request({ action: 'voiceAck', client, id: command.id, error })
    } catch { /* Broski can be closed or local control disabled. */ }
    finally { polling = false }
  }
  const timer = setInterval(poll, 650)
  timer.unref()
  ctx.on('dispose', () => {
    disposed = true
    clearInterval(timer)
    for (const stream of streams.values()) clearTimeout(stream.timer)
    streams.clear()
  })
}
