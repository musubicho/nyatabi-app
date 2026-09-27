// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SDKConsumer",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../../../Packages/AgentSDK")],
    targets: [.executableTarget(name: "SDKConsumer", dependencies: [.product(name: "AgentClient", package: "AgentSDK")], path: "Sources")]
)
