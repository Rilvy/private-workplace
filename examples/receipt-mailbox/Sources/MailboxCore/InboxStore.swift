import Foundation

public enum DeliveryState: String, Codable { case notConfigured }

public protocol DeliverySink {
    // Future authenticated adapters must support captureID as an idempotency key.
    // An HTTP acceptance is not proof of a transcript or downstream delivery.
    func enqueue(_ envelope: Envelope) -> DeliveryState
}

public struct LocalInboxSink: DeliverySink {
    public init() {}
    public func enqueue(_ envelope: Envelope) -> DeliveryState { .notConfigured }
}

public struct InboxEntry: Codable, Identifiable {
    public var id: UUID { envelope.captureID }
    public let envelope: Envelope
    public let receipt: Receipt
    public var deleted = false
    public var delivery: DeliveryState = .notConfigured
    public var transferStatus: String { deleted ? "音频已删除，去重回执保留" : "手机已持久保存" }
    public var processingStatus: String { "转写：尚未配置 · 远程投递：尚未配置" }
}

public final class InboxStore {
    private struct Document: Codable {
        var schemaVersion = 1
        var entries: [InboxEntry] = []
    }
    private var document: Document
    private let file: URL
    private let audio: URL
    private let lock = NSRecursiveLock()
    private var blocked = false

    public init(root: URL) throws {
        let manifest = root.appendingPathComponent("inbox.json")
        let directory = root.appendingPathComponent("InboxAudio", isDirectory: true)
        file = manifest; audio = directory
        try ProtectedFiles.prepare(root); try ProtectedFiles.prepare(directory)
        let loaded: Document
        if FileManager.default.fileExists(atPath: manifest.path) {
            loaded = try JSONDecoder().decode(Document.self, from: Data(contentsOf: manifest))
            guard loaded.schemaVersion == 1, loaded.entries.count <= Limits.records,
                  Set(loaded.entries.map(\.id)).count == loaded.entries.count else { throw MailboxError.storageUnavailable }
            for entry in loaded.entries {
                try entry.envelope.validate()
                guard entry.receipt.consistent, entry.receipt.success, entry.receipt.captureID == entry.id,
                      entry.receipt.checksum == entry.envelope.checksum else { throw MailboxError.storageUnavailable }
            }
        } else { loaded = Document(); try ProtectedFiles.write(loaded, to: manifest) }
        document = loaded
        for entry in document.entries where entry.deleted {
            let url = audio.appendingPathComponent(entry.envelope.fileName)
            try ProtectedFiles.removeRegular(url)
        }
        // Ignore abandoned files. Startup never sweeps a directory by filename prefix.
    }

    private func read<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try operation()
    }

    private func commit(_ next: Document) throws {
        guard !blocked else { throw MailboxError.storageUnavailable }
        do { try ProtectedFiles.write(next, to: file); document = next }
        catch { blocked = true; throw MailboxError.storageUnavailable }
    }

    public var entries: [InboxEntry] { read { document.entries } }
    public func url(for entry: InboxEntry) -> URL { audio.appendingPathComponent(entry.envelope.fileName) }

    // Called synchronously from WCSessionDelegate, before Apple's temporary URL expires.
    // The file and its success receipt must both persist before returning a success ACK.
    public func importFile(_ source: URL, envelope: Envelope, now: Date = Date()) throws -> Receipt {
        try read {
            guard !blocked else { throw MailboxError.storageUnavailable }
            try envelope.validate()
            let digest = try audioDigest(source)
            guard digest.bytes == envelope.byteCount, digest.checksum == envelope.checksum
            else { throw MailboxError.checksumMismatch }
            if let previous = document.entries.first(where: { $0.id == envelope.captureID }) {
                guard previous.envelope == envelope else { throw MailboxError.identifierConflict }
                // An explicit phone-side deletion keeps its receipt; late retries cannot resurrect it.
                if !previous.deleted { try saveAudio(source, envelope: envelope) }
                return previous.receipt
            }
            let destination = audio.appendingPathComponent(envelope.fileName)
            let additional = FileManager.default.fileExists(atPath: destination.path) ? 0 : envelope.byteCount
            guard document.entries.count < Limits.records,
                  try ProtectedFiles.bytes(in: audio) + additional <= Limits.inboxBytes
            else { throw MailboxError.capacityExceeded }
            let receipt = Receipt(envelope: envelope, success: true, now: now)
            guard receipt.consistent else { throw MailboxError.invalidMetadata }
            try saveAudio(source, envelope: envelope)
            var next = document
            var entry = InboxEntry(envelope: envelope, receipt: receipt)
            entry.delivery = LocalInboxSink().enqueue(envelope)
            next.entries.append(entry)
            try commit(next)
            return receipt
        }
    }

    private func saveAudio(_ source: URL, envelope: Envelope) throws {
        let destination = audio.appendingPathComponent(envelope.fileName)
        if FileManager.default.fileExists(atPath: destination.path) {
            let existing = try audioDigest(destination)
            guard existing.bytes == envelope.byteCount, existing.checksum == envelope.checksum
            else { throw MailboxError.identifierConflict }
            return
        }
        guard try ProtectedFiles.bytes(in: audio) + envelope.byteCount <= Limits.inboxBytes else {
            throw MailboxError.capacityExceeded
        }
        // A complete copied file with no document entry after a crash is reusable on retry.
        // Stage under a bounded, unique filename and rename only once the copy is complete.
        let staging = audio.appendingPathComponent("staging-" + UUID().uuidString + ".part")
        try FileManager.default.copyItem(at: source, to: staging)
        defer { try? ProtectedFiles.removeRegular(staging) }
        let saved = try audioDigest(staging)
        guard saved.bytes == envelope.byteCount, saved.checksum == envelope.checksum else {
            throw MailboxError.checksumMismatch
        }
        try ProtectedFiles.protect(staging)
        let handle = try FileHandle(forWritingTo: staging)
        try handle.synchronize(); try handle.close()
        try FileManager.default.moveItem(at: staging, to: destination)
    }

    public func delete(_ id: UUID) throws {
        try read {
            guard let index = document.entries.firstIndex(where: { $0.id == id }) else { return }
            var next = document; next.entries[index].deleted = true
            // Keep the receipt before removing audio; reopening repairs an interrupted delete.
            try commit(next)
            let target = url(for: next.entries[index])
            try ProtectedFiles.removeRegular(target)
        }
    }
}
