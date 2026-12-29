// swift-tools-version: 6.4
import PackageDescription

// tinyasr (github.com/dkaraush/tinyasr, Apache-2.0) as a static library: scripts/build-tinyasr.sh compiles
// CTinyASR.xcframework from the commit in TINYASR_COMMIT (xcodegen runs it; the binary is never committed).
// TinyASR is the Swift side the app uses.
let package = Package(
    name: "TinyASR",
    platforms: [.iOS("26.0"), .macOS("26.0")],
    products: [.library(name: "TinyASR", targets: ["TinyASR"])],
    targets: [
        .binaryTarget(name: "CTinyASR", path: "CTinyASR.xcframework"),
        .target(name: "TinyASR", dependencies: ["CTinyASR"]),
        .testTarget(name: "TinyASRTests", dependencies: ["TinyASR"]),
    ]
)
