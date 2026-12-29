// Offline extraction of the Private Workplace task board. See PROVENANCE.md.
const active = new Set(['starting', 'running', 'interrupting', 'awaiting_approval'])
const terminal = new Set(['completed', 'failed', 'interrupted', 'recovery_required'])
const hash = value => typeof value === 'string' && /^[a-f0-9]{24}$/.test(value)
const natural = value => Number.isSafeInteger(value) && value >= 0
const record = value => value !== null && typeof value === 'object' && !Array.isArray(value)

// An explicit offset keeps the same snapshot meaningful in different time zones.
// Date.parse alone can silently normalize impossible days into the next month.
const stamp = /^(\d{4}-\d\d-\d\d)T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,3})?(?:Z|[+-](?:[01]\d|2[0-3]):[0-5]\d)$/
function timestamp(value) {
  const match = typeof value === 'string' && stamp.exec(value)
  if (!match) return NaN
  const day = new Date(match[1] + 'T00:00:00Z')
  if (!Number.isFinite(day.getTime()) || day.toISOString().slice(0, 10) !== match[1]) return NaN
  return Date.parse(value)
}

export function fresh(state, now = Date.now()) {
  if (!Number.isFinite(now)) return false
  const age = now - timestamp(state?.saved_at)
  return age >= -5000 && age < 25000
}

// Input is a decoded JSON snapshot. Pass the last successful return value as prev.
// Build a new allowlisted tree so a bad row cannot partially update the baseline.
export function readBoard(input, prev) {
  const { format, saved_at, degraded, rows } = input ?? {}
  const saved = timestamp(saved_at)
  if (!record(input) || format !== 'pw-tasks/1' || !Number.isFinite(saved) ||
      typeof degraded !== 'boolean' || !Array.isArray(rows) || rows.length > 5000) {
    throw new Error('Invalid task snapshot')
  }
  if (prev && timestamp(prev.saved_at) > saved) throw new Error('Older task snapshot')

  const before = new Map((prev?.rows ?? []).map(row => [row.ref, row]))
  const seen = new Set()
  const clean = []
  let pendingCount = 0
  for (const row of rows) {
    const { ref, turn, project, revision, status, updated, waiting, files, checks } = row ?? {}
    if (!record(row) || !hash(ref) || !hash(turn) || !natural(revision) ||
        typeof project !== 'string' || !/^[a-zA-Z0-9_-]{1,48}$/.test(project) ||
        (!active.has(status) && !terminal.has(status)) || !Number.isFinite(timestamp(updated)) ||
        !Array.isArray(waiting) || !natural(files) || !record(checks) ||
        !natural(checks.passed) || !natural(checks.failed)) {
      throw new Error('Invalid task row')
    }
    if (seen.has(ref)) throw new Error('Duplicate task reference')
    seen.add(ref)
    if (before.get(ref)?.revision > revision) throw new Error('Task revision rollback')

    pendingCount += waiting.length
    if (pendingCount > 100000) throw new Error('Too many pending references')
    const ids = new Set()
    for (const id of waiting) {
      if (!hash(id)) throw new Error('Invalid pending reference')
      ids.add(id)
    }
    clean.push(Object.freeze({
      ref, turn, project, revision, status, updated,
      waiting: Object.freeze([...ids]),
      files,
      checks: Object.freeze({ passed: checks.passed, failed: checks.failed })
    }))
  }
  return Object.freeze({ format, saved_at, degraded, rows: Object.freeze(clean) })
}

export function group(row) {
  if (row.waiting.length) return 0
  if (active.has(row.status)) return 1
  return row.status === 'completed' ? 2 : 3
}

// Review is a display decision. There is deliberately no accepted state.
export function reviewState(board, row, now = Date.now()) {
  if (!fresh(board, now) || !board.rows?.includes(row)) return 'stale'
  if (board.degraded) return 'degraded'
  if (row.waiting.length || row.status === 'awaiting_approval') return 'awaiting_approval'
  if (active.has(row.status)) return 'in_progress'
  if (row.status !== 'completed') return 'exception'
  return row.checks.failed ? 'checks_failed' : 'needs_review'
}

// Both inputs are readBoard outputs. Events describe differences only.
// An approval key identifies pending work. It carries no authority to act.
export function changes(current, previous, now = Date.now()) {
  if (!fresh(current, now) || !fresh(previous, now) || current.degraded || previous.degraded ||
      timestamp(current.saved_at) < timestamp(previous.saved_at)) return []

  const before = new Map(previous.rows.map(row => [row.ref, row]))
  const emitted = new Set()
  const events = []
  for (const row of current.rows) {
    const old = before.get(row.ref)
    if (old?.revision > row.revision) return []
    const pending = new Set(old?.waiting)
    for (const id of row.waiting) {
      if (!pending.has(id) && !emitted.has(id)) {
        events.push({ key: id, kind: 'approval' })
        emitted.add(id)
      }
    }
    if (row.waiting.length || !terminal.has(row.status)) continue
    if (!old || old.turn !== row.turn || old.status !== row.status || old.waiting.length) {
      events.push({ key: [row.ref, row.turn, row.status].join('-'), kind: 'result' })
    }
  }
  return events
}
