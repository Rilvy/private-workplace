# Receipt Mailbox

> **Not yet reviewed by a human · 暂未经过人工审阅**
> Use a new, empty, app-owned directory with synthetic files. On Apple platforms the store marks its directory as excluded from backup. A matching receipt allows removal of the sender’s copy.

A local Swift package for a sender that must keep an offline capture until a receiver acknowledges saving it. The sample transfers fixed bytes through two test directories. It records no audio and uses no device connection.

## Run

Use Swift 5.9+ on macOS 13+ or Linux. On Linux, provide OpenSSL 3 development headers and libcrypto, for example the Debian package `libssl-dev`, and pkg-config. The Apple path uses CryptoKit. No Swift package downloads or accounts are needed.

```sh
swift test -j 2
swift test --filter MailboxCoreTests.testLostAckRetransmitsAndImporterReplaysReceipt
```

On Linux x86-64 with Swift 6.1.2 and OpenSSL 3.5.10, 25 XCTest cases passed. In the highlighted example a receiver commits a copy, the first receipt is lost and the sender restarts. After a timeout the same capture is transferred again. The receiver returns the original receipt. One inbox entry remains, and only then is the sender's copy removed.

## Storage contract

- Give each store a new, private, app-owned directory and one writer. InboxAudio and OutboxAudio are distinct subdirectories. This version has no migration for legacy layouts. Never point it at a production folder or an existing recording library.
- The sender seals a bounded file with an ID and digest, stores a send attempt, then waits for a matching receipt. A failure can delay retries. Disabling automatic transfer keeps manual retry available.
- The receiver validates size and digest before import, copies to a temporary path, checks the copied bytes and writes the manifest before returning success. A deleted entry retains a tombstone. A restart will not sweep unfamiliar staging files.
- The test adapter assumes a trusted sender and receiver. SHA-256 checks content consistency. It provides no proof of sender identity. Manifests and receipts need authenticated transport before any real deployment.
- The limit is 2,048 records per store. This includes tombstones. Abandoned staging files after a crash can consume quota. This demo assumes an exclusive directory, serialized capture creation and stable files. It does not test hostile concurrent filesystem changes, disk failure or hard power loss.

### Regression evidence

The original isolated implementation failed three added cases. A shared root could lose the recipient's file. An early receipt could confirm an unfinished recording. Startup cleanup could remove unrelated directories. Further review caught a success receipt carrying a storage failure. The receiver and sender now reject inconsistent receipts, and tests also reject symlink inputs. Creation and import reject invalid dates before writing a record or copying its contents. Reproduce with `swift test`. Next work is a crash-injection harness between copy, manifest write and acknowledgement.

This package excludes watchOS capture, phone UI, signing, WatchConnectivity, transcription and remote delivery. Its Apple code path is unverified in this release. See [provenance](THIRD_PARTY.md), [security](SECURITY.md) and [license](LICENSE).
