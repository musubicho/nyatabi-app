import Foundation

public struct TinyASRWord: Equatable, Sendable, Decodable {
    public let text: String
    public let start: Double
    public let end: Double
    // true when written without a space before it: the rest of a word, punctuation.
    public let join: Bool

    public init(_ text: String, start: Double = 0, end: Double = 0, join: Bool = false) {
        self.text = text
        self.start = start
        self.end = end
        self.join = join
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decode(String.self, forKey: .text)
        start = try container.decodeIfPresent(Double.self, forKey: .start) ?? 0
        end = try container.decodeIfPresent(Double.self, forKey: .end) ?? 0
        join = try container.decodeIfPresent(Bool.self, forKey: .join) ?? false
    }

    private enum CodingKeys: String, CodingKey { case text, start, end, join }
}

public enum TinyASREvent: Equatable, Sendable {
    case commit([TinyASRWord])
    // Each partial replaces the previous one.
    case partial([TinyASRWord])
    // Only sent with paragraphing on, which the app leaves off.
    case replace([TinyASRWord])
    case endOfTurn(at: Double, probability: Double)

    public static func parse(_ json: String) -> [TinyASREvent] {
        guard let data = json.data(using: .utf8), let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return [] }
        return raw.compactMap { event in
            switch event.type {
            case "commit": .commit(event.words ?? [])
            case "partial": .partial((event.open ?? []) + (event.tail ?? []))
            case "replace": .replace(event.words ?? [])
            case "eou": .endOfTurn(at: event.at ?? 0, probability: event.p ?? 0)
            default: nil
            }
        }
    }

    private struct Raw: Decodable {
        let type: String
        let words: [TinyASRWord]?
        let open: [TinyASRWord]?
        let tail: [TinyASRWord]?
        let at: Double?
        let p: Double?
    }
}
