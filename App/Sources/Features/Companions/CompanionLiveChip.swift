import LedgerDomain
import SwiftUI

struct CompanionLiveChip: View {
    let ledgerId: EntityID

    var body: some View {
        let locations = CompanionLocations.shared
        if locations.live.contains(ledgerId) {
            let refreshing = locations.refreshing.contains(ledgerId)
            HStack(spacing: 6) {
                Circle().fill(refreshing ? Color.kin : Color.matcha).frame(width: 8, height: 8)
                Text(refreshing ? "Updating companions…" : locations.isLiveSharing(ledgerId) ? "Live · sharing your precise location" : "Live")
                    .font(.footnote.weight(.semibold))
            }
            .padding(.horizontal, Spacing.m).padding(.vertical, 6)
            .background(Color.cardBackground, in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08)))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("companion-live-chip")
        }
    }
}
