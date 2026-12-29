import Foundation
#if os(Linux)
import COpenSSL
#else
import CryptoKit
#endif

public enum MailboxError: String, Error, LocalizedError {
    case invalidMetadata, missingAudio, checksumMismatch, identifierConflict
    case storageUnavailable, capacityExceeded, interruptedRecording, recordingFailed
    case awaitingReceipt, transferFailed, cancelled, microphoneDenied

    public var errorDescription: String? {
        switch self {
        case .invalidMetadata: return "录音信息无效"
        case .missingAudio: return "本地音频缺失；未发送"
        case .checksumMismatch: return "音频校验不一致"
        case .identifierConflict: return "相同 ID 的内容冲突"
        case .storageUnavailable: return "存储不可用；原件保留，重新打开后重试"
        case .capacityExceeded: return "存储已达上限；请先清理录音"
        case .interruptedRecording: return "录音被中断；请删除此条并重新录制"
        case .recordingFailed: return "录音未成功封存；未发送"
        case .awaitingReceipt: return "尚未收到手机保存确认；保留原件重试"
        case .transferFailed: return "传输失败，等待重试"
        case .cancelled: return "用户已删除"
        case .microphoneDenied: return "请在系统设置允许麦克风"
        }
    }
}

public enum CaptureState: String, Codable { case recording, queued, sending, failed, synced, cancelled }

public struct Envelope: Codable, Equatable {
    public var schemaVersion = 1
    public let captureID: UUID
    public let createdAt: Date
    public var duration: Double
    public var byteCount: Int64
    public let fileName: String
    public var checksum: String

    public init(id: UUID = UUID(), createdAt: Date = Date()) {
        captureID = id; self.createdAt = createdAt
        duration = 0; byteCount = 0; checksum = ""
        fileName = id.uuidString.lowercased() + ".m4a"
    }

    public func validate() throws {
        guard schemaVersion == 1, createdAt.timeIntervalSince1970.isFinite,
              createdAt.timeIntervalSince1970 >= 0, duration.isFinite,
              duration > 0, duration <= Limits.duration + 1,
              byteCount > 0, byteCount <= Limits.fileBytes,
              fileName == captureID.uuidString.lowercased() + ".m4a",
              checksum.count == 64, checksum.allSatisfy({ "0123456789abcdef".contains($0) })
        else { throw MailboxError.invalidMetadata }
    }

    public var metadata: [String: Any] {
        ["schemaVersion": schemaVersion, "captureID": captureID.uuidString,
         "createdAt": createdAt.timeIntervalSince1970, "duration": duration,
         "byteCount": byteCount, "fileName": fileName, "checksum": checksum]
    }

    public init(metadata: [String: Any]) throws {
        guard let schema = metadata["schemaVersion"] as? Int, schema == 1,
              let raw = metadata["captureID"] as? String, let id = UUID(uuidString: raw),
              let created = metadata["createdAt"] as? Double,
              let duration = metadata["duration"] as? Double,
              let count = metadata["byteCount"] as? NSNumber,
              let name = metadata["fileName"] as? String,
              let checksum = metadata["checksum"] as? String else { throw MailboxError.invalidMetadata }
        self.init(id: id, createdAt: Date(timeIntervalSince1970: created))
        guard name == fileName, count.doubleValue.isFinite,
              count.doubleValue > 0, count.doubleValue <= Double(Limits.fileBytes),
              count.doubleValue.rounded() == count.doubleValue else { throw MailboxError.invalidMetadata }
        self.duration = duration; byteCount = count.int64Value; self.checksum = checksum
        try validate()
    }
}

public enum Limits {
    public static let duration: Double = 300
    public static let fileBytes: Int64 = 20 * 1024 * 1024
    public static let watchBytes: Int64 = 50 * 1024 * 1024
    public static let inboxBytes: Int64 = 100 * 1024 * 1024
    // Never evict unconfirmed audio or deduplication receipts to make room.
    public static let records = 2048
}

public enum RetryPolicy {
    public static let receiptTimeout: TimeInterval = 120
    public static func delay(attempt: Int) -> TimeInterval {
        min(300, 5 * pow(2, Double(min(7, max(1, attempt)) - 1)))
    }
}

