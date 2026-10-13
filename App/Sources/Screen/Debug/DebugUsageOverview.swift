import Foundation
import LedgerSync
import SwiftUI

struct DebugUsageOverview: View {
    private static let samples = [
        #"{"plan":"free","percentUsed":38,"resetsAt":1792000000000,"appAccountToken":"00000000-0000-0000-0000-000000000001","images":{"limit":3,"used":1,"remaining":2,"resetsAt":1791900000000},"imageCredits":0,"chatCredits":0,"chatDebt":0,"mapPoints":{"limit":5,"used":4,"remaining":1,"resetsAt":1792000000000}}"#,
        #"{"plan":"pro","percentUsed":104,"resetsAt":1792000000000,"appAccountToken":"00000000-0000-0000-0000-000000000002","images":{"limit":200,"used":12,"remaining":188,"resetsAt":1792000000000},"imageCredits":20,"chatCredits":0,"chatDebt":0,"mapPoints":{"limit":100,"used":100,"remaining":0,"resetsAt":1792000000000}}"#,
    ].compactMap { try? JSONDecoder().decode(BillingStatus.self, from: Data($0.utf8)) }

    var body: some View {
        Form {
            ForEach(Array(Self.samples.enumerated()), id: \.offset) { _, status in
                Section(status.plan == .pro ? "Pro" : "Free") {
                    TileRow(Brand.pro, symbol: "sparkles", color: .accentColor, chevron: true) { Text(status.plan == .pro ? "PRO" : "Free") }
                    UsageOverview(status: status) {}
                    TileRow(String(localized: "Saved Memories"), symbol: "bookmark", color: .kin, chevron: true)
                }
                .listRowBackground(Color.cardBackground)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
    }
}
