import XCTest
import Foundation
@testable import MailboxCore

final class MailboxCoreTests: XCTestCase {
    private var root: URL!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("mailbox-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func outbox() throws -> OutboxStore { try OutboxStore(root: root.appendingPathComponent("Watch")) }
    private func inbox() throws -> InboxStore { try InboxStore(root: root.appendingPathComponent("Phone")) }
    private func recorded(_ store: OutboxStore) throws -> Capture {
        let capture = try store.begin(now: now)
        // Transport/storage tests deliberately use fixed bytes; no claim of a valid AAC codec.
        try Data("synthetic-audio-fixture".utf8).write(to: store.url(for: capture))
        try store.finish(capture.id, duration: 2)
        return try XCTUnwrap(store.captures.first { $0.id == capture.id })
    }

    func testBackoffIsBoundedAndExponential() {
        XCTAssertEqual((1...8).map { RetryPolicy.delay(attempt: $0) }, [5, 10, 20, 40, 80, 160, 300, 300])
        XCTAssertEqual(RetryPolicy.delay(attempt: 0), 5)
        XCTAssertEqual(RetryPolicy.delay(attempt: Int.max), 300)
    }

    func testQueueTransitionsAndRestartKeepIdentity() throws {
        let store = try outbox(); let capture = try recorded(store)
        XCTAssertEqual(capture.state, .queued)
        let sending = try store.markSending(capture.id, now: now)
        XCTAssertEqual(sending.state, .sending); XCTAssertEqual(sending.attemptCount, 1)
        let reopened = try outbox()
        XCTAssertEqual(reopened.captures.first?.id, capture.id)
        XCTAssertEqual(reopened.captures.first?.envelope.createdAt, now)
        XCTAssertEqual(reopened.captures.first?.lastAttemptAt, now)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.url(for: sending).path))
    }

    func testFailureSchedulesRetryWithoutChangingID() throws {
        let store = try outbox(); let capture = try recorded(store)
        _ = try store.markSending(capture.id, now: now)
        try store.fail(capture.id, reason: .transferFailed, now: now)
        XCTAssertEqual(store.captures.first?.state, .failed)
        XCTAssertEqual(store.captures.first?.nextAttemptAt, now.addingTimeInterval(5))
        XCTAssertTrue(store.ready(outstanding: [], now: now).isEmpty)
        XCTAssertEqual(store.ready(outstanding: [], now: now.addingTimeInterval(5)).first?.id, capture.id)
    }

    func testAutoOffPersistsButManualRetryIsAllowed() throws {
        let store = try outbox(); let capture = try recorded(store)
        try store.setAutomatic(false)
        let reopened = try outbox()
        XCTAssertFalse(reopened.automatic)
        XCTAssertTrue(reopened.ready(outstanding: [], now: now).isEmpty)
        XCTAssertEqual(reopened.ready(outstanding: [], manual: capture.id, now: now).count, 1)
    }

    func testOutstandingSystemTransferIsNotDuplicated() throws {
        let store = try outbox(); let capture = try recorded(store)
        _ = try store.markSending(capture.id, now: now)
        try store.reconcile(outstanding: [capture.id], now: now.addingTimeInterval(1000))
        XCTAssertEqual(store.captures.first?.state, .sending)
        XCTAssertTrue(store.ready(outstanding: [capture.id], manual: capture.id, now: now).isEmpty)
    }

    func testLostAckRetransmitsAndImporterReplaysReceipt() throws {
        let watch = try outbox(); let phone = try inbox(); let capture = try recorded(watch)
        _ = try watch.markSending(capture.id, now: now)
        let first = try phone.importFile(watch.url(for: capture), envelope: capture.envelope, now: now)
        // Deliberately drop first ACK, then simulate no outstanding OS transfer after restart.
        let reopened = try outbox()
        try reopened.reconcile(outstanding: [], now: now.addingTimeInterval(121))
        XCTAssertEqual(reopened.captures.first?.state, .failed)
        let retryAt = now.addingTimeInterval(126)
        XCTAssertEqual(reopened.ready(outstanding: [], now: retryAt).count, 1)
        _ = try reopened.markSending(capture.id, now: retryAt)
        let second = try phone.importFile(reopened.url(for: capture), envelope: capture.envelope, now: retryAt)
        XCTAssertEqual(first, second); XCTAssertEqual(phone.entries.count, 1)
        try reopened.accept(second, now: retryAt)
        XCTAssertEqual(reopened.captures.first?.state, .synced)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.url(for: capture).path))
    }

    func testFailureAckDoesNotDeleteAudio() throws {
        let store = try outbox(); let capture = try recorded(store)
        _ = try store.markSending(capture.id, now: now)
        try store.accept(Receipt(envelope: capture.envelope, success: false, error: .storageUnavailable), now: now)
        XCTAssertEqual(store.captures.first?.state, .failed)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: capture).path))
    }

    func testWrongChecksumAckCannotDeleteAudio() throws {
        let store = try outbox(); let capture = try recorded(store)
        _ = try store.markSending(capture.id, now: now)
        var changed = capture.envelope; changed.checksum = String(repeating: "0", count: 64)
        try store.accept(Receipt(envelope: changed, success: true))
        XCTAssertEqual(store.captures.first?.state, .sending)
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.url(for: capture).path))
    }

    func testNonRetryableFailureRequiresManualRetry() throws {
        let store = try outbox(); let capture = try recorded(store)
        _ = try store.markSending(capture.id, now: now)
        try store.accept(Receipt(envelope: capture.envelope, success: false,
                                 error: .identifierConflict, retryable: false), now: now)
        XCTAssertTrue(store.ready(outstanding: [], now: now.addingTimeInterval(1000)).isEmpty)
        try store.retry(capture.id)
        XCTAssertEqual(store.ready(outstanding: [], manual: capture.id, now: now).count, 1)
    }

    func testMissingFileFailsBeforeSending() throws {
        let store = try outbox(); let capture = try recorded(store)
        try FileManager.default.removeItem(at: store.url(for: capture))
        XCTAssertThrowsError(try store.markSending(capture.id)) { XCTAssertEqual($0 as? MailboxError, .missingAudio) }
        XCTAssertEqual(store.captures.first?.attemptCount, 0)
    }

    func testInterruptedRecordingIsNotAutomaticallySent() throws {
        let store = try outbox(); _ = try store.begin(now: now)
        let reopened = try outbox(); try reopened.reconcile(outstanding: [], now: now)
        XCTAssertEqual(reopened.captures.first?.lastError, MailboxError.interruptedRecording.rawValue)
        XCTAssertTrue(reopened.ready(outstanding: [], now: now.addingTimeInterval(9999)).isEmpty)
    }

    func testDuplicateImportAcrossRestartHasOneEntryAndStableReceipt() throws {
        let store = try outbox(); let capture = try recorded(store); let phone = try inbox()
        let receipt = try phone.importFile(store.url(for: capture), envelope: capture.envelope, now: now)
        let reopened = try inbox()
        XCTAssertEqual(try reopened.importFile(store.url(for: capture), envelope: capture.envelope), receipt)
        XCTAssertEqual(reopened.entries.count, 1)
        XCTAssertEqual(reopened.entries.first?.delivery, .notConfigured)
    }

    func testSameIdentifierDifferentMetadataRejected() throws {
        let store = try outbox(); let capture = try recorded(store); let phone = try inbox()
        _ = try phone.importFile(store.url(for: capture), envelope: capture.envelope)
        var changed = capture.envelope; changed.duration = 3
        XCTAssertThrowsError(try phone.importFile(store.url(for: capture), envelope: changed)) {
            XCTAssertEqual($0 as? MailboxError, .identifierConflict)
        }
        XCTAssertEqual(phone.entries.count, 1)
    }

    func testPhoneDeletionTombstonePreventsResurrection() throws {
        let store = try outbox(); let capture = try recorded(store); let phone = try inbox()
        let receipt = try phone.importFile(store.url(for: capture), envelope: capture.envelope)
        try phone.delete(capture.id)
        let reopened = try inbox()
        XCTAssertEqual(try reopened.importFile(store.url(for: capture), envelope: capture.envelope), receipt)
        XCTAssertTrue(try XCTUnwrap(reopened.entries.first).deleted)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.url(for: try XCTUnwrap(reopened.entries.first)).path))
    }

    func testWatchDeletionKeepsTombstoneAndIgnoresLateAck() throws {
        let store = try outbox(); let capture = try recorded(store)
        try store.delete(capture.id)
        try store.accept(Receipt(envelope: capture.envelope, success: true))
        XCTAssertEqual(store.captures.first?.state, .cancelled)
        XCTAssertTrue(store.ready(outstanding: [], now: now).isEmpty)
    }

    func testInvalidChecksumAndTraversalAreRejected() throws {
        let store = try outbox(); let capture = try recorded(store); let phone = try inbox()
        var metadata = capture.envelope.metadata; metadata["fileName"] = "../outside.m4a"
        XCTAssertThrowsError(try Envelope(metadata: metadata))
        var changed = capture.envelope; changed.checksum = String(repeating: "0", count: 64)
        XCTAssertThrowsError(try phone.importFile(store.url(for: capture), envelope: changed)) {
            XCTAssertEqual($0 as? MailboxError, .checksumMismatch)
        }
        XCTAssertTrue(phone.entries.isEmpty)
    }

    func testMetadataAndReceiptRoundTrip() throws {
        let store = try outbox(); let capture = try recorded(store)
        XCTAssertEqual(try Envelope(metadata: capture.envelope.metadata), capture.envelope)
        let receipt = Receipt(envelope: capture.envelope, success: true, now: now)
        XCTAssertEqual(try Receipt(userInfo: receipt.userInfo), receipt)
    }

    func testCorruptDocumentFailsClosed() throws {
        _ = try outbox()
        try Data("not-json".utf8).write(to: root.appendingPathComponent("Watch/outbox.json"))
        XCTAssertThrowsError(try outbox())
    }

    func testNoAcknowledgementBeforeFirstSend() throws {
        let sender = try outbox()
        let capture = try sender.begin()
        try Data("sample".utf8).write(to: sender.url(for: capture))
        try sender.accept(Receipt(envelope: capture.envelope, success: true))
        XCTAssertEqual(sender.captures.first?.state, .recording)
        try sender.finish(capture.id, duration: 3)
        let ready = try XCTUnwrap(sender.captures.first)
        try sender.accept(Receipt(envelope: ready.envelope, success: true))
        XCTAssertEqual(sender.captures.first?.state, .queued)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sender.url(for: ready).path))
    }

    func testInvalidDatesCannotPoisonStorage() throws {
        let sender = try outbox()
        let receiver = try inbox()
        let invalidDates = [Date(timeIntervalSince1970: -1), Date(timeIntervalSince1970: .infinity)]
        for invalid in invalidDates {
            XCTAssertThrowsError(try sender.begin(now: invalid))
        }
        XCTAssertTrue(try outbox().captures.isEmpty)
        let capture = try recorded(sender)
        let sent = try sender.markSending(capture.id)
        for invalid in invalidDates {
            XCTAssertThrowsError(try receiver.importFile(sender.url(for: sent), envelope: sent.envelope, now: invalid))
        }
        XCTAssertTrue(try inbox().entries.isEmpty)
        let directory = root.appendingPathComponent("Phone/InboxAudio")
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        let receipt = try receiver.importFile(sender.url(for: sent), envelope: sent.envelope, now: now)
        XCTAssertTrue(receipt.success)
        XCTAssertEqual(try inbox().entries.count, 1)
    }

    func testContradictorySuccessCannotDeleteSource() throws {
        let sender = try outbox()
        let capture = try recorded(sender)
        let sent = try sender.markSending(capture.id)
        let bad = Receipt(envelope: sent.envelope, success: true, error: .storageUnavailable)
        try sender.accept(bad)
        XCTAssertEqual(sender.captures.first?.state, .sending)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sender.url(for: sent).path))
        XCTAssertThrowsError(try Receipt(userInfo: bad.userInfo))
        var wire = Receipt(envelope: sent.envelope, success: true).userInfo
        wire["error"] = "unrecognized"
        XCTAssertThrowsError(try Receipt(userInfo: wire))
        wire.removeValue(forKey: "error")
        wire["retryable"] = true
        XCTAssertThrowsError(try Receipt(userInfo: wire))
    }

    func testSameRootPreservesRecipientBytesOnAck() throws {
        let sender = try OutboxStore(root: root)
        let receiver = try InboxStore(root: root)
        let capture = try recorded(sender)
        _ = try sender.markSending(capture.id)
        let result = try receiver.importFile(sender.url(for: capture), envelope: capture.envelope)
        try sender.accept(result)
        let path = receiver.url(for: try XCTUnwrap(receiver.entries.first))
        XCTAssertNotEqual(sender.url(for: capture), path)
        XCTAssertEqual(try Data(contentsOf: path), Data("synthetic-audio-fixture".utf8))
    }

    func testStartupIgnoresUnknownStagingDirectory() throws {
        _ = try InboxStore(root: root)
        let dir = root.appendingPathComponent("InboxAudio/staging-sample.part")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        _ = try InboxStore(root: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path))
    }

    func testLinkIsNotARecording() throws {
        let sender = try outbox()
        let capture = try sender.begin()
        let file = root.appendingPathComponent("dummy")
        try Data("dummy".utf8).write(to: file)
        try FileManager.default.createSymbolicLink(at: sender.url(for: capture), withDestinationURL: file)
        XCTAssertThrowsError(try sender.finish(capture.id, duration: 1))
        XCTAssertEqual(try Data(contentsOf: file), Data("dummy".utf8))
    }
}
