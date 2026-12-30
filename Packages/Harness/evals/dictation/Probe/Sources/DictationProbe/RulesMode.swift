import Foundation

// DictationProbe rules <manifest> <hyps.jsonl> <out.jsonl> [<ledgers.json> <ledger>]: DomainRules on each transcript, with
// the clip's members and terms, or every clip against one ledger of ledgers.json (to count edits on unrelated speech).
struct RuleRow: Encodable {
    let id: String
    let engine: String
    let text: String
    let error: String?
    let decodeMs: Double
    let edits: [RuleEdit]
}

struct LedgerNames: Decodable {
    let members: [String]
    let merchants: [String]
    let places: [String]
}

func rules(manifest: String, hyps: String, out: String, ledgers: String?, ledger: String?) throws {
    let clips = try JSONDecoder().decode(Manifest.self, from: Data(contentsOf: URL(fileURLWithPath: manifest))).clips
    let rows = try String(contentsOfFile: hyps, encoding: .utf8).split(separator: "\n").map { try JSONDecoder().decode(HypRow.self, from: Data($0.utf8)) }
    let texts = Dictionary(rows.map { ($0.id, $0.text ?? "") }, uniquingKeysWith: { _, last in last })
    var fixed: LedgerDictationRules?
    if let ledgers, let ledger {
        let all = try JSONDecoder().decode([String: LedgerNames].self, from: Data(contentsOf: URL(fileURLWithPath: ledgers)))
        guard let names = all[ledger] else { throw ProbeError("no ledger \(ledger)") }
        let parts = (names.merchants + names.places).flatMap { $0.split(separator: " ").map(String.init) }.filter { $0.first.map { !$0.isNumber && $0 != "×" } ?? false }
        fixed = LedgerDictationRules(members: names.members, names: parts)
    }
    let engine = URL(fileURLWithPath: out).deletingPathExtension().lastPathComponent
    var lines: [String] = []
    var changed = 0
    for clip in clips {
        guard let text = texts[clip.id], !text.isEmpty else { continue }
        let started = Date()
        let domain = fixed ?? LedgerDictationRules(members: clip.members ?? [], names: clip.terms ?? [])
        let result = domain.apply(text)
        if !result.edits.isEmpty { changed += 1 }
        let row = RuleRow(id: clip.id, engine: engine, text: result.text, error: nil, decodeMs: Date().timeIntervalSince(started) * 1000, edits: result.edits)
        lines.append(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
    }
    try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
    print("\(engine): \(changed)/\(lines.count) changed")
}
