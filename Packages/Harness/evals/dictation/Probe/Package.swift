// swift-tools-version: 6.4
import PackageDescription

// Mac command line probe for the dictation bench: runs the app's two dictation engines (TinyASR through the app's
// TinyASR package, Apple SpeechTranscriber with the app's options) over the corpus WAV files.
let package = Package(
    name: "DictationProbe",
    platforms: [.macOS("26.0")],
    dependencies: [.package(path: "../../../../TinyASR")],
    targets: [
        .executableTarget(name: "DictationProbe", dependencies: [.product(name: "TinyASR", package: "TinyASR")]),
    ]
)
