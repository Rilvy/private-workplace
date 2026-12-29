import Foundation

enum ProtectedFiles {
    static func requireRegular(_ url: URL) throws {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes[.type] as? FileAttributeType == .typeRegular else { throw MailboxError.invalidMetadata }
    }

    static func removeRegular(_ url: URL) throws {
        if FileManager.default.fileExists(atPath: url.path) {
            try requireRegular(url)
            try FileManager.default.removeItem(at: url)
        }
    }

    static func prepare(_ root: URL) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let type = try FileManager.default.attributesOfItem(atPath: root.path)[.type] as? FileAttributeType
        guard type == .typeDirectory else { throw MailboxError.storageUnavailable }
        try protect(root)
    }

    static func protect(_ url: URL) throws {
        #if os(iOS) || os(watchOS)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                             ofItemAtPath: url.path)
        #endif
        #if !os(Linux)
        var value = url
        var attributes = URLResourceValues()
        attributes.isExcludedFromBackup = true
        try value.setResourceValues(attributes)
        #endif
    }

    static func write<T: Encodable>(_ value: T, to file: URL) throws {
        let data = try JSONEncoder().encode(value)
        #if os(iOS) || os(watchOS)
        try data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: file, options: [.atomic])
        #endif
        try protect(file)
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.synchronize()
    }

    static func bytes(in root: URL) throws -> Int64 {
        try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileSizeKey])
            .reduce(Int64(0)) { total, url in
                total + Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            }
    }
}
