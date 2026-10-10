// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "LedgerKit",
    defaultLocalization: "en",
    platforms: [.iOS("26.0")],
    products: [
        .library(name: "LedgerDomain", targets: ["LedgerDomain"]),
        .library(name: "LedgerPersistence", targets: ["LedgerPersistence"]),
        .library(name: "LedgerSync", targets: ["LedgerSync"]),
    ],
    dependencies: [
        .package(path: "../AgentSDK"),
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.11.1"),
    ],
    targets: [
        .target(name: "LedgerDomain", resources: [.process("Resources")]),
        .target(
            name: "LedgerPersistence",
            dependencies: [
                "LedgerDomain",
                .product(name: "AgentClient", package: "AgentSDK"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ],
            resources: [.process("Resources")]
        ),
        .target(name: "LedgerSync", dependencies: ["LedgerPersistence", .product(name: "AgentClient", package: "AgentSDK"), .product(name: "AppDiagnostics", package: "AgentSDK")],
                resources: [.process("Resources")]),
        .testTarget(name: "LedgerDomainTests", dependencies: ["LedgerDomain"]),
        .testTarget(name: "LedgerSyncTests", dependencies: ["LedgerSync", "LedgerPersistence", .product(name: "AgentClient", package: "AgentSDK")]),
        .testTarget(name: "LedgerPersistenceTests", dependencies: ["LedgerPersistence", .product(name: "AgentClient", package: "AgentSDK")]),
    ]
)
