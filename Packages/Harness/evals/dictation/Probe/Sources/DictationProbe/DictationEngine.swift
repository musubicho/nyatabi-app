import AVFoundation
import Foundation
import Speech

// Apple's DictationTranscriber over a file, optionally with the dictionary as contextual strings.
struct DictationEngine: Engine {
    let locale: Locale
    let biased: Bool

    init(language: String, biased: Bool) async throws {
        self.biased = biased
        guard let locale = await DictationTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw ProbeError("DictationTranscriber has no \(language)")
        }
        self.locale = locale
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [DictationTranscriber(locale: locale, preset: .longDictation)]) {
            try await request.downloadAndInstall()
        }
    }

    func transcribe(_ clip: Clip) async throws -> String {
        let transcriber = DictationTranscriber(locale: locale, preset: .longDictation)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        if biased, let terms = clip.terms, !terms.isEmpty {
            let context = AnalysisContext()
            context.contextualStrings[.general] = terms
            try await analyzer.setContext(context)
        }
        let collect = Task {
            var text = ""
            for try await result in transcriber.results where result.isFinal {
                text += String(result.text.characters)
            }
            return text
        }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: clip.wav))
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await collect.value
    }
}
