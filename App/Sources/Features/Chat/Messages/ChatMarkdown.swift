import UIKit

enum ChatMarkdownBlock {
    case text(AttributedString)
    case heading(AttributedString)
    case item(marker: String, depth: Int, text: AttributedString)
    case quote(AttributedString)
    case code(String)
    case table(alignments: [NSTextAlignment], rows: [[AttributedString]])
    case rule

    static func parse(_ markdown: String) -> [ChatMarkdownBlock] {
        guard let source = try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .full)) else {
            return [.text(AttributedString(markdown))]
        }
        var blocks: [ChatMarkdownBlock] = []
        var keys: [Int] = []
        var rowKeys: [Int] = []
        for run in source.runs {
            let components = run.presentationIntent?.components ?? []
            var piece = AttributedString(source[run.range])
            if let inline = run.inlinePresentationIntent, inline.contains(.softBreak) || inline.contains(.lineBreak) {
                piece = AttributedString("\n")
            }
            if let table = components.first(where: { if case .table = $0.kind { true } else { false } }) {
                guard case .table(let columns) = table.kind else { continue }
                let row = components.first { switch $0.kind { case .tableRow, .tableHeaderRow: true; default: false } }?.identity ?? 0
                let column = components.lazy.compactMap { if case .tableCell(let index) = $0.kind { index } else { nil } }.first ?? 0
                if keys.last != table.identity {
                    keys.append(table.identity)
                    rowKeys = []
                    blocks.append(.table(alignments: columns.map(\.horizontal), rows: []))
                }
                guard case .table(let alignments, var rows) = blocks.removeLast() else { continue }
                if rowKeys.last != row {
                    rowKeys.append(row)
                    rows.append(Array(repeating: AttributedString(), count: columns.count))
                }
                if rows[rows.count - 1].indices.contains(column) { rows[rows.count - 1][column] += piece }
                blocks.append(.table(alignments: alignments, rows: rows))
                continue
            }
            let key = components.first?.identity ?? -1
            if keys.last == key, let last = blocks.popLast() {
                blocks.append(last.appending(piece))
                continue
            }
            keys.append(key)
            blocks.append(block(for: components, text: piece))
        }
        return blocks
    }

    private static func block(for components: [PresentationIntent.IntentType], text: AttributedString) -> ChatMarkdownBlock {
        for (index, component) in components.enumerated() {
            switch component.kind {
            case .codeBlock: return .code(String(text.characters))
            case .thematicBreak: return .rule
            case .header: return .heading(text)
            case .blockQuote: return .quote(text)
            case .listItem(let ordinal):
                let ordered = components.dropFirst(index + 1).first.map { if case .orderedList = $0.kind { true } else { false } } ?? false
                let depth = components.filter { if case .listItem = $0.kind { true } else { false } }.count - 1
                return .item(marker: ordered ? "\(ordinal)." : "•", depth: depth, text: text)
            default: continue
            }
        }
        return .text(text)
    }

    private func appending(_ piece: AttributedString) -> ChatMarkdownBlock {
        switch self {
        case .text(let text): .text(text + piece)
        case .heading(let text): .heading(text + piece)
        case .item(let marker, let depth, let text): .item(marker: marker, depth: depth, text: text + piece)
        case .quote(let text): .quote(text + piece)
        case .code(let code): .code(code + String(piece.characters))
        case .table, .rule: self
        }
    }
}

private extension PresentationIntent.TableColumn {
    var horizontal: NSTextAlignment {
        switch alignment {
        case .center: .center
        case .right: .right
        default: .left
        }
    }
}
