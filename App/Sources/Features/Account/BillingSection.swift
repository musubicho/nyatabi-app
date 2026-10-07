import LedgerSync
import StoreKit
import SwiftUI

struct BillingSection: View {
    @State private var model = BillingModel.shared
    @State private var showsStore = false
    @State private var managesSubscription = false
    @State private var purchase: ProStoreView.Purchase = .pro
    var showsHeader = true
    var showsCloudUsage = true
    var onShowMemory: () -> Void
    @State private var ledgerCount = 0

    var body: some View {
        Section {
            if let status = model.status {
                Button { if model.isPro { managesSubscription = true } else { purchase = .pro; showsStore = true } } label: {
                    TileRow("Nyatabi Pro", subtitle: model.isPro ? nil : String(localized: "More ledgers, photo recognition, and Excel export"), symbol: "sparkles", color: .accentColor, chevron: true) {
                        if model.isPro {
                            Text("PRO").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Color.accentColor, in: .rect(cornerRadius: 5))
                        } else {
                            Text("Free")
                        }
                    }
                }
                LabeledContent("Active ledgers you created", value: model.isPro ? String(localized: "\(ledgerCount) · unlimited") : String(localized: "\(ledgerCount) of 2"))
                if showsCloudUsage {
                LabeledContent(status.plan == .pro ? "Photo recognitions left this period" : "Photo recognitions left today", value: String(localized: "\(status.images.remaining) of \(status.images.limit)"))
                Text("Resets \(status.images.resetsAt.formatted(.dateTime.month().day().hour().minute()))")
                    .font(.footnote).foregroundStyle(.secondary)
                Button { purchase = .credits; showsStore = true } label: {
                    TileRow(String(localized: "Buy More Recognitions"), subtitle: String(localized: "One-time purchase; the balance never expires"), symbol: "viewfinder", color: .kin, chevron: true) {
                        Text("\(status.imageCredits) photos").monospacedDigit()
                    }
                }
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    HStack {
                        Text(status.plan == .pro ? "Chat AI left this period" : "Chat AI left this month").font(.subheadline)
                        Spacer()
                        Text(100 - status.percentUsed, format: .percent).font(.system(.subheadline, design: .rounded, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(status.percentUsed > 100 ? Color.red : Color.primary)
                    }
                    ProgressView(value: Double(min(100, max(0, 100 - status.percentUsed))), total: 100).tint(.accentColor)
                    Text("Resets on \(status.resetsAt.formatted(.dateTime.month().day()))")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.leading, 32 + Spacing.m)
                Button { purchase = .chat; showsStore = true } label: {
                    TileRow(String(localized: "Buy More Chat AI"), subtitle: String(localized: "One-time purchase; the balance never expires"), symbol: "bubble.left.and.text.bubble.right", color: .kin, chevron: true) {
                        Text(status.chatCredits, format: .percent).monospacedDigit()
                    }
                }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
            if showsCloudUsage { Button(action: onShowMemory) { TileRow(String(localized: "Saved Memories"), symbol: "bookmark", color: .kin, chevron: true) } }
        } header: {
            if showsHeader { Text("Nyatabi Pro") }
        } footer: {
            if let message = model.message { Text(message).foregroundStyle(.red) }
            else if showsCloudUsage { Text("Photo recognition and chat AI are counted separately. Chats run in the cloud and keep going after you leave the app.") }
            else { Text("LobeHub photos and chats use your LobeHub quota; ledgers and export use your Nyatabi plan.") }
        }
        .listRowBackground(Color.cardBackground)
        .task {
            model.start()
            await model.refresh()
            ledgerCount = (try? AppServices.store.ownedActiveLedgers().count) ?? 0
        }
        .sheet(isPresented: $showsStore) { ProStoreView(purchase: purchase) }
        .manageSubscriptionsSheet(isPresented: $managesSubscription)
    }
}
