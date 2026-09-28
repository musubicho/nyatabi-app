// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LedgerKit",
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
        .target(name: "LedgerDomain"),
        .target(
            name: "LedgerPersistence",
            dependencies: [
                "LedgerDomain",
                .product(name: "AgentClient", package: "AgentSDK"),
                .product(name: "GRDB", package: "GRDB.swift"),
            ]
        ),
        .target(name: "LedgerSync", dependencies: ["LedgerPersistence"]),
        .testTarget(name: "LedgerDomainTests", dependencies: ["LedgerDomain"]),
        .testTarget(name: "LedgerSyncTests", dependencies: ["LedgerSync", "LedgerPersistence"]),
        .testTarget(name: "LedgerPersistenceTests", dependencies: ["LedgerPersistence", .product(name: "AgentClient", package: "AgentSDK")]),
    ]
)
