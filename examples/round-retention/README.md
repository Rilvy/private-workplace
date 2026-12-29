# Round Retention Lab

> **Not yet reviewed by a human · 暂未经过人工审阅**

Should a summarizer split a conversation while a tool is answering? This small Node.js lab isolates one policy with role letters alone. No chat content is needed. `U` opens a user turn, `A` marks an assistant message and `T` marks a tool event.

```sh
node --test retention.test.mjs
node grid.mjs
```

On Node 24.24.0 the seven examples pass. The grid prints `{"checked":39360,"nonempty":1966}`. It enumerates every role string of length zero through seven, three history settings and four message limits. The algorithm records user-start indices and completion flags. An independent checker groups the same role strings with a pattern. Every cut must preserve order and keep the entire input recoverable.

## Why a batch can stay empty

A complete round includes an assistant reply. Protect the requested number of recent complete rounds and the last unanswered user round. Summarize only the contiguous prefix of complete rounds that fits. For `UAUTUAUA`, keeping one complete round produces `UA` and retains `UTUAUA`. The unanswered second round blocks the prefix, even though two later rounds are complete.

The tested policy keeps the whole stream when no protected anchor exists. In particular, setting the history count to zero with a complete final turn can leave all messages in place. A 501-message first round never fits a cap of 500. These are counterexamples to any guarantee of progress. The policy counts messages, not tokens. The test assumes ordered, visible inputs. It cannot predict retrieval quality, compression accuracy or model behavior.

## Scope

Rilvy chose to expose a reproducible context-management example. AI assistance examined the earlier implementation, rewrote its cut rules over role symbols, built the grid and prepared this explanation. The release contains no production snapshot or research records. In a private comparison, both cuts matched the selected reference functions over the same 39,360 synthetic inputs. Only the new implementation and its independent oracle can be rerun from this repository. The comparison is finite. Next work should compare bounded carry-over against a separate policy for very long open turns.

Only Node built-ins are used. Tested on Linux. See [MIT license](LICENSE), [security](SECURITY.md) and [contributing](CONTRIBUTING.md).
