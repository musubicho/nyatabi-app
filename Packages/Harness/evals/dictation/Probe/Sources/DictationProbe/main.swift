import AVFoundation
import CTinyASR
import Foundation
import Speech
import TinyASR

// Runs one dictation engine over the corpus and writes a JSON line per clip.
// DictationProbe <engine> <manifest.json> <out.jsonl> [model.tzf vad.onnx]
//   tinyasr-live  the app's path: a TinyASRSession fed 100 ms chunks, text = TinyASRTranscript.committed
//   tinyasr-file  tinyasr's full-context pass over the whole recording (tinyasr_file, beam 4); the app does not use it yet
//   apple         SpeechTranscriber with the app's options; text = the final results joined
//   tinyasr-bias  tinyasr-live with tinyasr_session_set_context(title: dictionary terms, description: earlier dictations)
//   apple-bias    apple with AnalysisContext.contextualStrings[.general] = dictionary terms
//   apple-dict    DictationTranscriber (long dictation preset), the module that takes contextual strings; not in the app
//   apple-dict-bias  apple-dict with the dictionary terms as contextual strings
struct Clip: Decodable {
    let id: String
    let wav: String
    // Earlier dictations and dictionary terms, for the biased engines.
    let context: [String]?
    let terms: [String]?
    let members: [String]?  // the ledger's members (scenario corpus), for DomainRules
}

struct Manifest: Decodable {
    let clips: [Clip]
}

struct Row: Encodable {
    let id: String
    let engine: String
    let text: String?
    let error: String?
    let decodeMs: Double
}

protocol Engine {
    mutating func transcribe(_ clip: Clip) async throws -> String
}

@main
struct DictationProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        if args.count >= 5, args[1] == "candidates" { return try candidates(manifest: args[2], hyps: args[3], out: args[4]) }
        if args.count >= 5, args[1] == "rules" {
            return try rules(manifest: args[2], hyps: args[3], out: args[4], ledgers: args.count >= 7 ? args[5] : nil, ledger: args.count >= 7 ? args[6] : nil)
        }
        if args.count >= 4, args[1] == "alts" { return try await alternatives(manifest: args[2], out: args[3], kind: args.count >= 5 ? args[4] : "apple") }
        guard args.count >= 4 else { throw ProbeError("usage: DictationProbe <engine> <manifest> <out.jsonl> [model vad]") }
        let manifest = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
        let limit = ProcessInfo.processInfo.environment["PROBE_LIMIT"].flatMap(Int.init) ?? manifest.clips.count
        var engine = try await makeEngine(args)
        FileManager.default.createFile(atPath: args[3], contents: nil)
        let out = try FileHandle(forWritingTo: URL(fileURLWithPath: args[3]))
        let encoder = JSONEncoder()
        for (index, clip) in manifest.clips.prefix(limit).enumerated() {
            let start = ContinuousClock.now
            var text: String?
            var failure: String?
            do {
                text = try await engine.transcribe(clip)
            } catch {
                failure = String(describing: error)
            }
            let elapsed = (ContinuousClock.now - start) / .milliseconds(1)
            let row = Row(id: clip.id, engine: args[1], text: text, error: failure, decodeMs: elapsed)
            try out.write(contentsOf: encoder.encode(row) + Data("\n".utf8))
            if index % 25 == 0 { print("\(args[1]) \(index + 1)/\(limit)") }
        }
        try out.close()
    }

    static func makeEngine(_ args: [String]) async throws -> any Engine {
        switch args[1] {
        case "apple", "apple-bias":
            return try await AppleEngine(language: "zh-CN", biased: args[1] == "apple-bias")
        case "apple-dict", "apple-dict-bias":
            return try await DictationEngine(language: "zh-CN", biased: args[1] == "apple-dict-bias")
        case "tinyasr-live", "tinyasr-file", "tinyasr-bias":
            guard args.count >= 6 else { throw ProbeError("tinyasr needs <model> <vad>") }
            let model = URL(fileURLWithPath: args[4])
            let vad = URL(fileURLWithPath: args[5])
            if args[1] == "tinyasr-live" { return try LiveEngine(model: model, vad: vad, language: "zh-Hans") }
            if args[1] == "tinyasr-bias" { return try BiasedEngine(model: model, vad: vad, language: "zh-Hans") }
            return try FileEngine(model: model, vad: vad, language: "zh-Hans")
        default:
            throw ProbeError("unknown engine \(args[1])")
        }
    }
}

