import LedgerDomain
import SwiftUI

struct FootprintClassificationSummary: View {
    var insights: FootprintInsights

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            let shares = insights.sceneShares
            if !shares.isEmpty { InsightsSceneBar(shares: shares) }
            if insights.legacyPoints > 0 {
                Text("Some days were sorted with older rules. Review them in Daily & Trip Days.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !insights.time.isEmpty { InsightsTimeBar(time: insights.time) }
            }
            if shares.isEmpty && insights.time.isEmpty {
                Text("Not enough information to estimate time spent.").font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }
}
