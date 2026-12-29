// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MailboxCore",
    platforms: [.macOS(.v13), .iOS(.v17), .watchOS(.v10)],
    products: [.library(name: "MailboxCore", targets: ["MailboxCore"])],
    targets: [
        .systemLibrary(name: "COpenSSL", pkgConfig: "libcrypto", providers: [.apt(["libssl-dev"])]),
        .target(name: "MailboxCore", dependencies: [
            .target(name: "COpenSSL", condition: .when(platforms: [.linux]))
        ]),
        .testTarget(name: "MailboxCoreTests", dependencies: ["MailboxCore"])
    ]
)
