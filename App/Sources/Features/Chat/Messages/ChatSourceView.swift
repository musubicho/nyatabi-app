import LedgerPersistence
import SwiftUI

struct ChatSourceView: View {
    var source: SharedSource
    @Environment(\.openURL) private var openURL

    private var link: URL? { source.kind == .link ? source.url.flatMap(URL.init(string:)) : nil }

    var body: some View {
        if let link {
            Button { openURL(link) } label: { row }
                .buttonStyle(.plain)
                .accessibilityIdentifier("chat.source")
        } else {
            row.accessibilityIdentifier("chat.source")
        }
    }

    private var row: some View {
        HStack(spacing: Spacing.m) {
            MusubiIcon(symbol: source.kind == .link ? "link" : "doc.text.image", size: 18, monochrome: true)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(source.title).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .frame(maxWidth: 280, minHeight: 56)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .contentShape(Rectangle())
    }

    private var detail: String {
        switch source.kind {
        case .link: link?.host() ?? source.url ?? ""
        case .document: String(localized: "PDF")
        }
    }
}

// A table file sent with the message, in the same row as a shared document.
struct ChatFileView: View {
    var file: MessageFileInfo

    var body: some View {
        HStack(spacing: Spacing.m) {
            MusubiIcon(symbol: "tablecells", size: 18, monochrome: true)
                .foregroundStyle(Color.accentColor)
                .frame(width: 32, height: 32)
                .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).font(.subheadline.weight(.medium)).lineLimit(2)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .frame(maxWidth: 280, minHeight: 56)
        .background(Color.cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chat.file")
    }

    private var detail: String {
        let kind = file.kind == .xlsx ? String(localized: "Excel") : file.kind.rawValue.uppercased()
        return "\(kind) · \(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))"
    }
}
