import SwiftUI
import UIKit

struct PromptBlockList: View {
    var blocks: [PromptBlock]
    var expanded: Binding<Set<Int>>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(blocks.enumerated()), id: \.element.id) { index, block in
                if index > 0 { Divider().padding(.leading, Spacing.l) }
                let open = expanded?.wrappedValue.contains(block.id) ?? true
                PromptBlockRow(block: block, open: open)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        guard let expanded else { return }
                        withAnimation(.snappy) {
                            if open { expanded.wrappedValue.remove(block.id) } else { expanded.wrappedValue.insert(block.id) }
                        }
                    }
                    .contextMenu {
                        Button("Copy", systemImage: "doc.on.doc") {
                            if let image = block.image { UIPasteboard.general.image = image } else { UIPasteboard.general.string = block.text }
                        }
                    }
                if block.cacheMark { cacheMark }
            }
        }
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
    }

    private var cacheMark: some View {
        HStack(spacing: Spacing.s) {
            dashes
            Text(verbatim: "cache_control").font(.caption2.weight(.semibold))
            dashes.frame(width: 16)
        }
        .foregroundStyle(Color.kin)
        .padding(.horizontal, Spacing.l)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .accessibilityLabel("Cache breakpoint")
    }

    private var dashes: some View {
        Line().stroke(Color.kin.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).frame(height: 1.5)
    }
}

private struct Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: 0, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

private struct PromptBlockRow: View {
    var block: PromptBlock
    var open: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: open ? Spacing.s : Spacing.xs) {
            header
            content
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: style.symbol)
            Text(verbatim: style.label).fontWeight(.semibold)
            if let name = style.name {
                Text(verbatim: name).font(.caption.monospaced().weight(.semibold)).foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            Text(verbatim: "≈" + UsageFormat.tokens(block.tokens)).foregroundStyle(.secondary).monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(style.tint)
        .lineLimit(1)
    }

    @ViewBuilder private var content: some View {
        switch block.kind {
        case .user, .assistant:
            Text(verbatim: block.text)
                .font(.subheadline)
                .lineLimit(open ? nil : 3)
        case .image:
            image
        case .toolCall where open && !block.arguments.isEmpty:
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: Spacing.m, verticalSpacing: 6) {
                ForEach(Array(block.arguments.enumerated()), id: \.offset) { _, argument in
                    GridRow {
                        Text(verbatim: argument.key).font(.caption.monospaced()).foregroundStyle(.secondary)
                        Text(verbatim: argument.value).font(.footnote).textSelection(.enabled)
                    }
                }
            }
        case .toolCall:
            Text(verbatim: block.arguments.map { "\($0.key) \($0.value)" }.joined(separator: " · "))
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        case .context where open:
            code(Self.highlighted(block.text))
        default:
            if open {
                code(AttributedString(block.text))
            } else {
                Text(verbatim: block.text.replacing(/\s+/, with: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func code(_ text: AttributedString) -> some View {
        Text(text)
            .font(.caption.monospaced())
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 10)
            .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    @ViewBuilder private var image: some View {
        if let uiImage = block.image {
            let meta = Text(verbatim: "\(block.mimeType ?? "image") · \(Int(uiImage.size.width * uiImage.scale))×\(Int(uiImage.size.height * uiImage.scale)) · \(ByteCountFormatter.string(fromByteCount: Int64(block.imageBytes), countStyle: .file))")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if open {
                Image(uiImage: uiImage).resizable().scaledToFit().clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                meta
            } else {
                HStack(spacing: Spacing.m) {
                    Image(uiImage: uiImage).resizable().scaledToFill().frame(width: 44, height: 44)
                        .clipShape(RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                    meta
                }
            }
        } else {
            Text("Image could not be decoded").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private var style: (symbol: String, label: String, name: String?, tint: Color) {
        switch block.kind {
        case .context(let tag): ("curlybraces", tag, nil, .kin)
        case .user: ("person", "user", nil, .secondary)
        case .assistant: ("sparkle", "assistant", nil, .secondary)
        case .thinking: ("brain", "thinking", nil, .secondary)
        case .toolCall(let name): ("chevron.left.forwardslash.chevron.right", "tool call", name, .secondary)
        case .toolResult(let name): ("arrow.uturn.backward", "tool result", name, .secondary)
        case .image: ("photo", "image", nil, .secondary)
        case .other(let type): ("questionmark.square.dashed", type, nil, .secondary)
        }
    }

    private static func highlighted(_ text: String) -> AttributedString {
        var result = AttributedString()
        var cursor = text.startIndex
        for match in text.matches(of: /<\/?[A-Za-z_][^>]*>/) {
            result += AttributedString(text[cursor..<match.range.lowerBound])
            var tag = AttributedString(text[match.range])
            tag.foregroundColor = .kin
            result += tag
            cursor = match.range.upperBound
        }
        result += AttributedString(text[cursor...])
        return result
    }
}
