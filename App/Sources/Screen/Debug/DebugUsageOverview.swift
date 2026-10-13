import Foundation
import LedgerSync
import SwiftUI

struct DebugUsageOverview: View {
    private static let samples = [
        #"{"plan":"free","subscribed":false,"lifetime":false,"resetsAt":null,"appAccountToken":"00000000-0000-0000-0000-000000000001","points":{"available":62,"allowance":null,"gifted":62,"purchased":0}}"#,
        #"{"plan":"pro","subscribed":true,"lifetime":false,"resetsAt":1792000000000,"proExpiresAt":1792000000000,"appAccountToken":"00000000-0000-0000-0000-000000000002","points":{"available":1240,"allowance":{"limit":1500,"used":360,"remaining":1140,"resetsAt":1792000000000},"gifted":0,"purchased":100}}"#,
        #"{"plan":"pro","subscribed":false,"lifetime":true,"resetsAt":null,"appAccountToken":"00000000-0000-0000-0000-000000000003","points":{"available":0,"allowance":null,"gifted":0,"purchased":0}}"#,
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
