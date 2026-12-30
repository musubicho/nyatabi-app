import Foundation
import NaturalLanguage

// On-device, model-free fixes for bookkeeping dictation, aligned to the open ledger. Three rules, in order:
// 1. member: a span in a "who" slot (X 付的, X 请客, X 先垫, 记在 X 名下, 和 X 分) that sounds like a ledger member becomes
//    that member (李祖母 → razumi, 奶口 → nuka);
// 2. slot: the bookkeeping words recognizers mishear after a person (负的 → 付的, 粉 → 分, 评分 → 平分, 先定 → 先垫);
// 3. name: a span that sounds like a merchant or place of the ledger becomes it, unless the span is an ordinary word or
//    cuts through one (word segmentation by NaturalLanguage).
struct RuleEdit: Codable {
    var rule: String
    var from: String
    var to: String
}

struct DomainRules {
    let members: [String]
    let names: PhoneticMatcher

    init(members: [String], names: [String]) {
        self.members = members
        var tuning = PhoneticMatcher.Tuning()
        tuning.foldLiquids = true
        let memberSet = Set(members.map { $0.lowercased() })
        self.names = PhoneticMatcher(terms: names.filter { !memberSet.contains($0.lowercased()) }, tuning: tuning)
    }

    func apply(_ text: String) -> (text: String, edits: [RuleEdit]) {
        var edits: [RuleEdit] = []
        var result = fixMembers(text, &edits)
        result = fixSlotWords(result, &edits)
        result = fixNames(result, &edits)
        return (result, edits)
    }

    // MARK: members

    // Words that open or close a "who" slot right after the person.
    static let slotHeads = ["请客", "请大家", "先垫", "垫", "买", "刷", "自己", "没吃", "欠", "名下", "订", "现在", "和", "那份", "的那份"]
    static let pronouns: Set<String> = ["我", "你", "他", "她", "大家", "我们", "你们", "他们", "谁", "自己", "一起"]

    func isSlot(_ chars: [Character], at index: Int) -> Bool {
        guard index < chars.count else { return false }
        if PhoneticMatcher.isHan(chars[index]) {
            let sound = PhoneticMatcher.latin(String(chars[index]))
            if sound == "fu" || sound == "fen" { return true }
        }
        let rest = String(chars[index...])
        return Self.slotHeads.contains { rest.hasPrefix($0) }
    }

    func fixMembers(_ text: String, _ edits: inout [RuleEdit]) -> String {
        var chars = Array(text)
        var index = 1
        while index < chars.count {
            if isSlot(chars, at: index), let (start, stop, member) = member(before: index, in: chars) {
                edits.append(RuleEdit(rule: "member", from: String(chars[start..<stop]), to: member))
                chars.replaceSubrange(start..<stop, with: Array(member))
                index = start + member.count + (index - stop) + 1
                continue
            }
            index += 1
        }
        return String(chars)
    }

    // The member the last one to four units before the slot sound like: exact skeletons first, then one letter off.
    func member(before end: Int, in chars: [Character]) -> (Int, Int, String)? {
        var stop = end
        while stop > 0, chars[stop - 1] == " " { stop -= 1 }
        var clause = stop
        while clause > 0, chars[clause - 1].isLetter || chars[clause - 1].isNumber || chars[clause - 1] == " " { clause -= 1 }
        let units = PhoneticMatcher.units(String(chars[clause..<stop]))
        guard !units.isEmpty else { return nil }
        for loose in [false, true] {
            for size in 1...min(4, units.count) {
                let window = units.suffix(size)
                let start = clause + (window.first?.start ?? 0)
                let span = String(chars[start..<stop]).trimmingCharacters(in: .whitespaces)
                if Self.pronouns.contains(span) { return nil }
                if members.contains(where: { PhoneticMatcher.squash($0) == PhoneticMatcher.squash(span) }) { return nil }
                let raw = window.map(\.sound).joined()
                let latin = window.contains { !$0.han }
                if let member = members.first(where: { matches(raw: raw, latin: latin, units: size, member: $0, loose: loose) }) {
                    return (start, stop, member)
                }
            }
        }
        return nil
    }

    func matches(raw: String, latin: Bool, units: Int, member: String, loose: Bool) -> Bool {
        let memberUnits = PhoneticMatcher.units(member)
        let memberRaw = memberUnits.map(\.sound).joined()
        if memberUnits.contains(where: \.han) {
            // Han names (娜娜, 老王) are common syllables: the whole reading must match, syllable for syllable.
            return !loose && units == memberUnits.count && PhoneticMatcher.fold(raw, liquids: true) == PhoneticMatcher.fold(memberRaw, liquids: true)
        }
        let heard = Self.skeleton(raw, latin: latin)
        let name = Self.skeleton(memberRaw, latin: true)
        guard name.count >= 2, heard.first == name.first else { return false }
        if heard == name { return true }
        // One consonant swapped, never dropped: 运输母 (nsm) still reads as razumi (nzm), 按照 (nz) does not.
        return loose && name.count >= 3 && heard.count == name.count && PhoneticMatcher.similarity(heard, name) >= 1 - 1 / Double(name.count) - 0.001
    }

    // Consonants only, after folding the sounds Mandarin speakers mix up (razumi, 李祖母 and 你祖母 all give nzm).
    static func skeleton(_ sound: String, latin: Bool) -> String {
        var folded = PhoneticMatcher.fold(sound, liquids: true)
        if latin { folded = folded.replacingOccurrences(of: "c", with: "k") }
        var out = ""
        for character in folded where !"aeiouy".contains(character) && out.last != character { out.append(character) }
        return out
    }

