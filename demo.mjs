import { changes, readBoard, reviewState } from './board.mjs'

// This synthetic row matches the Bridge example. Replay at the time of capture.
const snapshot = {
  format: 'pw-tasks/1',
  saved_at: '2026-01-01T00:00:10.000Z',
  degraded: false,
  rows: [{
    ref: '1'.repeat(24),
    turn: '2'.repeat(24),
    project: 'demo',
    revision: 2,
    status: 'completed',
    updated: '2026-01-01T00:00:09.000Z',
    waiting: [],
    files: 1,
    checks: { passed: 2, failed: 0 }
  }]
}

const previous = readBoard({
  ...snapshot,
  saved_at: '2026-01-01T00:00:08.000Z',
  rows: [{
    ...snapshot.rows[0],
    updated: '2026-01-01T00:00:07.000Z',
    revision: 1,
    status: 'running',
    files: 0,
    checks: { passed: 0, failed: 0 }
  }]
})
const board = readBoard(snapshot, previous)
const [row] = board.rows
const now = Date.parse(board.saved_at)

console.log(JSON.stringify({
  project: row.project,
  status: row.status,
  checks: row.checks,
  changes: changes(board, previous, now).map(event => event.kind),
  at_capture: reviewState(board, row, now),
  after_25_seconds: reviewState(board, row, now + 25000)
}, null, 2))
