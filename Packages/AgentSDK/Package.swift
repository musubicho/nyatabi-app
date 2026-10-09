// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AgentSDK",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "AgentClient", targets: ["AgentClient"]), .library(name: "AppDiagnostics", targets: ["AppDiagnostics"])],
    targets: [
        .target(name: "AppDiagnostics"),
        .target(name: "AgentClient", dependencies: ["AppDiagnostics"], resources: [.copy("Resources/agent.js")]),
        .testTarget(name: "AppDiagnosticsTests", dependencies: ["AppDiagnostics"]),
    ]
)
