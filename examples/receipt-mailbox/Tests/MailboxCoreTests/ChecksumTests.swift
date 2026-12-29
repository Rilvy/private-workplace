import XCTest
import Foundation
@testable import MailboxCore

final class ChecksumTests: XCTestCase {
    func testStandardABCFixture() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("abc".utf8).write(to: url, options: .withoutOverwriting)
        let digest = try audioDigest(url)
        XCTAssertEqual(digest.bytes, 3)
        XCTAssertEqual(digest.checksum, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}