struct ProbeError: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

// 16 kHz mono float samples (the corpus WAVs are written in that format).
func samples(_ url: URL) throws -> [Float] {
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
    let format = file.processingFormat
    guard format.sampleRate == 16000, format.channelCount == 1 else { throw ProbeError("\(url.lastPathComponent): not 16 kHz mono") }
    guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)) else {
        throw ProbeError("no buffer")
    }
    try file.read(into: buffer)
    guard let channel = buffer.floatChannelData?[0] else { throw ProbeError("no channel data") }
    return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
}

// The performance cores, as TinyASRDictation sets them.
var performanceCores: Int {
    var cores: Int32 = 0
    var size = MemoryLayout<Int32>.size
    guard sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) == 0, cores > 0 else { return 2 }
    return Int(cores)
}

struct LiveEngine: Engine {
    let model: TinyASRModel
    let language: String

    init(model: URL, vad: URL, language: String) throws {
        self.model = try TinyASRModel(model: model, vad: vad, threads: performanceCores)
        self.language = language
    }

    func transcribe(_ clip: Clip) async throws -> String {
        let audio = try samples(URL(fileURLWithPath: clip.wav))
        let session = try TinyASRSession(model: model, language: language)
        var transcript = TinyASRTranscript()
        var offset = 0
        while offset < audio.count {
            let end = min(offset + 1600, audio.count)
            _ = audio[offset..<end].withUnsafeBufferPointer { transcript.apply(session.push($0)) }
            offset = end
        }
        _ = transcript.apply(session.finish())
        return transcript.committed
    }
}

final class FileEngine: Engine {
    private let raw: OpaquePointer
    private let language: String

    init(model: URL, vad: URL, language: String) throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let raw = tinyasr_load_file(model.path, vad.path, &message, message.count) else {
            throw ProbeError(String(decoding: message.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self))
        }
        tinyasr_set_threads(raw, UInt32(performanceCores))
        self.raw = raw
        self.language = language
    }

    deinit { tinyasr_free(raw) }

    func transcribe(_ clip: Clip) async throws -> String {
        let audio = try samples(URL(fileURLWithPath: clip.wav))
        var message = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(raw, language, 0, &message, message.count) else { throw ProbeError("tinyasr_file_new failed") }
        defer { tinyasr_file_free(file) }
        var pieces: [String] = []
        audio.withUnsafeBufferPointer { buffer in
            var offset = 0
            while offset < buffer.count, let base = buffer.baseAddress {
                let count = min(16000, buffer.count - offset)
                tinyasr_file_push(file, base + offset, count)
                offset += count
                pieces += Self.drain(file)
            }
        }
        tinyasr_file_finish(file)
        pieces += Self.drain(file)
        return pieces.reduce(into: "") { text, piece in
            if let last = text.last, let first = piece.first, last.isASCII, first.isASCII, last.isLetter || last.isNumber, first.isLetter {
                text += " "
            }
            text += piece
        }
    }

    private struct Piece: Decodable {
        let text: String
    }

    private static func drain(_ file: OpaquePointer) -> [String] {
        var out: [String] = []
        while let json = tinyasr_file_next(file) {
            let pieces = (try? JSONDecoder().decode([Piece].self, from: Data(String(cString: json).utf8))) ?? []
            out += pieces.map { $0.text.trimmingCharacters(in: .whitespaces) }
        }
        return out
    }
}

struct AppleEngine: Engine {
    let locale: Locale
    let biased: Bool

    init(language: String, biased: Bool) async throws {
        self.biased = biased
        guard SpeechTranscriber.isAvailable else { throw ProbeError("SpeechTranscriber is not available on this Mac") }
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
            throw ProbeError("SpeechTranscriber has no \(language)")
        }
        self.locale = locale
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [Self.transcriber(locale)]) {
            try await request.downloadAndInstall()
        }
    }

    // The options SpeechDictation uses in the app.
    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
    }

    func transcribe(_ clip: Clip) async throws -> String {
        let transcriber = Self.transcriber(locale)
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
