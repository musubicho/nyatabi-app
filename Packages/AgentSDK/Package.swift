// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AgentSDK",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "AgentClient", targets: ["AgentClient"]), .library(name: "AppDiagnostics", targets: ["AppDiagnostics"])],
    dependencies: [.package(path: "../QuickJS")],
    targets: [
        .target(name: "AppDiagnostics"),
        .target(name: "AgentClient", dependencies: ["AppDiagnostics", .product(name: "CQuickJS", package: "QuickJS")], resources: [.copy("Resources/agent.js"), .copy("Resources/card-runtime.js")]),
        .testTarget(name: "AppDiagnosticsTests", dependencies: ["AppDiagnostics"]),
        .testTarget(name: "AgentClientTests", dependencies: ["AgentClient"]),
    ]
)
