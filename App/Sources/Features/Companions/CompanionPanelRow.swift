import SwiftUI

struct CompanionPanelRow: View {
    let companion: CompanionLocations.Companion
    var onAction: (CompanionAction) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in row }
    }

    @ViewBuilder private var row: some View {
        let state = CompanionLocations.shared.locating[companion.id]
        HStack(spacing: Spacing.m) {
            AvatarView(name: companion.name, avatar: companion.avatar, size: 40)
                .opacity(CompanionTime.isStale(companion.fix) ? 0.55 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(companion.name).font(.body.weight(.medium))
                Text(detail(state)).font(.footnote).foregroundStyle(state == .unreachable || state == .failed || state == .limitReached ? Color.orange : .secondary)
            }
            Spacer(minLength: Spacing.s)
            if companion.fix != nil {
                Button { onAction(.directions) } label: {
                    Image(musubiGlyph: "arrow.triangle.turn.up.right.diamond", side: 15)
                }
                .buttonStyle(.bordered).buttonBorderShape(.circle).controlSize(.small)
                .accessibilityLabel("Directions")
            }
            Button { onAction(.locate) } label: {
                if state == .waiting { ProgressView().controlSize(.small) } else { Text("Locate") }
            }
            .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
            .disabled(state == .waiting)
            .accessibilityIdentifier("companion-row-locate")
        }
        .padding(.vertical, Spacing.xs)
        .accessibilityElement(children: .contain)
    }

    private func detail(_ state: CompanionLocations.Locate?) -> String {
        switch state {
        case .waiting: String(localized: "Locating… \(companion.name) gets a notification")
        case .cooldown: String(localized: "Just asked. Try again in a minute.")
        case .limitReached: String(localized: "Asked too often today · last seen \(CompanionTime.ago(companion.fix))")
        case .unreachable: companion.fix == nil ? String(localized: "No response") : String(localized: "No response · last seen \(CompanionTime.ago(companion.fix))")
        case .failed: String(localized: "Couldn't ask. Try again.")
        case nil:
            if companion.fix == nil { String(localized: "Not sharing yet") }
            else if CompanionTime.isLive(companion.fix) { String(localized: "Live · viewing the map") }
            else { CompanionTime.ago(companion.fix) }
        }
    }
}