    // MARK: slot words

    func fixSlotWords(_ text: String, _ edits: inout [RuleEdit]) -> String {
        var chars = Array(text)
        let closers: Set<Character> = ["的", "了", "，", "。", "？", "！", ",", ".", " ", "钱"]
        for index in chars.indices where PhoneticMatcher.isHan(chars[index]) {
            let next = index + 1 < chars.count ? chars[index + 1] : "。"
            let sound = PhoneticMatcher.latin(String(chars[index]))
            let target: Character? = sound == "fu" && chars[index] != "付" ? "付" : sound == "fen" && !"分份".contains(chars[index]) ? "分" : nil
            guard let target, closers.contains(next), afterPerson(chars, index) else { continue }
            edits.append(RuleEdit(rule: "slot", from: String(chars[index]), to: String(target)))
            chars[index] = target
        }
        var result = String(chars)
        for (from, to, before) in [("评分", "平分", "人个们俩两三四五六"), ("先定", "先垫", "")] {
            var search = result.startIndex
            while let range = result.range(of: from, range: search..<result.endIndex) {
                let previous = range.lowerBound > result.startIndex ? result[result.index(before: range.lowerBound)] : " "
                if before.isEmpty || before.contains(previous) {
                    edits.append(RuleEdit(rule: "slot", from: from, to: to))
                    result.replaceSubrange(range, with: to)
                }
                search = result.index(range.lowerBound, offsetBy: to.count)
            }
        }
        return result
    }

    func afterPerson(_ chars: [Character], _ index: Int) -> Bool {
        let before = String(chars[..<index]).trimmingCharacters(in: .whitespaces).lowercased()
        return members.contains { before.hasSuffix($0.lowercased()) } || Self.pronouns.contains { before.hasSuffix($0) }
    }

    // MARK: names

    func fixNames(_ text: String, _ edits: inout [RuleEdit]) -> String {
        let candidates = names.candidates(in: text, limit: 1)
        guard !candidates.isEmpty else { return text }
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.setLanguage(.simplifiedChinese)
        tokenizer.string = text
        var bounds: Set<Int> = [0, text.count]
        var words = Set<String>()
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let start = text.distance(from: text.startIndex, to: range.lowerBound)
            let end = text.distance(from: text.startIndex, to: range.upperBound)
            bounds.formUnion([start, end])
            words.insert("\(start)-\(end)")
            return true
        }
        var chars = Array(text)
        for candidate in candidates.sorted(by: { $0.start > $1.start }) {
            guard bounds.contains(candidate.start), bounds.contains(candidate.end) else { continue }  // cuts through a word
            if words.contains("\(candidate.start)-\(candidate.end)") { continue }  // an ordinary word: 早上, 市场
            // A two-syllable name is too easy to hear in ordinary speech (也想 for 夜宵): only an exact reading counts.
            if candidate.score < 0.999, PhoneticMatcher.units(candidate.term).count <= 2 { continue }
            if candidate.term.contains(where: PhoneticMatcher.isKana), !candidate.span.contains(where: PhoneticMatcher.isKana) { continue }
            let ahead = String(chars[candidate.start..<min(chars.count, candidate.start + candidate.term.count)])
            if PhoneticMatcher.squash(ahead) == PhoneticMatcher.squash(candidate.term) { continue }  // 大阪周游 + 卡
            // A numeral before a measure word is a number, not part of a name (特急三个人).
            if let last = candidate.span.last, "一二三四五六七八九十两".contains(last), candidate.end < chars.count, "个人张杯晚位块份".contains(chars[candidate.end]) { continue }
            edits.append(RuleEdit(rule: "name", from: candidate.span, to: candidate.term))
            chars.replaceSubrange(candidate.start..<candidate.end, with: Array(candidate.term))
        }
        return String(chars)
    }
}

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
    var fixed: DomainRules?
    if let ledgers, let ledger {
        let all = try JSONDecoder().decode([String: LedgerNames].self, from: Data(contentsOf: URL(fileURLWithPath: ledgers)))
        guard let names = all[ledger] else { throw ProbeError("no ledger \(ledger)") }
        let parts = (names.merchants + names.places).flatMap { $0.split(separator: " ").map(String.init) }.filter { $0.first.map { !$0.isNumber && $0 != "×" } ?? false }
        fixed = DomainRules(members: names.members, names: parts)
    }
    let engine = URL(fileURLWithPath: out).deletingPathExtension().lastPathComponent
    var lines: [String] = []
    var changed = 0
    for clip in clips {
        guard let text = texts[clip.id], !text.isEmpty else { continue }
        let started = Date()
        let domain = fixed ?? DomainRules(members: clip.members ?? [], names: clip.terms ?? [])
        let result = domain.apply(text)
        if !result.edits.isEmpty { changed += 1 }
        let row = RuleRow(id: clip.id, engine: engine, text: result.text, error: nil, decodeMs: Date().timeIntervalSince(started) * 1000, edits: result.edits)
        lines.append(String(decoding: try JSONEncoder().encode(row), as: UTF8.self))
    }
    try (lines.joined(separator: "\n") + "\n").write(toFile: out, atomically: true, encoding: .utf8)
    print("\(engine): \(changed)/\(lines.count) changed")
}
