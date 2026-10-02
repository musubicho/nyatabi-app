import SwiftUI

struct MemoryNotice: Decodable, Hashable, Identifiable {
    var id: String
    var op: String?
    var text: String
    var feature: String
    var dimension: String
    var lifetime: String?
    var source: String?
    var observations: Int?
    var subject: String?
    var resident: Bool?

    var label: String {
        guard let subject, !text.hasPrefix(subject) else { return text }
        return "\(subject) \(text)"
    }

    var isGuess: Bool { op == "add" && source == "inferred" && (observations ?? 1) < 2 }

    static func decode(_ payload: String?) -> [MemoryNotice] {
        struct Body: Decodable { var items: [MemoryNotice] }
        return (try? JSONDecoder().decode(Body.self, from: Data((payload ?? "").utf8)).items) ?? []
    }
}

private let hairline = Color.primary.opacity(0.08)

struct MemoryWrittenView: View {
    var items: [MemoryNotice]
    var onManage: () -> Void
    @State private var restored: Set<String> = []
    @State private var error: String?

    private var saved: [MemoryNotice] { items.filter { $0.op != "delete" && !$0.isGuess } }

    var body: some View {
        VStack(alignment: .trailing, spacing: Spacing.s) {
            if !saved.isEmpty { card }
            ForEach(items.filter { $0.op == "delete" }) { forgotten($0) }
            ForEach(items.filter(\.isGuess)) { item in
                Label("Inferred: \(item.label) · used once you mention it again", systemImage: "bookmark")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.m)
                    .frame(minHeight: 32)
                    .overlay(Capsule().strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 3])).foregroundStyle(Color.primary.opacity(0.2)))
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: Spacing.s) {
                Image(systemName: "bookmark.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color.kin)
                    .frame(width: 24, height: 24)
                    .background(Color.kin.opacity(0.16), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Text("Saved \(saved.count) memories").font(.footnote.weight(.semibold))
                Spacer()
                Button("Manage", action: onManage).font(.footnote)
            }
            ForEach(saved) { item in
                HStack(alignment: .firstTextBaseline, spacing: Spacing.s) {
                    Text(item.label).font(.subheadline)
                    Spacer(minLength: Spacing.s)
                    Text(detail(item)).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .padding(Spacing.m)
        .frame(width: 272, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous).strokeBorder(hairline))
    }

    private func detail(_ item: MemoryNotice) -> String {
        switch item.op ?? "" {
        case "update": return String(localized: "Updated")
        case "reinforce": return String(localized: "Mentioned again")
        default: break
        }
        if item.subject != nil { return String(localized: "Visible to ledger members") }
        return switch item.lifetime {
        case "trip": String(localized: "This trip")
        case "recent": String(localized: "Recent")
        default: String(localized: "Long-term")
        }
    }

    private func forgotten(_ item: MemoryNotice) -> some View {
        let back = restored.contains(item.id)
        return HStack(spacing: 6) {
            Image(systemName: back ? "bookmark" : "bookmark.slash").font(.caption)
            Text(back ? "Restored: \(item.label)" : "Forgot: \(item.label)")
            if !back {
                Button("Undo") {
                    Task {
                        error = await MemoryActions.run { try await $0.restoreMemory(sessionToken: $1, id: item.id) }
                        if error == nil { restored.insert(item.id) }
                    }
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 10)
                .frame(minHeight: 28)
                .background(Color.accentColor.opacity(0.1), in: Capsule())
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .padding(.leading, Spacing.m)
        .padding(.trailing, back ? Spacing.m : 4)
        .frame(minHeight: 32)
        .background(Color.cardBackground, in: Capsule())
        .overlay(Capsule().strokeBorder(hairline))
    }
}

struct MemoryUsedView: View {
    var items: [MemoryNotice]
    @State private var expanded = false
    @State private var forgotten: Set<String> = []
    @State private var error: String?

    var body: some View {
        if !items.isEmpty { card }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.snappy) { expanded.toggle() }
            } label: {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "bookmark.fill").foregroundStyle(Color.kin)
                    Text("Used \(items.count) memories")
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.m)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                Divider().overlay(hairline)
                VStack(spacing: 0) {
                    ForEach(items) { row($0) }
                }
                .padding(.horizontal, Spacing.m)
                .padding(.vertical, 4)
                if let error { Text(error).font(.caption).foregroundStyle(.red).padding([.horizontal, .bottom], Spacing.m) }
            }
        }
        .frame(width: 300, alignment: .leading)
        .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous).strokeBorder(hairline))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ item: MemoryNotice) -> some View {
        let gone = forgotten.contains(item.id)
        return HStack(spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.label).font(.subheadline).strikethrough(gone).foregroundStyle(gone ? .secondary : .primary)
                Text(verbatim: "\(MemoryLabels.title(item.dimension)) · \(item.resident == true ? String(localized: "Always used") : String(localized: "Used for this question"))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: Spacing.s)
            Button(gone ? "Undo" : "Not Right") {
                Task {
                    error = await MemoryActions.run { relay, token in
                        if gone { try await relay.restoreMemory(sessionToken: token, id: item.id) }
                        else { try await relay.forgetMemory(sessionToken: token, id: item.id) }
                    }
                    if error == nil { if gone { forgotten.remove(item.id) } else { forgotten.insert(item.id) } }
                }
            }
            .font(.footnote)
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            .tint(.secondary)
        }
        .frame(minHeight: 44)
    }
}
