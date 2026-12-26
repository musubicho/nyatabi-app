// swift-tools-version: 6.4
import PackageDescription

// quickjs-ng, vendored unmodified (see README.md), plus a small sandbox shim used by repl (AgentClient) and the sandbox spike.
let package = Package(
    name: "QuickJS",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "CQuickJS", targets: ["CQuickJS"])],
    targets: [
        .target(name: "CQuickJS", cSettings: [.define("_GNU_SOURCE"), .unsafeFlags(["-w"])]),
        .testTarget(name: "CQuickJSTests", dependencies: ["CQuickJS"]),
    ]
)
