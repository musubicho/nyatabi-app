import CTinyASR
import Foundation
import TinyASR

// The app's TinyASR live path plus context biasing: the session is made through the C API so it can take
// tinyasr_session_set_context (the app's TinyASRSession does not expose it yet). Terms go in as the title (highest
// priority), the earlier dictations as the description.
final class BiasedEngine: Engine {
    private let raw: OpaquePointer
    private let language: String

    init(model: URL, vad: URL, language: String) throws {
        var message = [CChar](repeating: 0, count: 512)
        guard let raw = tinyasr_load_file(model.path, vad.path, &message, message.count) else { throw ProbeError("tinyasr_load_file failed") }
        tinyasr_set_threads(raw, UInt32(performanceCores))
        self.raw = raw
        self.language = language
    }

    deinit { tinyasr_free(raw) }

    func transcribe(_ clip: Clip) async throws -> String {
        let audio = try samples(URL(fileURLWithPath: clip.wav))
        var message = [CChar](repeating: 0, count: 512)
        guard let session = tinyasr_session_new(raw, language, nil, 0, 0, &message, message.count) else {
            throw ProbeError("tinyasr_session_new failed")
        }
        defer { tinyasr_session_free(session) }
        // BIAS_CLEAN=1: the ledger's members alone as the title and only the earlier lines as the description (the ledger
        // summary's labels, "members: … places: …", get recognized as words once the weight goes up).
        let clean = ProcessInfo.processInfo.environment["BIAS_CLEAN"] == "1"
        let title = (clean ? (clip.members ?? []) : (clip.terms ?? [])).joined(separator: ", ")
        let description = (clean ? Array((clip.context ?? []).dropFirst()) : (clip.context ?? [])).joined(separator: "\n")
        // BIAS_SCORE: the biasing weight (default 0 = the library's 1.5).
        let score = ProcessInfo.processInfo.environment["BIAS_SCORE"].flatMap(Float.init) ?? 0
        tinyasr_session_set_context(session, title, description, nil, score)
        var transcript = TinyASRTranscript()
        let events = { (json: UnsafePointer<CChar>?) -> [TinyASREvent] in json.map { TinyASREvent.parse(String(cString: $0)) } ?? [] }
        audio.withUnsafeBufferPointer { buffer in
            var offset = 0
            while offset < buffer.count, let base = buffer.baseAddress {
                let count = min(1600, buffer.count - offset)
                _ = transcript.apply(events(tinyasr_session_push(session, base + offset, count)))
                offset += count
            }
        }
        _ = transcript.apply(events(tinyasr_session_finish(session)))
        return transcript.committed
    }
}
