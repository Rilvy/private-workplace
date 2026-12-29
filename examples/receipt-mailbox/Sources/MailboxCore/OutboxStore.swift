import Foundation

public final class OutboxStore {
    private struct Document: Codable {
        var schemaVersion = 1
        var automatic = true
        var captures: [Capture] = []
    }
    private var document: Document
    private let file: URL
    private let audio: URL
    private let lock = NSRecursiveLock()
    private var blocked = false

    public init(root: URL) throws {
        let manifest = root.appendingPathComponent("outbox.json")
        let directory = root.appendingPathComponent("OutboxAudio", isDirectory: true)
        file = manifest; audio = directory
        try ProtectedFiles.prepare(root); try ProtectedFiles.prepare(directory)
        let loaded: Document
        if FileManager.default.fileExists(atPath: manifest.path) {
            loaded = try JSONDecoder().decode(Document.self, from: Data(contentsOf: manifest))
            guard loaded.schemaVersion == 1, loaded.captures.count <= Limits.records,
                  Set(loaded.captures.map(\.id)).count == loaded.captures.count,
                  loaded.captures.allSatisfy({ $0.envelope.fileName == $0.id.uuidString.lowercased() + ".m4a" })
            else { throw MailboxError.storageUnavailable }
        } else { loaded = Document(); try ProtectedFiles.write(loaded, to: manifest) }
        document = loaded
    }

    private func read<T>(_ operation: () throws -> T) rethrows -> T {
        lock.lock(); defer { lock.unlock() }; return try operation()
    }

    private func commit(_ next: Document) throws {
        guard !blocked else { throw MailboxError.storageUnavailable }
        do { try ProtectedFiles.write(next, to: file); document = next }
        catch { blocked = true; throw MailboxError.storageUnavailable }
    }

    public var captures: [Capture] { read { document.captures } }
    public var automatic: Bool { read { document.automatic } }
    public func url(for capture: Capture) -> URL { audio.appendingPathComponent(capture.envelope.fileName) }

    public func setAutomatic(_ enabled: Bool) throws {
        try read {
            var next = document; next.automatic = enabled
            if !enabled {
                for index in next.captures.indices where next.captures[index].state == .sending {
                    next.captures[index].state = .queued
                    next.captures[index].nextAttemptAt = nil
                }
            }
            try commit(next)
        }
    }

    public func begin(now: Date = Date()) throws -> Capture {
        try read {
            guard document.captures.count < Limits.records,
                  try ProtectedFiles.bytes(in: audio) < Limits.watchBytes - Limits.fileBytes
            else { throw MailboxError.capacityExceeded }
            guard now.timeIntervalSince1970.isFinite, now.timeIntervalSince1970 >= 0
            else { throw MailboxError.invalidMetadata }
            let capture = Capture(envelope: Envelope(createdAt: now))
            var next = document; next.captures.append(capture); try commit(next)
            return capture
        }
    }

    public func finish(_ id: UUID, duration: Double) throws {
        try read {
            guard let index = document.captures.firstIndex(where: { $0.id == id }),
                  document.captures[index].state == .recording else { throw MailboxError.recordingFailed }
            var next = document
            let url = url(for: next.captures[index])
            try ProtectedFiles.requireRegular(url)
            try ProtectedFiles.protect(url)
            let digest = try audioDigest(url)
            next.captures[index].envelope.duration = duration
            next.captures[index].envelope.byteCount = digest.bytes
            next.captures[index].envelope.checksum = digest.checksum
            try next.captures[index].envelope.validate()
            next.captures[index].state = .queued
            next.captures[index].lastError = nil
            try commit(next)
        }
    }

    public func fail(_ id: UUID, reason: MailboxError, retryable: Bool = true, now: Date = Date()) throws {
        try read {
            guard let index = document.captures.firstIndex(where: { $0.id == id }),
                  ![.synced, .cancelled].contains(document.captures[index].state) else { return }
            var next = document
            next.captures[index].state = .failed
            next.captures[index].lastError = reason.rawValue
            next.captures[index].automaticRetryAllowed = retryable
            next.captures[index].nextAttemptAt = now.addingTimeInterval(RetryPolicy.delay(attempt: next.captures[index].attemptCount))
            try commit(next)
        }
    }

