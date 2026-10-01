import LedgerDomain
import SwiftUI

struct TripProgressGrid: View {
    var progress: TripProgress

    var body: some View {
        Grid(horizontalSpacing: Spacing.s, verticalSpacing: Spacing.s) {
            GridRow {
                status("框架", "已定", tint: .matcha)
                status("想去", "\(progress.ideas) 项", tint: .primary)
            }
            GridRow {
                status("机票 · 酒店", progress.unbooked == 0 ? "已订" : "\(progress.unbooked) 项未订", tint: progress.unbooked == 0 ? .matcha : .accentColor)
                status("每天安排", "\(progress.scheduledDays) / \(progress.totalDays) 天", tint: .primary)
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
