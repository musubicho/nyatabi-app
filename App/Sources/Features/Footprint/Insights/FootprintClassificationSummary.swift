import LedgerDomain
import SwiftUI

struct FootprintClassificationSummary: View {
    var insights: FootprintInsights

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            if !insights.sceneTime.isEmpty {
                Text("Identified Stay Time").font(.headline)
                ForEach(FootprintScene.allCases, id: \.self) { scene in
                    duration(scene.title, seconds: insights.sceneTime[scene] ?? 0)
                }
                Divider()
                Text("Place Roles").font(.headline)
                ForEach(FootprintRole.allCases, id: \.self) { role in
                    if let seconds = insights.roleTime[role], seconds > 0 { duration(role.title, seconds: seconds) }
                }
                Text("Only supported stops are counted. Movement and gaps are excluded.").font(.footnote).foregroundStyle(.secondary)
            }
            if insights.legacyPoints > 0 {
                Text("Some history still uses the previous classification. Reanalyze footprints to review it.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !insights.time.isEmpty { InsightsTimeBar(time: insights.time) }
            }
            if insights.sceneTime.isEmpty && insights.time.isEmpty {
                Text("Not enough information to estimate time spent.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func duration(_ title: String, seconds: TimeInterval) -> some View {
        HStack {
            Text(title)
            Spacer(minLength: Spacing.s)
            Text(Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}
