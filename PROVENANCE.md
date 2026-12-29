# Private Workplace task board

## Source

This module adapts the existing frontend logic in `src/workbench/board.js`.
Its companion view, `src/workbench/Tasks.jsx`, explains how the original
interface separated task completion from human review.

The extraction keeps the `pw-tasks/1` field projection, the 5,000-row limit,
duplicate and rollback checks, and the names of four original functions.
`fresh` permits five seconds of clock skew and expires a snapshot at 25 seconds.
`readBoard` validates the next snapshot against the last one. `group` orders
tasks by pending requests, active work, completed work and exceptions.
`changes` compares pending IDs and terminal outcomes by task and turn.

## Changes for this edition

AI assistance was used to extract and revise the module, write the tests
and synthetic replay, and document the differences. The new code requires
zoned timestamps with at most millisecond precision, freezes the projected
data, and limits pending references to 100,000 per snapshot. Change detection
requires two fresh, non-degraded snapshots, reports a pending ID once per
comparison and defers a terminal event while a request is pending.

The new `reviewState` helper returns a display label. The replay fixes the
clock at capture time so the same completed task can be inspected before
and after expiry. Passing checks still leave the result for human review.

## Scope

The example contains synthetic data only. It omits the original file reader,
system notifications, project records and connected services. Events are
in-memory descriptions. This code cannot grant approval, execute tasks or
record acceptance. The tests cover the extracted logic only.
