import Foundation

// Used by LedgerDictationRules; the dictation bench compiles this file too (Packages/Harness/evals/dictation/Probe).
// Finds spans of a transcript that sound like a known term (a ledger member, merchant, place, or a dictionary entry)
// but are written differently, using only the system's transliteration: Han characters become pinyin (Japanese kanji
// too), kana become romaji, Latin stays as it is. Each candidate is "replace this span with that term"; a model or the
// user then decides whether to take it.
struct PhoneticCandidate: Codable, Equatable {
    var start: Int  // Character offsets in the transcript
    var end: Int
    var span: String
    var term: String
    var score: Double
}

struct PhoneticMatcher {
    struct Unit {
        var start: Int
        var end: Int
        var sound: String
        var han: Bool
    }

    struct Term {
        var text: String
        var sound: String
        var units: Int
        var han: Bool
        var raw: String
        var simplified: String
        var display: String  // what replaces the span: Han terms in simplified characters, like the transcript
    }

    struct Tuning {
        var threshold = 0.8       // same script
        var crossThreshold = 0.85 // a Han span for a Latin term, or the other way round
        var minSound = 5          // shortest folded sound a term may have
        var foldLiquids = false   // also fold r/l and l/n
    }

    let terms: [Term]
    let tuning: Tuning

    init(terms: [String], tuning: Tuning = Tuning()) {
        self.tuning = tuning
        var seen = Set<String>()
        self.terms = terms.compactMap { text in
            let units = Self.units(text)
            let raw = units.map(\.sound).joined()
            let sound = Self.fold(raw, liquids: tuning.foldLiquids)
            guard sound.count >= tuning.minSound, seen.insert(sound + "|" + text.lowercased()).inserted else { return nil }
            return Term(text: text, sound: sound, units: units.count, han: units.contains(where: \.han), raw: raw, simplified: Self.simplified(text),
                        display: units.contains(where: \.han) ? Self.hans(text) : text)
        }
    }

    func candidates(in transcript: String, limit: Int = 3) -> [PhoneticCandidate] {
        let characters = Array(transcript)
        let units = Self.units(transcript)
        var found: [PhoneticCandidate] = []
        for term in terms {
            let sizes = term.han ? max(1, term.units - 1)...(term.units + 1) : 1...4
            for size in sizes where size <= units.count {
                for first in 0...(units.count - size) {
                    let window = units[first..<(first + size)]
                    guard Self.contiguous(window, in: characters) else { continue }
                    let start = window.first?.start ?? 0
                    let end = window.last?.end ?? 0
                    let span = String(characters[start..<end])
                    if Self.squash(span) == Self.squash(term.text) { continue }
                    let raw = window.map(\.sound).joined()
                    let sound = Self.fold(raw, liquids: tuning.foldLiquids)
                    let cross = window.contains(where: \.han) != term.han
                    // The span already says the term in simplified characters (黑门市场 for 黒門市場): not a misrecognition.
                    if !cross, Self.squash(span).contains(term.simplified) { continue }
                    // A lone Han character is too short to stand for a term.
                    if window.count == 1, window.first?.han == true { continue }
                    let score = Self.similarity(sound, term.sound)
                    if score >= (cross ? tuning.crossThreshold : tuning.threshold) { found.append(PhoneticCandidate(start: start, end: end, span: span, term: term.display, score: score)) }
                }
            }
        }
        // Best first; a span keeps its top few terms, and overlapping spans keep the better one.
        found.sort { $0.score != $1.score ? $0.score > $1.score : ($0.end - $0.start) > ($1.end - $1.start) }
        var kept: [PhoneticCandidate] = []
        for candidate in found {
            let same = kept.filter { $0.start == candidate.start && $0.end == candidate.end }
            if !same.isEmpty {
                if same.count < limit, !same.contains(where: { $0.term == candidate.term }) { kept.append(candidate) }
                continue
            }
            if kept.contains(where: { $0.start < candidate.end && candidate.start < $0.end }) { continue }
            kept.append(candidate)
        }
        return kept.sorted { $0.start < $1.start }
    }

    // Han one character at a time, a kana run or a Latin/digit word as one unit; punctuation and spaces are gaps.
    static func units(_ text: String) -> [Unit] {
        let characters = Array(text)
        var units: [Unit] = []
        var index = 0
        while index < characters.count {
            let character = characters[index]
            if isHan(character) {
                units.append(Unit(start: index, end: index + 1, sound: latin(String(character)), han: true))
                index += 1
            } else if isKana(character) || isWord(character) {
                let kana = isKana(character)
                var end = index + 1
                while end < characters.count, kana ? isKana(characters[end]) : isWord(characters[end]) { end += 1 }
                units.append(Unit(start: index, end: end, sound: latin(String(characters[index..<end])), han: false))
                index = end
            } else {
                index += 1
            }
        }
        return units
    }

    static func latin(_ text: String) -> String {
        let string = NSMutableString(string: text)
        CFStringTransform(string, nil, kCFStringTransformToLatin, false)
        CFStringTransform(string, nil, kCFStringTransformStripDiacritics, false)
        return (string as String).lowercased().filter { $0.isLetter || $0.isNumber }
    }

    // Sounds Mandarin speakers and recognizers mix up, folded together.
    static func fold(_ sound: String, liquids: Bool = false) -> String {
        var folded = sound
        let pairs = [("zh", "z"), ("ch", "c"), ("sh", "s"), ("ng", "n"), ("v", "w"), ("ph", "f"), ("th", "t")] + (liquids ? [("r", "l"), ("l", "n")] : [])
        for (from, to) in pairs {
            folded = folded.replacingOccurrences(of: from, with: to)
        }
        return folded
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        var previous = Array(0...y.count)
        for i in 1...max(x.count, 1) where !x.isEmpty {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...max(y.count, 1) where !y.isEmpty {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return 1 - Double(previous[y.count]) / Double(max(x.count, y.count, 1))
    }

    // Traditional and Japanese forms to simplified Chinese; Hant-Hans misses the Japanese shinjitai below.
    static let shinjitai: [Character: Character] = ["黒": "黑", "桜": "樱", "広": "广", "沢": "泽", "浜": "滨", "辺": "边", "県": "县",
                                                     "鉄": "铁", "関": "关", "戸": "户", "恵": "惠", "歩": "步", "斎": "斋", "様": "样",
                                                     "売": "卖", "楽": "乐", "気": "气", "図": "图", "発": "发", "駅": "驿", "国": "国"]

    static let keep: Set<Character> = ["阪"]

    static func hans(_ text: String) -> String {
        let hans = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        // Hant-Hans also rewrites some simplified characters (大阪 → 大坂); keep the original ones.
        return String(zip(text, hans).map { original, converted in keep.contains(original) ? original : (shinjitai[converted] ?? converted) })
    }

    static func simplified(_ text: String) -> String { squash(hans(text)) }

    static func squash(_ text: String) -> String { text.lowercased().filter { $0.isLetter || $0.isNumber } }

    // No punctuation between the units (spaces are fine).
    static func contiguous(_ window: ArraySlice<Unit>, in characters: [Character]) -> Bool {
        zip(window, window.dropFirst()).allSatisfy { left, right in
            characters[left.end..<right.start].allSatisfy { $0 == " " }
        }
    }

    static func isHan(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xF900...0xFAFF).contains($0.value) }
    }

    static func isKana(_ character: Character) -> Bool {
        character.unicodeScalars.allSatisfy { (0x3040...0x30FF).contains($0.value) }
    }

    static func isWord(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber)
    }
}
