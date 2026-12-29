import AppDiagnostics
import AVFoundation
import TinyASR
import UIKit

// Dictation with a downloaded TinyASR model. Every tinyasr call runs on `queue`; the loaded model stays until the app
// goes to the background or memory runs low, and never goes while a session holds it.
@MainActor
final class TinyASRDictation: ComposerDictating {
    static let shared = TinyASRDictation(store: .shared)

    private let store: DictationModelStore
    private let queue = DispatchQueue(label: "dictation.tinyasr", qos: .userInitiated)
    private var loaded: (asset: DictationAsset, model: TinyASRModel)?
    private var residency = DictationModelResidency()
    private var finishing = false
    private var session: Task<Void, Never>?
    private var generation = 0
    private var capture: DictationCapture?
    private var observers: [NSObjectProtocol] = []

    init(store: DictationModelStore) {
        self.store = store
        let center = NotificationCenter.default
        observers = [UIApplication.didEnterBackgroundNotification, UIApplication.didReceiveMemoryWarningNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let leaving = note.name == UIApplication.didEnterBackgroundNotification
                Task { @MainActor in
                    if leaving { self?.stop() }
                    if self?.residency.memoryPressure() == true { self?.loaded = nil }
                }
            }
        }
    }

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        let previous = session
        stop()
        generation += 1
        let current = generation
        residency.sessionStarted()
        session = Task { [weak self] in
            await previous?.value
            var failure: Error?
            do {
                try await self?.run(language: language ?? Locale.current.identifier, onEvent: onEvent)
            } catch is CancellationError {
            } catch {
                failure = error
                await NetworkDiagnostics.shared.record(.init("composer.dictation.tinyasr"), phase: "failed", error: error)
            }
            self?.finish(current)
            onEvent(.ended(failure))
        }
    }

    func stop() {
        guard let session else { return }
        // Already decoding the last audio: let it finish so the final words land.
        if finishing { return }
        guard let capture else { return session.cancel() }
        self.capture = nil
        finishing = true
        capture.stop()
    }

    private func finish(_ finished: Int) {
        capture?.stop()
        capture = nil
        finishing = false
        if residency.sessionEnded() { loaded = nil }
        if generation == finished { session = nil }
    }

    private func run(language: String, onEvent: @MainActor (DictationEvent) -> Void) async throws {
        guard await AVAudioApplication.requestRecordPermission() else { throw DictationError.microphoneDenied }
        guard let asset = DictationModelCatalog.model(for: language), store.isInstalled(asset) else { throw DictationError.unsupportedLanguage }
        let model = try await load(asset)
        guard let code = DictationModelCatalog.sessionLanguage(for: language, among: model.languages) else { throw DictationError.unsupportedLanguage }
        try Task.checkCancellation()
        let (updates, continuation) = AsyncStream<[TinyASRTranscript.Update]>.makeStream()
        let feeder = TinyASRFeeder(session: try TinyASRSession(model: model, language: code), queue: queue, output: continuation)
        guard let format = TinyASRFeeder.format else { throw DictationError.noAudioFormat }
        capture = try DictationCapture(format: format, sink: feeder)
        onEvent(.listening)
        for await batch in updates {
            for update in batch {
                switch update {
                case .final(let text): onEvent(.text(text, isFinal: true))
                case .live(let text): onEvent(.text(text, isFinal: false))
                }
            }
        }
    }

    private func load(_ asset: DictationAsset) async throws -> TinyASRModel {
        if let loaded, loaded.asset == asset { return loaded.model }
        loaded = nil
        let modelURL = store.location(of: asset)
        let vadURL = store.location(of: DictationModelCatalog.vad)
        let model = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TinyASRModel, Error>) in
            queue.async {
                continuation.resume(with: Result { try TinyASRModel(model: modelURL, vad: vadURL, threads: Self.performanceCores) })
            }
        }
        loaded = (asset, model)
        return model
    }

    nonisolated private static var performanceCores: Int {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 else { return 2 }
        return Int(cores)
    }
}

// The loaded model (~120 MB) goes on memory pressure or backgrounding, but never from under a running session:
// then it goes when that session ends.
struct DictationModelResidency {
    private var running = 0
    private var releaseWanted = false

    mutating func sessionStarted() { running += 1 }

    // true: release now.
    mutating func memoryPressure() -> Bool {
        guard running > 0 else { return true }
        releaseWanted = true
        return false
    }

    // true: release now.
    mutating func sessionEnded() -> Bool {
        running = max(0, running - 1)
        guard running == 0, releaseWanted else { return false }
        releaseWanted = false
        return true
    }
}

// Hands microphone buffers to the session on its queue and streams the text out; finish() ends the stream once the
// last audio has been decoded.
private final class TinyASRFeeder: DictationSink, @unchecked Sendable {
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)

    private let session: TinyASRSession
    private let queue: DispatchQueue
    private let output: AsyncStream<[TinyASRTranscript.Update]>.Continuation
    private var transcript = TinyASRTranscript()
    private var finished = false

    init(session: TinyASRSession, queue: DispatchQueue, output: AsyncStream<[TinyASRTranscript.Update]>.Continuation) {
        self.session = session
        self.queue = queue
        self.output = output
    }

    func receive(_ buffer: AVAudioPCMBuffer) {
        guard let channel = buffer.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        queue.async { [self] in
            guard !finished else { return }
            deliver(session.push(samples))
        }
    }

    func finish() {
        queue.async { [self] in
            guard !finished else { return }
            finished = true
            deliver(session.finish())
            output.finish()
        }
    }

    private func deliver(_ events: [TinyASREvent]) {
        let updates = transcript.apply(events)
        if !updates.isEmpty { output.yield(updates) }
    }
}
