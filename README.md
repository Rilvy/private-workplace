# Private Workplace

> **Not yet reviewed by a human · 暂未经过人工审阅**

An offline review of how a workbench presents agent tasks. The underlying project also includes memory and cross-device workflows. This edition focuses on the handoff from a task report to a human reviewer.

## Try a stale report

Open [task-board.html](task-board.html) directly in a browser. The task has finished with two checks passing. Choose **Advance 25 s**. The snapshot now lacks current evidence. Choose **Reset** and try **Storage fault**. The report can be recent even when persistence is uncertain.

The page runs entirely on synthetic snapshots. It has no login, storage, file picker, server, device connection or ability to approve or dispatch work. It uses the same review functions as [board.mjs](board.mjs).

## Run the core

Use Node.js 20 or newer. No package installation is needed.

~~~sh
node demo.mjs
node --test *.test.mjs
~~~

The reader projects explicit fields from a versioned task snapshot, checks revisions and keeps job state separate from evidence freshness. A completed task still requires review. The display clock is fixed so a downloaded example remains reproducible. The imported snapshot format retains the earlier version marker for compatibility. The original producer and the complete workbench are outside this release.

## Supporting examples

| Example | What to try | Limit |
| --- | --- | --- |
| [Round retention](examples/round-retention/README.md) | Run the role-sequence grid to find cases where a summarizer cannot advance. | Only role letters and counts are used. No retrieval, model or conversation is included. |
| [Receipt mailbox](examples/receipt-mailbox/README.md) | Lose a receipt after an import and restart the sender. Check the inbox count after a retry. | A companion example extracted from a separate watch project. It uses a local Swift package and fixed bytes. No watch transfer or live integration is claimed. |

Each example runs on its own. The full memory store, personal messages, device adapters, operation credentials and original deployment stay private. Further work should test delayed snapshots under clock changes and evaluate review decisions with independent observations.

See [project history](PROVENANCE.md), [dependencies](THIRD_PARTY.md), [contributing](CONTRIBUTING.md), [security](SECURITY.md) and the [MIT license](LICENSE).
