import AppDiagnostics
import AVFoundation
import Speech
import UIKit

@MainActor
final class SpeechDictation: ComposerDictating {
    static let shared: SpeechDictation? = SpeechTranscriber.isAvailable ? SpeechDictation() : nil

    private var session: Task<Void, Never>?
    private var generation = 0
    private var capture: DictationCapture?
    private var analyzer: SpeechAnalyzer?
    private var background: NSObjectProtocol?

    private init() {
        background = NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        let previous = session
        stop()
        generation += 1
        let current = generation
        session = Task { [weak self] in
            await previous?.value
            var failure: Error?
            do {
                try await self?.run(language: language, onEvent: onEvent)
            } catch is CancellationError {
            } catch {
                failure = error
                await NetworkDiagnostics.shared.record(.init("composer.dictation"), phase: "failed", error: error)
            }
            self?.finish(current)
            onEvent(.ended(failure))
        }
    }

    func stop() {
        guard let session else { return }
        guard let capture, let analyzer else { return session.cancel() }
        capture.stop()
        self.capture = nil
        self.analyzer = nil
        Task {
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                await analyzer.cancelAndFinishNow()
                await NetworkDiagnostics.shared.record(.init("composer.dictation.finalize"), phase: "failed", error: error)
            }
        }
    }

    private func finish(_ finished: Int) {
        capture?.stop()
        capture = nil
        analyzer = nil
        if generation == finished { session = nil }
    }

    private func run(language: String?, onEvent: @MainActor (DictationEvent) -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw DictationError.microphoneDenied }
        let wanted = Locale(identifier: language ?? Locale.current.identifier)
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: wanted) else { throw DictationError.unsupportedLanguage }
        let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
        try await Self.installAssets(for: transcriber, locale: locale)
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw DictationError.noAudioFormat }
        try Task.checkCancellation()
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let (inputs, continuation) = AsyncStream<AnalyzerInput>.makeStream()
        capture = try DictationCapture(format: format, sink: AnalyzerSink(continuation))
        self.analyzer = analyzer
        try await analyzer.start(inputSequence: inputs)
        onEvent(.listening)
        for try await result in transcriber.results {
            onEvent(.text(String(result.text.characters), isFinal: result.isFinal))
        }
    }

    // Whether system dictation can take this language on this device.
    static func supports(_ language: String) async -> Bool {
        guard SpeechTranscriber.isAvailable else { return false }
        return await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) != nil
    }

    private static func installAssets(for transcriber: SpeechTranscriber, locale: Locale) async throws {
        let reserved = await AssetInventory.reservedLocales
        let wanted = locale.identifier(.bcp47)
        if !reserved.contains(where: { $0.identifier(.bcp47) == wanted }) {
            for stale in reserved.prefix(max(0, reserved.count - AssetInventory.maximumReservedLocales + 1)) {
                await AssetInventory.release(reservedLocale: stale)
            }
            try await AssetInventory.reserve(locale: locale)
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await request.downloadAndInstall()
        }
    }
}

private final class AnalyzerSink: DictationSink, @unchecked Sendable {
    private let continuation: AsyncStream<AnalyzerInput>.Continuation

    init(_ continuation: AsyncStream<AnalyzerInput>.Continuation) { self.continuation = continuation }

    func receive(_ buffer: AVAudioPCMBuffer) { continuation.yield(AnalyzerInput(buffer: buffer)) }

    func finish() { continuation.finish() }
}
