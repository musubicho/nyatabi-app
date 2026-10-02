import LedgerDomain
import SwiftUI

struct TripProgressGrid: View {
    var progress: TripProgress

    var body: some View {
        Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
            GridRow {
                status(String(localized: "Dates"), String(localized: "Confirmed"), tint: .matcha)
                status(String(localized: "Want to Go"), String(localized: "\(progress.ideas) places"), tint: .primary)
            }
            GridRow {
                status(String(localized: "Flights · Hotels"), progress.unbooked == 0 ? String(localized: "Booked") : String(localized: "\(progress.unbooked) not booked"), tint: progress.unbooked == 0 ? .matcha : .accentColor)
                status(String(localized: "Daily Plans"), String(localized: "\(progress.scheduledDays) / \(progress.totalDays) days"), tint: .primary)
            }
        }
    }

    private func status(_ label: String, _ value: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.subheadline.weight(.semibold)).foregroundStyle(tint).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s + 2)
        .background(Color.pageBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
