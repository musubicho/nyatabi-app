import Foundation
import Lexical
import LexicalMarkdown

// Text typed or pasted as plain text can hold Markdown syntax (3*1000, "- 500 taxi", "# of people").
// The export escapes it so the bubble, the assistant, the group and the push read exactly what the composer showed.
extension ComposerMarkdown {
    static let exporter = MarkdownExporter(
        transformers: [.element(literalParagraph)] + MarkdownTransformer.standard,
        escapesText: true,
        preservesNewlines: true
    )

    private static let blockStarts: [NSRegularExpression] = [
        #"^[-+*](?=\s|$)"#, #"^#{1,6}(?=\s|$)"#, #"^>"#, #"^([-*_])\s*(?:\1\s*){2,}$"#, #"^=+\s*$"#,
    ].compactMap { try? NSRegularExpression(pattern: $0) }
    private static let orderedStart = try? NSRegularExpression(pattern: #"^(\d{1,9})([.)])(?=\s|$)"#)

    @Sendable private static func literalParagraph(_ node: Node, _ children: ExportChildren) -> String? {
        guard let paragraph = node as? ParagraphNode else { return nil }
        return children(paragraph).components(separatedBy: "\n").map(escapeBlockStart).joined(separator: "\n")
    }

    static func escapeBlockStart(_ line: String) -> String {
        let indent = line.prefix { $0 == " " || $0 == "\t" }
        let columns = indent.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = String(line.dropFirst(indent.count))
        // Four columns of indentation start a code block; non-breaking spaces keep the look without the meaning.
        let lead = columns >= 4 ? String(repeating: "\u{00A0}", count: columns) : String(indent)
        let range = NSRange(location: 0, length: (rest as NSString).length)
        if blockStarts.contains(where: { $0.firstMatch(in: rest, range: range) != nil }) { return lead + "\\" + rest }
        if let match = orderedStart?.firstMatch(in: rest, range: range) {
            let number = (rest as NSString).substring(with: match.range(at: 1))
            return lead + number + "\\" + (rest as NSString).substring(from: match.range(at: 1).length)
        }
        return lead + rest
    }
}
