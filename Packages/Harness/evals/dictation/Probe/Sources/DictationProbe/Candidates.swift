import Foundation

// DictationProbe candidates <manifest> <hyps.jsonl> <out.jsonl>: PhoneticMatcher candidates for each transcript, with the
// clip's vocabulary (its terms, plus Latin words of its context).
struct HypRow: Decodable {
    let id: String
    let text: String?
}

struct CandidateRow: Encodable {
    let id: String
    let text: String
    let candidates: [PhoneticCandidate]
}

func candidates(manifest: String, hyps: String, out: String) throws {
    let clips = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: manifest))).clips
    let rows = try String(contentsOfFile: hyps, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(HypRow.self, from: Data($0.utf8)) }
    let texts = Dictionary(rows.map { ($0.id, $0.text ?? "") }, uniquingKeysWith: { _, last in last })
    let env = ProcessInfo.processInfo.environment
    var tuning = PhoneticMatcher.Tuning()
    if let value = env["MATCH_THRESHOLD"].flatMap(Double.init) { tuning.threshold = value }
    if let value = env["MATCH_CROSS"].flatMap(Double.init) { tuning.crossThreshold = value }
    if let value = env["MATCH_MIN_SOUND"].flatMap(Int.init) { tuning.minSound = value }
    tuning.foldLiquids = env["MATCH_LIQUIDS"] == "1"
    var lines: [String] = []
    for clip in clips {
        guard let text = texts[clip.id], !text.isEmpty else { continue }
        let contextWords = (clip.context ?? []).flatMap { line in
            line.split(whereSeparator: { !($0.isASCII && ($0.isLetter || $0.isNumber)) }).map(String.init).filter { $0.count >= 3 }
        }
        let matcher = PhoneticMatcher(terms: (clip.terms ?? []) + contextWords, tuning: tuning)
        let row = CandidateRow(id: clip.id, text: text, candidates: matcher.candidates(in: text))
        lines.append(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
    }
    try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
}
