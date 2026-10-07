import LedgerDomain
import LedgerSync
import SwiftUI

struct CompanionStrip: View {
    let ledgerId: EntityID
    var onOpen: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in strip }
    }

    @ViewBuilder private var strip: some View {
        let sharing = CompanionLocations.shared.companions(in: ledgerId).filter { $0.fix != nil }
        if !sharing.isEmpty {
            Button(action: onOpen) {
                HStack(spacing: Spacing.m) {
                    HStack(spacing: -8) {
                        ForEach(sharing.prefix(3)) { companion in
                            AvatarView(name: companion.name, avatar: companion.avatar, size: 28)
                                .overlay(Circle().strokeBorder(Color.pageBackground, lineWidth: 2))
                                .opacity(CompanionTime.isStale(companion.fix) ? 0.5 : 1)
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Companions").font(.caption).foregroundStyle(Color(uiColor: .secondaryLabel))
                        Text(verbatim: sharing.map { "\($0.name) \(CompanionTime.ago($0.fix))" }.joined(separator: " · "))
                            .font(.subheadline.weight(.semibold)).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color(uiColor: .tertiaryLabel))
                }
                .padding(.horizontal, Spacing.m).padding(.vertical, 10)
                .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("trip-companions")
        }
    }
}

enum CompanionTime {
    static func isStale(_ fix: CompanionFix?) -> Bool {
        (fix.map { Date().timeIntervalSince($0.at) } ?? .infinity) > 3_600
    }

    static func isLive(_ fix: CompanionFix?) -> Bool {
        guard let fix, fix.live else { return false }
        return Date().timeIntervalSince(fix.at) < 60
    }

    static func ago(_ fix: CompanionFix?) -> String {
        guard let fix else { return "" }
        if isLive(fix) { return String(localized: "Live") }
        if Date().timeIntervalSince(fix.at) < 60 { return String(localized: "just now") }
        return fix.at.formatted(.relative(presentation: .named, unitsStyle: .abbreviated))
    }
}
