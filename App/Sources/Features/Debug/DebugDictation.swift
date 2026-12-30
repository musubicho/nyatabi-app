#if DEBUG
import Foundation

// `-debug-fake-dictation` stands in for SpeechTranscriber, which is unavailable in the Simulator. With a value
// (`-debug-fake-dictation "李祖母先垫了三千六"`) it says that sentence instead of the English one, a few characters at a time.
@MainActor
final class DebugDictation: ComposerDictating {
    static let launched: DebugDictation? = ProcessInfo.processInfo.arguments.contains("-debug-fake-dictation") ? DebugDictation() : nil

    private static let script: [String] = {
        let spoken = UserDefaults.standard.string(forKey: "debug-fake-dictation") ?? ""
        guard spoken.count > 1, !["YES", "1", "true"].contains(spoken) else {
            return ["Lunch", "Lunch with", "Lunch with Nana", "Lunch with Nana, ramen", "Lunch with Nana, ramen 2400 yen"]
        }
        return stride(from: 3, to: spoken.count + 3, by: 3).map { String(spoken.prefix($0)) }
    }()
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
            if !spoken.isEmpty { onEvent(.text(spoken.last?.isPunctuation == true ? spoken : spoken + ".", isFinal: true)) }
            onEvent(.ended(nil))
        }
    }

    func stop() { session?.cancel() }
}
#endif
