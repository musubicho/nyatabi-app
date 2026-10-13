import LedgerSync
import StoreKit
import SwiftUI

struct BillingSection: View {
    @State private var model = BillingModel.shared
    @Binding var purchase: PaywallPage?
    @Binding var managesSubscription: Bool
    var showsHeader = true
    var showsCloudUsage = true
    var onShowMemory: () -> Void
    var onShowUsage: (_ cloud: Bool) -> Void
    @State private var ledgerCount = 0

    var body: some View {
        Section {
            Button { if model.hasSubscription { managesSubscription = true } else { purchase = .pro } } label: {
                TileRow(Brand.pro, subtitle: model.isPro ? nil : String(localized: "A growing travel toolkit, your way"), symbol: "sparkles", color: .accentColor, chevron: true) {
                    if model.isPro {
                        Text("PRO").font(.caption2.weight(.bold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.accentColor, in: .rect(cornerRadius: 5))
                    } else {
                        Text("Free")
                    }
                }
            }
            if let status = model.status {
                if showsCloudUsage {
                    UsageOverview(status: status, onOpen: { onShowUsage(true) })
                } else {
                    Button { onShowUsage(false) } label: {
                        TileRow(String(localized: "Usage"), symbol: "chart.pie", color: .kin, chevron: true) {
                            Text(model.isPro ? String(localized: "\(ledgerCount) · unlimited") : String(localized: "\(ledgerCount) of 2"))
                        }
                    }
                    .accessibilityIdentifier("settings-usage")
                }
            } else if AccountModel.shared.isSignedIn && !model.refreshFailed {
                ProgressView().frame(maxWidth: .infinity)
            }
            if model.refreshFailed {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Couldn't update subscription information").font(.subheadline.weight(.medium))
                    if let message = model.message { Text(message).font(.footnote).foregroundStyle(.secondary) }
                    if model.status != nil {
                        Text("Showing previously updated information.").font(.footnote).foregroundStyle(.secondary)
                        if let date = model.lastUpdated {
                            Text("Last updated \(date.formatted(date: .abbreviated, time: .shortened))")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    Button { Task { await model.refresh() } } label: {
                        HStack {
                            Text("Retry")
                            if model.refreshing { ProgressView() }
                        }
                    }
                    .disabled(model.refreshing)
                    .accessibilityIdentifier("billing-retry")
                }
                .accessibilityIdentifier("billing-refresh-error")
            }
            if showsCloudUsage && AccountModel.shared.isSignedIn {
                Button(action: onShowMemory) { TileRow(String(localized: "Saved Memories"), symbol: "bookmark", color: .kin, chevron: true) }
            }
        } header: {
            if showsHeader { Text("Nyatabi Pro") }
        } footer: {
            if let message = model.message, !model.refreshFailed { Text(message).foregroundStyle(.red) }
        }
        .listRowBackground(Color.cardBackground)
        .task {
            model.start()
            await model.refresh()
            ledgerCount = (try? AppServices.store.ownedActiveLedgers().count) ?? 0
        }
    }
}
