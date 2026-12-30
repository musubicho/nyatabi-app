import AVFoundation
import Foundation
import Speech

// DictationProbe alts <manifest> <out.jsonl> [apple|dict]: Apple's recognizer with alternative transcriptions on, one row per
// clip with each final segment's text and its alternatives (the recognizer's own other readings), for rescoring.
struct AltSegment: Codable {
    let text: String
    let alternatives: [String]
}

struct AltRow: Codable {
    let id: String
    let engine: String
    let text: String
    let error: String?
    let decodeMs: Double
    let segments: [AltSegment]
}

func alternatives(manifest: String, out: String, kind: String) async throws {
    let clips = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: manifest))).clips
    let engine = kind == "dict" ? "apple-dict-alts" : "apple-alts"
    var lines: [String] = []
    for (index, clip) in clips.enumerated() {
        let started = Date()
        var segments: [AltSegment] = []
        var failure: String?
        do {
            segments = try await kind == "dict" ? dictationSegments(clip) : speechSegments(clip)
        } catch {
            failure = String(describing: error)
        }
        let row = AltRow(id: clip.id, engine: engine, text: segments.map(\.text).joined(), error: failure,
                         decodeMs: Date().timeIntervalSince(started) * 1000, segments: segments)
        lines.append(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
        if index % 25 == 0 { print("\(engine) \(index + 1)/\(clips.count)") }
    }
    try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
}

private func locale<T>(_ find: (Locale) async -> Locale?, _ name: T.Type) async throws -> Locale {
    guard let locale = await find(Locale(identifier: "zh-CN")) else { throw ProbeError("no zh-CN for \(name)") }
    return locale
}

// The app's SpeechTranscriber options plus alternativeTranscriptions.
private func speechSegments(_ clip: Clip) async throws -> [AltSegment] {
    let locale = try await locale({ await SpeechTranscriber.supportedLocale(equivalentTo: $0) }, SpeechTranscriber.self)
    let transcriber = SpeechTranscriber(locale: locale, transcriptionOptions: [],
                                        reportingOptions: [.volatileResults, .fastResults, .alternativeTranscriptions], attributeOptions: [])
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    let collect = Task {
        var segments: [AltSegment] = []
        for try await result in transcriber.results where result.isFinal {
            segments.append(AltSegment(text: String(result.text.characters), alternatives: result.alternatives.map { String($0.characters) }))
        }
        return segments
    }
    try await run(analyzer, clip)
    return try await collect.value
}

private func dictationSegments(_ clip: Clip) async throws -> [AltSegment] {
    let locale = try await locale({ await DictationTranscriber.supportedLocale(equivalentTo: $0) }, DictationTranscriber.self)
    var preset = DictationTranscriber.Preset.longDictation
    preset.reportingOptions.insert(.alternativeTranscriptions)
    let transcriber = DictationTranscriber(locale: locale, preset: preset)
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    if let terms = clip.terms, !terms.isEmpty {
        let context = AnalysisContext()
        context.contextualStrings[.general] = terms
        try await analyzer.setContext(context)
    }
    let collect = Task {
        var segments: [AltSegment] = []
        for try await result in transcriber.results where result.isFinal {
            segments.append(AltSegment(text: String(result.text.characters), alternatives: result.alternatives.map { String($0.characters) }))
        }
        return segments
    }
    try await run(analyzer, clip)
    return try await collect.value
}

private func run(_ analyzer: SpeechAnalyzer, _ clip: Clip) async throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: clip.wav))
    if let last = try await analyzer.analyzeSequence(from: file) {
        try await analyzer.finalizeAndFinish(through: last)
    } else {
        await analyzer.cancelAndFinishNow()
    }
}
