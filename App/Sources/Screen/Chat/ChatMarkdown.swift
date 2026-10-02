import Foundation
import SwiftUI

enum ChatMarkdownBlock {
    case text(AttributedString)
    case heading(AttributedString)
    case item(marker: String, depth: Int, text: AttributedString)
    case quote(AttributedString)
    case code(String)
    case table(alignments: [HorizontalAlignment], rows: [[AttributedString]])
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
    var horizontal: HorizontalAlignment {
        switch alignment {
        case .center: .center
        case .right: .trailing
        default: .leading
        }
    }
}

struct ChatMarkdownView: View {
    var blocks: [ChatMarkdownBlock]

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            ForEach(blocks.indices, id: \.self) { index in
                view(for: blocks[index])
            }
        }
    }

    @ViewBuilder
    private func view(for block: ChatMarkdownBlock) -> some View {
        switch block {
        case .text(let text):
            Text(text)
        case .heading(let text):
            Text(text).font(.headline)
        case .item(let marker, let depth, let text):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(marker).monospacedDigit().foregroundStyle(.secondary)
                Text(text)
            }
            .padding(.leading, CGFloat(depth) * 16)
        case .quote(let text):
            Text(text)
                .foregroundStyle(.secondary)
                .padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(.secondary.opacity(0.5)).frame(width: 3) }
        case .code(let code):
            Text(code.hasSuffix("\n") ? String(code.dropLast()) : code)
                .font(.callout.monospaced())
                .padding(.horizontal, 10)
                .padding(.vertical, Spacing.s)
                .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        case .table(let alignments, let rows):
            Grid(alignment: .leading, horizontalSpacing: Spacing.m, verticalSpacing: 6) {
                ForEach(rows.indices, id: \.self) { row in
                    GridRow {
                        ForEach(rows[row].indices, id: \.self) { column in
                            Text(rows[row][column])
                                .fontWeight(row == 0 ? .semibold : nil)
                                .gridColumnAlignment(alignments.indices.contains(column) ? alignments[column] : .leading)
                        }
                    }
                    if row == 0, rows.count > 1 { Divider() }
                }
            }
            .font(.subheadline)
        case .rule:
            Divider()
        }
    }
}
