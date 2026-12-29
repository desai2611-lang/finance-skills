// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SmsParser",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SmsParser", targets: ["SmsParser"]),
        .library(name: "VaultSyncKit", targets: ["VaultSyncKit"]),
        .executable(name: "vault-sync", targets: ["vault-sync"]),
    ],
    targets: [
        .target(name: "SmsParser"),
        .target(name: "VaultSyncKit", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "VaultSyncServer", dependencies: ["VaultSyncKit"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "vault-sync", dependencies: ["VaultSyncKit", "VaultSyncServer"],
                          swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "SmsParserTests", dependencies: ["SmsParser"]),
        .testTarget(name: "VaultSyncTests", dependencies: ["VaultSyncKit", "VaultSyncServer"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