    public func retry(_ id: UUID) throws {
        try read {
            guard let index = document.captures.firstIndex(where: { $0.id == id }),
                  [.queued, .failed, .sending].contains(document.captures[index].state) else { return }
            var next = document; next.captures[index].state = .queued
            next.captures[index].automaticRetryAllowed = true
            next.captures[index].nextAttemptAt = nil; try commit(next)
        }
    }

    // Reconcile the OS transfer queue rather than assuming an app restart lost it.
    public func reconcile(outstanding: Set<UUID>, now: Date = Date()) throws {
        try read {
            for capture in document.captures {
                if capture.state == .recording { try fail(capture.id, reason: .interruptedRecording, now: now) }
                if capture.state == .sending, !outstanding.contains(capture.id),
                   now >= (capture.nextAttemptAt ?? now) { try fail(capture.id, reason: .awaitingReceipt, now: now) }
                if [.synced, .cancelled].contains(capture.state) { try removeAudio(capture) }
            }
        }
    }

    public func ready(outstanding: Set<UUID>, manual: UUID? = nil, now: Date = Date()) -> [Capture] {
        read {
            document.captures.filter {
                [.queued, .failed].contains($0.state) && !outstanding.contains($0.id)
                && (manual == $0.id || (document.automatic && $0.automaticRetryAllowed && manual == nil && ($0.nextAttemptAt ?? .distantPast) <= now))
                && $0.lastError != MailboxError.interruptedRecording.rawValue
                && $0.lastError != MailboxError.recordingFailed.rawValue
            }
        }
    }

    public func markSending(_ id: UUID, now: Date = Date()) throws -> Capture {
        try read {
            guard let index = document.captures.firstIndex(where: { $0.id == id }),
                  [.queued, .failed].contains(document.captures[index].state) else { throw MailboxError.cancelled }
            let capture = document.captures[index]
            try capture.envelope.validate()
            let digest = try audioDigest(url(for: capture))
            guard digest.bytes == capture.envelope.byteCount, digest.checksum == capture.envelope.checksum
            else { throw MailboxError.checksumMismatch }
            var next = document
            next.captures[index].state = .sending
            guard next.captures[index].attemptCount < Int.max else { throw MailboxError.capacityExceeded }
            next.captures[index].attemptCount += 1
            next.captures[index].lastAttemptAt = now
            next.captures[index].nextAttemptAt = now.addingTimeInterval(RetryPolicy.receiptTimeout)
            next.captures[index].lastError = nil
            try commit(next); return next.captures[index]
        }
    }

    public func accept(_ receipt: Receipt, now: Date = Date()) throws {
        try read {
            guard receipt.consistent,
                  let index = document.captures.firstIndex(where: { $0.id == receipt.captureID }),
                  document.captures[index].envelope.checksum == receipt.checksum,
                  document.captures[index].state != .cancelled,
                  document.captures[index].state != .recording,
                  document.captures[index].attemptCount > 0,
                  !receipt.checksum.isEmpty else { return }
            try document.captures[index].envelope.validate()
            if document.captures[index].state == .synced { try removeAudio(document.captures[index]); return }
            if !receipt.success {
                try fail(receipt.captureID, reason: receipt.error.flatMap(MailboxError.init(rawValue:)) ?? .transferFailed,
                         retryable: receipt.retryable, now: now)
                return
            }
            var next = document
            next.captures[index].state = .synced
            next.captures[index].lastError = nil; next.captures[index].nextAttemptAt = nil
            // Persist ACK before deleting. A crash between these steps is repaired on reopen.
            try commit(next); try removeAudio(next.captures[index])
        }
    }

    public func delete(_ id: UUID) throws {
        try read {
            guard let index = document.captures.firstIndex(where: { $0.id == id }),
                  document.captures[index].state != .recording else { throw MailboxError.cancelled }
            var next = document; next.captures[index].state = .cancelled
            next.captures[index].lastError = nil; next.captures[index].nextAttemptAt = nil
            try commit(next); try removeAudio(next.captures[index])
        }
    }

    private func removeAudio(_ capture: Capture) throws {
        let target = url(for: capture)
        try ProtectedFiles.removeRegular(target)
    }
}
