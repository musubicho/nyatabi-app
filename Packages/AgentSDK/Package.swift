// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AgentSDK",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "AgentClient", targets: ["AgentClient"])],
    targets: [.target(name: "AgentClient", resources: [.copy("Resources/agent.js")])]
)
