import UIKit
import UniformTypeIdentifiers

// What a Markdown message reads as where formatting can't show: previews, banners, pushes, copied text.
enum MarkdownPlain {
    enum Block: Equatable {
        case text, heading, bullet, ordered(String), quote
    }

    // Compiled once and only read; NSRegularExpression matching is thread-safe.
    nonisolated(unsafe) private static let blocks: [(NSRegularExpression?, (String) -> Block)] = [
        (try? NSRegularExpression(pattern: #"^#{1,6}\s+"#), { _ in .heading }),
        (try? NSRegularExpression(pattern: #"^\s*[-*+]\s+"#), { _ in .bullet }),
        (try? NSRegularExpression(pattern: #"^\s*(\d{1,9})\.\s+"#), { .ordered($0) }),
        (try? NSRegularExpression(pattern: #"^>\s?"#), { _ in .quote }),
    ]

    static func lines(_ markdown: String) -> [(block: Block, text: String)] {
        markdown.components(separatedBy: "\n").map { line in
            let ns = line as NSString
            for (regex, block) in blocks {
                guard let match = regex?.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { continue }
                let number = match.numberOfRanges > 1 && match.range(at: 1).location != NSNotFound ? ns.substring(with: match.range(at: 1)) : ""
                return (block(number), ns.substring(from: match.range.length))
            }
            return (.text, line)
        }
    }

    static func inline(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }

    static func prefix(_ block: Block) -> String {
        switch block {
        case .bullet: "• "
        case .ordered(let number): "\(number). "
        case .text, .heading, .quote: ""
        }
    }

    static func text(_ markdown: String) -> String {
        lines(markdown).map { prefix($0.block) + String(inline($0.text).characters) }.joined(separator: "\n")
    }

    // Other apps get the plain reading; pasting back into a composer keeps the formatting.
    static func copy(_ markdown: String) {
        UIPasteboard.general.items = [[UTType.utf8PlainText.identifier: text(markdown), "net.daringfireball.markdown": markdown]]
    }
}
