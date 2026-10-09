import LedgerSync
import SwiftUI

struct SocketOverlayPill: View {
    var status: SyncInspector.Status
    var entries: [SyncInspector.Entry]

    var body: some View {
        HStack(spacing: Spacing.s) {
            SyncStatusDot(status: status)
            Text(verbatim: "↑\(entries.count { $0.kind == .sent })").foregroundStyle(Color.accentColor)
            Text(verbatim: "↓\(entries.count { $0.kind == .received })").foregroundStyle(Color(uiColor: .iconInk))
            if let last = entries.last(where: { $0.kind == .sent || $0.kind == .received }) {
                Divider().frame(height: 14)
                Text(verbatim: [last.type, last.trailingDetail].compactMap { $0 }.joined(separator: " "))
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .font(.footnote.weight(.semibold).monospacedDigit())
        .padding(.horizontal, Spacing.m)
        .frame(height: 36)
        .glassEffect(.regular, in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("Sync socket: \(status.title)"))
    }
}

struct SocketOverlayPanel: View {
    var screen: String
    var entries: [SyncInspector.Entry]
    var feed: SyncInspectorFeed
    var onClose: () -> Void
    var onOpen: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                SyncStatusDot(status: feed.status)
                VStack(alignment: .leading, spacing: 2) {
                    Text("This Screen · \(screen)").font(.headline).lineLimit(1)
                    Text(verbatim: countsLine).font(.footnote.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: Spacing.s)
                Button("Close", systemImage: "xmark", action: onClose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.capsule(.neutral, circle: true))
                    .controlSize(.small)
            }
            VStack(spacing: 0) {
                let recent = Array(entries.suffix(6).reversed())
                if recent.isEmpty {
                    Text("No frames on this screen yet").font(.footnote).foregroundStyle(.secondary).padding(Spacing.m)
                }
                ForEach(Array(recent.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { Divider() }
                    SyncCompactRow(entry: entry).padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s)
                }
            }
            .frame(maxWidth: .infinity)
            .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
            HStack(spacing: Spacing.s) {
                Button(feed.isPaused ? "Resume" : "Pause") { SyncInspector.shared.isPaused.toggle() }
                    .buttonStyle(.glass)
                Button(action: onOpen) {
                    Text("Open Inspector").font(.body.weight(.semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
            .controlSize(.large)
        }
        .padding(Spacing.l)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32, style: .continuous))
    }

    private var countsLine: String {
        let sent = entries.count { $0.kind == .sent }
        let received = entries.count { $0.kind == .received }
        let http = entries.count { $0.kind == .http }
        return String(localized: "\(feed.status.title) · ↑\(sent) sent · ↓\(received) received · \(http) HTTP")
    }
}
