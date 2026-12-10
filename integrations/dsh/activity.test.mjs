import test from 'node:test'
import assert from 'node:assert/strict'
import { connectActivity } from './activity.mjs'

test('tracks model phases and parallel failures without forwarding private content', async () => {
  const handlers = {}, packets = [], session = { id: 's' }
  connectActivity({ on: (key, fn) => { handlers[key] = fn } }, async p => packets.push(p), async () => {})
  const event = (type, data = {}) => handlers['session/event'](session, { type, data })
  const chunk = type => handlers['agent/assistant-stream']({
    agent: { session }, frame: { type: 'chunk', chunk: { type, text: 'private' } }
  })
  event('turn/start')
  chunk('reasoning-delta')
  chunk('text-delta')
  chunk('text-delta')
  chunk('reasoning-delta')
  event('tool/call', { callId: 'a', name: 'read' })
  event('tool/call', { callId: 'b', name: 'broski_focus' })
  event('tool/result', { message: { toolCallId: 'b', isError: true } })
  event('tool/result', { message: { toolCallId: 'a', isError: false } })
  event('turn/end')
  await new Promise(resolve => setImmediate(resolve))
  assert.deepEqual(packets.map(p => p.phase), ['start','model','model','tools','tools','toolError','tools','end'])
  assert.deepEqual(packets.slice(0,-1).map(p => p.thinking), [true,false,true,false,false,false,true])
  assert.deepEqual(packets[5].calls, { a: 'read' })
  assert.ok(!JSON.stringify(packets).includes('private'))
})
