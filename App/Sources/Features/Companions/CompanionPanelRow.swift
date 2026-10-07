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
                Text(detail(state)).font(.footnote).foregroundStyle(state == .unreachable || state == .failed ? Color.orange : .secondary)
            }
            Spacer(minLength: Spacing.s)
            if companion.fix != nil {
                Button { onAction(.directions) } label: {
                    Image(systemName: "arrow.triangle.turn.up.right.diamond")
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
        case .waiting: String(localized: "Locating…")
        case .unreachable: companion.fix == nil ? String(localized: "No response") : String(localized: "No response · last seen \(CompanionTime.ago(companion.fix))")
        case .failed: String(localized: "Couldn't ask. Try again.")
        case nil: companion.fix == nil ? String(localized: "Not sharing yet") : CompanionTime.ago(companion.fix)
        }
    }
}
