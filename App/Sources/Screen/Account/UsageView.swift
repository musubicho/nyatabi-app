import LedgerSync
import StoreKit
import SwiftUI
import UIKit

struct UsageView: View {
    @State private var model = BillingModel.shared
    @State private var purchase: PaywallPage?
    @State private var ledgerCount = 0
    var showsCloudUsage: Bool

    var body: some View {
        Form {
            Section {
                LabeledContent("Active ledgers you created", value: model.isPro ? String(localized: "\(ledgerCount) · unlimited") : String(localized: "\(ledgerCount) of 2"))
            } footer: {
                if !showsCloudUsage { Text("LobeHub photos and chats use your LobeHub quota; ledgers and export use your Nyatabi plan.") }
            }
            .listRowBackground(Color.cardBackground)
            if showsCloudUsage, let status = model.status { points(status) }
        }
        .scrollContentBackground(.hidden)
        .background(Color.pageBackground)
        .listSectionSpacing(Spacing.l)
        .sheet(item: $purchase) { PaywallSheet(context: .settings($0)) }
        .task {
            model.start()
            await model.refresh()
            ledgerCount = (try? AppServices.store.ownedActiveLedgers().count) ?? 0
        }
    }

    private func points(_ status: BillingStatus) -> some View {
        Section {
            LabeledContent("AI points available", value: UsageOverview.label(status.points.available))
            if let allowance = status.points.allowance {
                LabeledContent("Subscription points left", value: String(localized: "\(allowance.remaining) of \(allowance.limit)"))
                Text("Refills on \(allowance.resetsAt.formatted(.dateTime.month().day()))").font(.footnote).foregroundStyle(.secondary)
            }
            if status.points.gifted > 0 { LabeledContent("Gifted points", value: status.points.gifted.formatted()) }
            Button { purchase = .points } label: {
                TileRow(String(localized: "Buy AI Points"), subtitle: String(localized: "One-time purchase; points never expire"), symbol: "sparkles", color: .kin, chevron: true) {
                    Text(status.points.purchased.formatted()).monospacedDigit()
                }
            }
        } footer: {
            if !status.subscribed { Text("Each new account gets free AI points once. They don't refill automatically.") }
            Text("Chat, photo reading and nearby search share these points. Usage depends on the task. Name and distance lookups are free.")
        }
        .listRowBackground(Color.cardBackground)
    }
}

struct UsageOverview: View {
    static let unlimited = 9_007_199_254_740_991
    var status: BillingStatus
    var onOpen: () -> Void

    static func label(_ points: Int) -> String {
        points >= unlimited ? String(localized: "Unlimited") : points.formatted()
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.m) {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("AI points").font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: Self.label(status.points.available)).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                    if let allowance = status.points.allowance, allowance.limit < Self.unlimited {
                        ProgressView(value: allowance.limit > 0 ? Double(allowance.remaining) / Double(allowance.limit) : 0)
                            .tint(allowance.remaining <= 0 ? .red : .accentColor)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                MusubiIcon(symbol: "chevron.right", size: 12, monochrome: true).foregroundStyle(.tertiary)
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-usage")
    }
}

final class UsageViewController: UIHostingController<UsageView> {
    init(showsCloudUsage: Bool) {
        super.init(rootView: UsageView(showsCloudUsage: showsCloudUsage))
        title = String(localized: "Usage")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }
}
