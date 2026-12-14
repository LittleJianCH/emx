// session.test.ts --- backend-independent session state transitions.
import './fixtures/environment.ts'
import assert from 'node:assert/strict'
import test from 'node:test'
import { Session } from '../../emx/daemon/session.ts'
import { limitChildMode } from '../../emx/daemon/modes.ts'

test('child mode preserves Guardian in either automatic pairing and caps later settings', async () => {
  assert.equal(limitChildMode('auto', 'guardian'), 'guardian')
  assert.equal(limitChildMode('guardian', 'auto'), 'guardian')
  assert.equal(limitChildMode('ask', 'guardian'), 'ask')
  assert.equal(limitChildMode('edits', 'full'), 'edits')
  assert.equal(limitChildMode('full', 'unknown'), 'plan')
  assert.equal(limitChildMode('unknown', 'full'), 'plan')
  const s = new Session({ id: 'child', agent: 'echo', root: '', info: { parent: 'parent' }, settings: { mode: 'guardian' } })
  await s.configure({ mode: 'plan' })
  assert.equal(s.settings.mode, 'plan')
  await s.configure({ mode: 'full' })
  assert.equal(s.settings.mode, 'guardian')
  await s.stop()
})

test('only supported adapters can return one Guardian correction per turn', async () => {
  for (const agent of ['claude', 'pi', 'codex', 'agy', 'dsh']) {
    const s = new Session({ id: agent, agent, root: '', settings: { mode: agent === 'pi' ? 'auto' : 'guardian' },
      review: async () => ({ decision: 'revise', reason: 'Narrow the change' }) })
    const ask = () => s.ask({ type: 'approval', choices: ['allow', 'deny'] })
    const supported = agent === 'claude' || agent === 'pi'
    try {
      s.setStatus('running')
      if (supported) assert.deepEqual(await ask(), { choice: 'deny', revise: 'Narrow the change' })
      const human = ask()
      await new Promise((resolve) => setImmediate(resolve))
      const { ask: pending } = [...s.asks.values()][0]
      assert.ok(pending.type === 'approval' && pending.description?.includes('Narrow the change'))
      s.answer(pending.id, { choice: 'deny' })
      assert.deepEqual(await human, { choice: 'deny' })
      s.setStatus('idle')
      s.setStatus('running')
      if (supported) assert.deepEqual(await ask(), { choice: 'deny', revise: 'Narrow the change' })
    } finally { await s.stop() }
  }
})

test('reviewer startup errors trigger human approval without denying or approving the tool', async () => {
  const s = new Session({ id: 'guardian-error', agent: 'pi', root: '', settings: { mode: 'guardian' },
    review: async () => { throw new Error('worker unavailable') } })
  const answer = s.ask({ type: 'approval', choices: ['allow', 'deny'] })
  await new Promise((resolve) => setImmediate(resolve))
  const { ask } = [...s.asks.values()][0]
  assert.ok(ask.type === 'approval' && ask.description?.includes('worker unavailable'))
  s.answer(ask.id, { choice: 'allow' })
  assert.deepEqual(await answer, { choice: 'allow' })
  await s.stop()
})

test('setStatus ignores repeated states without advancing events or notifying listeners', () => {
  let changes = 0
  let notifications = 0
  const session = new Session({ id: 'test', agent: 'echo', root: '',
    onChange: () => { changes++ } })
  session.notify = () => { notifications++ }
  for (const status of ['starting', 'running', 'running', 'idle', 'idle', 'exited', 'exited'] as const) {
    session.setStatus(status)
  }
  assert.equal(session.seq, 3)
  assert.equal(changes, 3)
  assert.equal(notifications, 3)
  assert.deepEqual(session.log.map((event) => event.type === 'status' && event.status),
    ['running', 'idle', 'exited'])
})

test('idle sessions hibernate and resume while children and pending asks keep their process', async () => {
  const { setTimeout: delay } = await import('node:timers/promises')
  let released = 0
  const session = new Session({ id: 'hibernate', agent: 'echo', root: '', hibernateAfter: () => 0.03,
    onClose: () => { released++ } })
  const child = new Session({ id: 'child', agent: 'echo', root: '', info: { parent: 'hibernate' }, hibernateAfter: () => 0.03 })
  const asking = new Session({ id: 'asking', agent: 'echo', root: '', hibernateAfter: () => 0.03 })
  try {
    await Promise.all([session.start(), child.start(), asking.start()])
    const ask = asking.ask({ type: 'approval', choices: ['allow', 'deny'] })
    await delay(80)
    assert.equal(session.backend.alive(), false)
    assert.equal(released, 1)
    assert.equal(session.status, 'idle')
    assert.equal(child.backend.alive(), true)
    assert.equal(asking.backend.alive(), true)
    session.send('resume')
    await delay(5)
    assert.equal(session.backend.alive(), true)
    assert.ok(session.blocks.some((b) => b.type === 'text' && b.text === 'echo: resume'))
    asking.answer([...asking.asks.keys()][0], { choice: 'allow' }); await ask
    await delay(80)
    assert.equal(asking.backend.alive(), false)
  } finally { await Promise.all([session.stop(), child.stop(), asking.stop()]) }
})

test('queued mailbox metadata survives persistence and repeated user echoes cannot reveal hidden notes', async () => {
  const s = new Session({ id: 'mail', agent: 'echo', root: '' })
  await s.start(); s.setStatus('running')
  s.sendMessage('visible', '@child', 'hidden note', 'mail-block')
  const restored = new Session({ id: 'mail', agent: 'echo', root: '', restored: true, transcript: s.transcript() })
  try {
    await restored.start()
    await new Promise((resolve) => setImmediate(resolve))
    assert.deepEqual(restored.index.get('mail-block'), { id: 'mail-block', type: 'user', text: 'visible', origin: '@child' })
    restored.addBlock({ id: 'mail-block', type: 'user', text: 'visible\n\nhidden note' })
    restored.update('mail-block', { text: 'visible\n\nhidden note' })
    assert.equal((restored.index.get('mail-block') as any).text, 'visible')
  } finally { await s.stop(); await restored.stop() }
})

test('an editor message shows its display text, also after persistence, never its hidden note', async () => {
  const s = new Session({ id: 'display', agent: 'echo', root: '' })
  await s.start()
  s.send('原子审查 main → feature\n\nhidden note', undefined, 'display-block', { text: '原子审查 main → feature' })
  await new Promise((resolve) => setImmediate(resolve))
  const restored = new Session({ id: 'display', agent: 'echo', root: '', restored: true, transcript: s.transcript() })
  try {
    assert.equal((s.index.get('display-block') as any).text, '原子审查 main → feature')
    assert.equal((s.index.get('display-block') as any).origin, undefined)
    await restored.start()
    restored.addBlock({ id: 'display-block', type: 'user', text: '原子审查 main → feature\n\nhidden note' })
    restored.update('display-block', { text: '原子审查 main → feature\n\nhidden note' })
    assert.equal((restored.index.get('display-block') as any).text, '原子审查 main → feature')
  } finally { await s.stop(); await restored.stop() }
})
