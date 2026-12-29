public struct TinyASRTranscript: Sendable {
    public enum Update: Equatable, Sendable {
        case final(String)
        case live(String)
    }

    public private(set) var committed = ""

    public init() {}

    public mutating func apply(_ events: [TinyASREvent]) -> [Update] {
        var updates: [Update] = []
        for event in events {
            switch event {
            case .commit(let words):
                let piece = Self.render(words, after: committed)
                guard !piece.isEmpty else { continue }
                committed += piece
                updates.append(.final(piece))
            case .partial(let words):
                updates.append(.live(Self.render(words, after: committed)))
            case .replace, .endOfTurn:
                continue
            }
        }
        return updates
    }

    static func render(_ words: [TinyASRWord], after prefix: String) -> String {
        var out = ""
        for word in words {
            let previous = out.last ?? prefix.last
            let text = dropStrayPeriods(word.text, after: previous)
            guard let first = text.first else { continue }
            if let previous, !word.join, !previous.isWhitespace, !isCJK(previous), !isCJK(first) {
                out += " "
            }
            out += text
        }
        return out
    }

    // The Japanese model ends a sentence with "。." at a pause.
    private static func dropStrayPeriods(_ text: String, after previous: Character?) -> String {
        var out = ""
        var last = previous
        for character in text {
            if character == ".", let last, "。！？".contains(last) { continue }
            out.append(character)
            last = character
        }
        return out
    }

    // Chinese and Japanese are written without spaces between words, or after their punctuation.
    private static func isCJK(_ character: Character) -> Bool {
        character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3000...0x30FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0xFF00...0xFFEF: true
            default: false
            }
        }
    }
}
