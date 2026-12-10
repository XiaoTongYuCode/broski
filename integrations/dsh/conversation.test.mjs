import test from 'node:test'
import assert from 'node:assert/strict'
import { connectConversation } from './conversation.mjs'

test('streams only public text, without repeating the assembled message', async () => {
  const handlers = {}, packets = []
  connectConversation({ on: (name, fn) => { handlers[name] = fn }, get: () => undefined }, async p => { packets.push(p) })
  const session = { id: 'demo' }
  const event = (type, data = {}) => handlers['session/event'](session, { type, data })
  event('turn/start')
  for (const [type, text] of [['reasoning-delta','private'], ['text-delta','你好'], ['tool-call-delta','private']]) {
    handlers['agent/assistant-stream']({ agent: { session }, frame: { type: 'chunk', chunk: { type, text } } })
  }
  event('assistant/message', { message: { content: [{ type: 'text', text: '你好' }] } })
  event('assistant/message', { message: { content: [{ type: 'reasoning', text: 'private' }, { type: 'text', text: '再见' }] } })
  event('turn/end')
  await new Promise(resolve => setImmediate(resolve))
  handlers.dispose()
  assert.equal(packets.map(p => p.text).join(''), '你好\n再见\n')
  assert.equal(packets.at(-1).final, true)
})
