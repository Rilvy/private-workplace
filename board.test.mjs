import test from 'node:test'
import assert from 'node:assert/strict'
import { fresh, readBoard, group, changes, reviewState } from './board.mjs'

const captured = '2026-01-01T00:00:10.000Z'
const now = Date.parse(captured)
const ref = '1'.repeat(24)
const turn = '2'.repeat(24)
const pending = 'a'.repeat(24)
const task = (fields = {}) => ({
  ref, turn, project: 'demo', revision: 2, status: 'completed',
  updated: '2026-01-01T00:00:09.000Z', waiting: [], files: 1,
  checks: { passed: 2, failed: 0 }, ...fields
})
const snapshot = (row = {}, fields = {}) => ({
  format: 'pw-tasks/1', saved_at: captured, degraded: false, rows: [task(row)], ...fields
})
const board = (row, fields) => readBoard(snapshot(row, fields))
const review = value => reviewState(value, value.rows[0], now)

test('rebuilds only the public fields and detaches nested objects', () => {
  const input = snapshot({
    waiting: [pending, pending], payload: 'omit',
    checks: { passed: 2, failed: 0, output: 'omit' }
  }, { raw: 'omit' })
  const current = readBoard(input)
  input.rows[0].waiting.length = 0
  input.rows[0].checks.failed = 3
  assert.deepEqual(current, snapshot({ waiting: [pending] }))
  assert.throws(() => { current.rows[0].checks.failed = 1 }, TypeError)
  assert.throws(() => current.rows[0].waiting.pop(), TypeError)
  assert.throws(() => current.rows.pop(), TypeError)
})

test('rejects wrong formats, missing fields, sparse lists and excessive sizes', () => {
  for (const input of [null, {}, [], 'pw-tasks/1', snapshot({}, { format: 'other' }),
    snapshot({}, { degraded: 0 }), snapshot({}, { rows: null }),
    snapshot({}, { rows: Array(1) }), snapshot({}, { rows: Array(5001) }),
    snapshot({ waiting: Array(1) }), snapshot({ waiting: Array(100001).fill(pending) })]) {
    assert.throws(() => readBoard(input))
  }
  assert.deepEqual(readBoard(snapshot({}, { rows: [] })).rows, [])
})

test('rejects malformed fields without echoing payloads in errors', () => {
  for (const bad of [
    { ref: 'a'.repeat(23) }, { turn: 'B'.repeat(24) }, { project: 'omit/this' },
    { project: 'x'.repeat(49) }, { project: '' }, { revision: -1 }, { files: 0.5 },
    { status: 'accepted' }, { updated: '2026-02-30T12:00:00Z' }, { waiting: ['omit'] },
    { waiting: null }, { checks: null }, { checks: { passed: 2 } },
    { checks: { passed: '2', failed: 0 } },
    { checks: { passed: 0, failed: Number.MAX_SAFE_INTEGER + 1 } }
  ]) {
    assert.throws(() => board(bad), /^Error: Invalid (task row|pending reference)$/)
  }
})

test('timestamps must be real calendar dates with an explicit time zone', () => {
  for (const saved_at of [null, 0, '1', '2026-01-01', '2026-01-01T00:00:10',
    '2026-02-29T00:00:10Z', '2026-01-01T24:00:00Z', '2026-01-01T00:00:10Z extra']) {
    assert.equal(fresh({ saved_at }, now), false)
    assert.throws(() => board({}, { saved_at }), /Invalid task snapshot/)
  }
  assert.ok(fresh({ saved_at: '2026-01-01T01:00:10+01:00' }, now))
  assert.doesNotThrow(() => board({}, { saved_at: '2024-02-29T00:00:00Z' }))
})

test('freshness permits 5 s of clock skew and expires at precisely 25 s', () => {
  const value = board()
  for (const [delta, expected] of [[-5001, false], [-5000, true], [24999, true], [25000, false]]) {
    assert.equal(fresh(value, now + delta), expected)
    assert.equal(reviewState(value, value.rows[0], now + delta), expected ? 'needs_review' : 'stale')
  }
  for (const clock of [null, NaN, Infinity, String(now)]) assert.equal(fresh(value, clock), false)
})

