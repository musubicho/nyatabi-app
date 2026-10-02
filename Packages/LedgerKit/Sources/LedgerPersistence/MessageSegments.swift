import Foundation

extension Message {
    public var segments: [String] { Self.segments(text) }

    public static func segments(_ text: String) -> [String] {
        var segments: [String] = []
        var previousIsList = false
        for part in text.split(separator: breakPattern) {
            let paragraph = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !paragraph.isEmpty else { continue }
            let list = paragraph.split(separator: "\n", omittingEmptySubsequences: false).allSatisfy { $0.firstMatch(of: listItem) != nil }
            if list && previousIsList { segments[segments.count - 1] += "\n" + paragraph } else { segments.append(paragraph) }
            previousIsList = list
        }
        return segments
    }

    nonisolated(unsafe) private static let breakPattern = /<next\/>|\n[ \t]*\n/
    nonisolated(unsafe) private static let listItem = /^\s*([-*•]\s|\d+[.)]\s|\d+、)/
}