public struct Capture: Codable, Identifiable {
    public var id: UUID { envelope.captureID }
    public var envelope: Envelope
    public var state: CaptureState = .recording
    public var attemptCount = 0
    public var lastAttemptAt: Date?
    public var nextAttemptAt: Date?
    public var lastError: String?
    public var automaticRetryAllowed = true
    public init(envelope: Envelope) { self.envelope = envelope }
}

public struct Receipt: Codable, Equatable {
    public let schemaVersion: Int
    public let captureID: UUID
    public let checksum: String
    public let success: Bool
    public let retryable: Bool
    public let error: String?
    public let importedAt: Date

    public init(envelope: Envelope, success: Bool, error: MailboxError? = nil,
                retryable: Bool = true, now: Date = Date()) {
        schemaVersion = 1; captureID = envelope.captureID; checksum = envelope.checksum
        self.success = success; self.retryable = success ? false : retryable
        self.error = error?.rawValue; importedAt = now
    }

    var consistent: Bool {
        schemaVersion == 1 && checksum.count == 64 &&
        checksum.allSatisfy { "0123456789abcdef".contains($0) } &&
        importedAt.timeIntervalSince1970.isFinite && importedAt.timeIntervalSince1970 >= 0 &&
        (!success || (!retryable && error == nil))
    }

    public var userInfo: [String: Any] {
        var data: [String: Any] = ["kind": "voice-mailbox-receipt", "schemaVersion": schemaVersion,
            "captureID": captureID.uuidString, "checksum": checksum, "success": success,
            "retryable": retryable, "importedAt": importedAt.timeIntervalSince1970]
        if let error { data["error"] = error }
        return data
    }

    public init(userInfo: [String: Any]) throws {
        guard userInfo["kind"] as? String == "voice-mailbox-receipt",
              userInfo["schemaVersion"] as? Int == 1,
              let raw = userInfo["captureID"] as? String, let id = UUID(uuidString: raw),
              let checksum = userInfo["checksum"] as? String, checksum.count == 64,
              let success = userInfo["success"] as? Bool,
              let retryable = userInfo["retryable"] as? Bool,
              let at = userInfo["importedAt"] as? Double, at.isFinite, at >= 0
        else { throw MailboxError.invalidMetadata }
        schemaVersion = 1; captureID = id; self.checksum = checksum
        self.success = success; self.retryable = retryable
        if let rawError = userInfo["error"] {
            guard let text = rawError as? String, let known = MailboxError(rawValue: text) else {
                throw MailboxError.invalidMetadata
            }
            error = known.rawValue
        } else { error = nil }
        importedAt = Date(timeIntervalSince1970: at)
        guard consistent else { throw MailboxError.invalidMetadata }
    }
}

public func audioDigest(_ url: URL) throws -> (bytes: Int64, checksum: String) {
    guard FileManager.default.fileExists(atPath: url.path) else { throw MailboxError.missingAudio }
    try ProtectedFiles.requireRegular(url)
    let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
    guard size > 0, size <= Limits.fileBytes else { throw MailboxError.capacityExceeded }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    var total: Int64 = 0
    #if os(Linux)
    guard let context = EVP_MD_CTX_new() else { throw MailboxError.storageUnavailable }
    defer { EVP_MD_CTX_free(context) }
    guard EVP_DigestInit_ex(context, EVP_sha256(), nil) == 1 else { throw MailboxError.storageUnavailable }
    #else
    var hash = SHA256()
    #endif
    while let block = try handle.read(upToCount: 64 * 1024), !block.isEmpty {
        total += Int64(block.count)
        guard total <= Limits.fileBytes else { throw MailboxError.capacityExceeded }
        #if os(Linux)
        let ok = block.withUnsafeBytes { EVP_DigestUpdate(context, $0.baseAddress, $0.count) }
        guard ok == 1 else { throw MailboxError.storageUnavailable }
        #else
        hash.update(data: block)
        #endif
    }
    guard total == Int64(size) else { throw MailboxError.checksumMismatch }
    #if os(Linux)
    var digest = [UInt8](repeating: 0, count: 32)
    var count: UInt32 = 0
    guard EVP_DigestFinal_ex(context, &digest, &count) == 1, count == 32 else {
        throw MailboxError.storageUnavailable
    }
    #else
    let digest = hash.finalize()
    #endif
    return (total, digest.map { String(format: "%02x", $0) }.joined())
}