test('duplicate references and rollbacks reject the whole read, preserving the baseline', () => {
  const previous = board()
  assert.throws(() => readBoard(snapshot({}, { rows: [task(), task({ turn: pending })] }), previous),
    /Duplicate task reference/)
  assert.throws(() => readBoard(snapshot({ revision: 3 },
    { saved_at: '2026-01-01T00:00:09.999Z' }), previous), /Older task snapshot/)
  assert.throws(() => readBoard(snapshot({ revision: 1 }, {
    saved_at: '2026-01-01T00:00:11.000Z'
  }), previous), /revision rollback/)
  assert.deepEqual(readBoard(snapshot(), previous), previous)
  assert.deepEqual(previous, snapshot())
})

test('original lane ordering and review precedence stay separate', () => {
  for (const status of ['starting', 'running', 'interrupting']) {
    assert.equal(group(task({ status })), 1)
    assert.equal(review(board({ status })), 'in_progress')
  }
  for (const status of ['failed', 'interrupted', 'recovery_required']) {
    assert.equal(group(task({ status })), 3)
    assert.equal(review(board({ status })), 'exception')
  }
  assert.equal(group(task({ status: 'awaiting_approval' })), 1)
  assert.equal(review(board({ status: 'awaiting_approval' })), 'awaiting_approval')
  assert.equal(group(task({ waiting: [pending] })), 0)
  assert.equal(review(board({ waiting: [pending] })), 'awaiting_approval')
  assert.equal(group(task()), 2)
})

test('a static result still needs human review, even with passing checks', () => {
  assert.equal(review(board()), 'needs_review')
  assert.equal(review(board({ checks: { passed: 0, failed: 0 } })), 'needs_review')
  assert.equal(review(board({ checks: { passed: 2, failed: 1 } })), 'checks_failed')
  const old = board()
  assert.equal(reviewState(board(), old.rows[0], now), 'stale')
})

test('degraded and stale snapshots cannot trigger change events', () => {
  const current = board()
  const previous = board({ status: 'running' })
  const uncertain = board({ waiting: [pending] }, { degraded: true })
  const older = board({ status: 'running' }, { saved_at: '2025-12-31T23:59:45Z' })
  assert.equal(review(uncertain), 'degraded')
  assert.equal(reviewState(uncertain, uncertain.rows[0], now + 25000), 'stale')
  assert.deepEqual(changes(uncertain, previous, now), [])
  assert.deepEqual(changes(current, uncertain, now), [])
  assert.deepEqual(changes(current, previous, now + 25000), [])
  assert.deepEqual(changes(current, older, now), [])
  assert.deepEqual(changes(current, board({ status: 'running', revision: 3 }), now), [])
  assert.deepEqual(changes(current, board({ status: 'running' },
    { saved_at: '2026-01-01T00:00:11Z' }), now), [])
})

test('first load and replay are silent, new outcomes and turns produce stable result keys', () => {
  const value = board()
  assert.deepEqual(changes(value, undefined, now), [])
  assert.deepEqual(changes(value, value, now), [])
  assert.deepEqual(changes(board({ revision: 3 }), value, now), [])
  for (const status of ['completed', 'failed', 'interrupted', 'recovery_required']) {
    assert.deepEqual(changes(board({ status }), board({ status: 'running' }), now),
      [{ kind: 'result', key: [ref, turn, status].join('-') }])
  }
  assert.deepEqual(changes(board({ turn: pending }), value, now),
    [{ kind: 'result', key: [ref, pending, 'completed'].join('-') }])
})

test('pending IDs are indicators only and postpone the result until cleared', () => {
  const previous = board({ status: 'running' })
  const waiting = board({ waiting: [pending, pending] })
  assert.deepEqual(changes(waiting, previous, now), [{ kind: 'approval', key: pending }])
  assert.deepEqual(changes(waiting, waiting, now), [])
  assert.deepEqual(changes(board(), waiting, now),
    [{ kind: 'result', key: [ref, turn, 'completed'].join('-') }])
  const awaiting = board({ status: 'awaiting_approval' })
  assert.deepEqual(changes(awaiting, previous, now), [])
})
