import LedgerSync
import SwiftUI

extension SyncInspector.Status {
    var title: String {
        if phase == .identityLost { return String(localized: "Identity Lost") }
        if cooldown { return String(localized: "Cooldown") }
        return switch phase {
        case .online: String(localized: "Online")
        case .connecting, .handshaking: String(localized: "Connecting")
        case .offline, .identityLost: String(localized: "Offline")
        case .upgradeRequired: String(localized: "Update Required")
        }
    }

    var color: Color {
        if phase == .identityLost { return .red }
        if cooldown { return .orange }
        return switch phase {
        case .online: .matcha
        case .connecting, .handshaking: .kin
        case .offline, .identityLost: Color(uiColor: .tertiaryLabel)
        case .upgradeRequired: .orange
        }
    }
}

extension SyncInspector.Entry {
    static let clock = Date.FormatStyle().hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).second(.twoDigits)
    static let preciseClock = clock.secondFraction(.fractional(3))

    var time: String { date.formatted(Self.clock) }

    var sizeText: String? { size.map { Int64($0).byteText } }

    var trailingDetail: String? {
        if kind != .http, let milliseconds { return "\(milliseconds) ms" }
        return sizeText
    }

    var arrow: String {
        switch kind {
        case .sent: "↑"
        case .received: "↓"
        case .event: "•"
        case .http: "⇅"
        }
    }

    var symbol: String {
        switch kind {
        case .sent: "arrow.up"
        case .received: "arrow.down"
        case .event: "dot.radiowaves.left.and.right"
        case .http: "text.alignleft"
        }
    }

    var tint: Color {
        if isError { return .red }
        return switch kind {
        case .sent: .accentColor
        case .received, .event: Color(uiColor: .iconInk)
        case .http: .kin
        }
    }
}

struct SyncEntryRow: View {
    var entry: SyncInspector.Entry
    var latency: Int?

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: entry.symbol)
                .font(.footnote.weight(.bold))
                .foregroundStyle(entry.tint)
                .frame(width: 32, height: 32)
                .background(entry.tint.opacity(entry.kind == .received || entry.kind == .event ? 0.14 : 0.16),
                            in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: entry.type).font(.system(.subheadline, design: .monospaced, weight: .semibold)).lineLimit(1)
                Text(verbatim: entry.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: Spacing.s)
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: entry.time)
                if let latency {
                    Text(verbatim: "+\(latency) ms").foregroundStyle(Color.matcha)
                } else if let detail = entry.trailingDetail {
                    Text(verbatim: detail)
                }
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct SyncCompactRow: View {
    var entry: SyncInspector.Entry

    var body: some View {
        HStack(spacing: Spacing.s) {
            Text(verbatim: entry.arrow).font(.footnote.weight(.bold)).foregroundStyle(entry.tint).frame(width: 16)
            Text(verbatim: entry.type).font(.system(.footnote, design: .monospaced, weight: .semibold)).lineLimit(1)
                .truncationMode(.middle)
                .frame(width: entry.kind == .http ? nil : 64, alignment: .leading)
            Text(verbatim: entry.summary).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: Spacing.xs)
            Text(verbatim: entry.time).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}

struct SyncStatusDot: View {
    var status: SyncInspector.Status

    var body: some View {
        Circle().fill(status.color).frame(width: 8, height: 8)
    }
}
