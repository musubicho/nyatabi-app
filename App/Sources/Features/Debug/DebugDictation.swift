#if DEBUG
import Foundation

// `-debug-fake-dictation` stands in for SpeechTranscriber, which is unavailable in the Simulator.
@MainActor
final class DebugDictation: ComposerDictating {
    static let launched: DebugDictation? = ProcessInfo.processInfo.arguments.contains("-debug-fake-dictation") ? DebugDictation() : nil

    private static let script = ["Lunch", "Lunch with", "Lunch with Nana", "Lunch with Nana, ramen", "Lunch with Nana, ramen 2400 yen"]
    private var session: Task<Void, Never>?

    func start(language: String?, onEvent: @escaping @MainActor (DictationEvent) -> Void) {
        session?.cancel()
        session = Task {
            var spoken = ""
            do {
                try await Task.sleep(for: .milliseconds(600))
                onEvent(.listening)
                for step in Self.script {
                    try await Task.sleep(for: .milliseconds(500))
                    spoken = step
                    onEvent(.text(step, isFinal: false))
                }
                try await Task.sleep(for: .seconds(3600))
            } catch {}
            if !spoken.isEmpty { onEvent(.text(spoken + ".", isFinal: true)) }
            onEvent(.ended(nil))
        }
    }

    func stop() { session?.cancel() }
}
#endif
