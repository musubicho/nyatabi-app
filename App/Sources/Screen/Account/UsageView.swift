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
            if showsCloudUsage, let status = model.status {
                chat(status)
                photos(status)
                if let places = status.mapPoints { self.places(places, pro: status.plan == .pro) }
            }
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

    private func chat(_ status: BillingStatus) -> some View {
        Section {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack {
                    Text(status.plan == .pro ? "Chat AI left this period" : "Chat AI left this month").font(.subheadline)
                    Spacer()
                    Text(100 - status.percentUsed, format: .percent).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(status.percentUsed > 100 ? Color.red : Color.primary)
                }
                ProgressView(value: Double(min(100, max(0, 100 - status.percentUsed))), total: 100).tint(.accentColor)
                Text("Resets on \(status.resetsAt.formatted(.dateTime.month().day()))").font(.footnote).foregroundStyle(.secondary)
            }
            Button { purchase = .chat } label: {
                TileRow(String(localized: "Buy More Chat AI"), subtitle: String(localized: "One-time purchase; the balance never expires"), symbol: "bubble.left.and.text.bubble.right", color: .kin, chevron: true) {
                    Text(status.chatCredits, format: .percent).monospacedDigit()
                }
            }
        } footer: {
            Text("Chats run in the cloud and keep going after you leave the app.")
        }
        .listRowBackground(Color.cardBackground)
    }

    private func photos(_ status: BillingStatus) -> some View {
        Section {
            LabeledContent(status.plan == .pro ? "Photo recognitions left this period" : "Photo recognitions left today",
                           value: status.images.limit == UsageOverview.unlimited ? String(localized: "Unlimited") : String(localized: "\(status.images.remaining) of \(status.images.limit)"))
            if status.images.limit != UsageOverview.unlimited {
                Text("Resets \(status.images.resetsAt.formatted(.dateTime.month().day().hour().minute()))").font(.footnote).foregroundStyle(.secondary)
            }
            Button { purchase = .images } label: {
                TileRow(String(localized: "Buy More Recognitions"), subtitle: String(localized: "One-time purchase; the balance never expires"), symbol: "viewfinder", color: .kin, chevron: true) {
                    Text("\(status.imageCredits) photos").monospacedDigit()
                }
            }
        } footer: {
            Text("Photo recognition and chat AI are counted separately.")
        }
        .listRowBackground(Color.cardBackground)
    }

    private func places(_ places: BillingStatus.Images, pro: Bool) -> some View {
        Section {
            LabeledContent("Enhanced place searches left",
                           value: places.limit == UsageOverview.unlimited ? String(localized: "Unlimited") : String(localized: "\(places.remaining) of \(places.limit)"))
            if places.limit != UsageOverview.unlimited {
                Text("Resets on \(places.resetsAt.formatted(.dateTime.month().day()))").font(.footnote).foregroundStyle(.secondary)
            }
        } footer: {
            Text(pro ? "A recommendation uses 1; filtering by rating, reviews or opening hours uses 5. Name and distance lookups are free."
                 : "A recommendation uses 1. Filtering by rating, reviews or opening hours needs Pro. Name and distance lookups are free.")
        }
        .listRowBackground(Color.cardBackground)
    }
}

struct UsageOverview: View {
    static let unlimited = 9_007_199_254_740_991
    var status: BillingStatus
    var onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.m) {
                gauge(String(localized: "Chat"), fraction: Double(100 - status.percentUsed) / 100, value: (Double(max(0, 100 - status.percentUsed)) / 100).formatted(.percent))
                gauge(String(localized: "Photos"), quota: status.images)
                if let places = status.mapPoints { gauge(String(localized: "Places"), quota: places) }
                MusubiIcon(symbol: "chevron.right", size: 12, monochrome: true).foregroundStyle(.tertiary)
            }
            .padding(.vertical, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings-usage")
    }

    private func gauge(_ title: String, quota: BillingStatus.Images) -> some View {
        quota.limit == Self.unlimited
            ? gauge(title, fraction: 1, value: String(localized: "Unlimited"))
            : gauge(title, fraction: quota.limit > 0 ? Double(quota.remaining) / Double(quota.limit) : 0, value: "\(quota.remaining)/\(quota.limit)")
    }

    private func gauge(_ title: String, fraction: Double, value: String) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(verbatim: value).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7)
            ProgressView(value: min(1, max(0, fraction))).tint(fraction <= 0 ? .red : .accentColor)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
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
