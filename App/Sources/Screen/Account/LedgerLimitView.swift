import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct LedgerLimitView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var ledgers: [Ledger] = []
    @State private var selected: Ledger?
    @State private var showsStore = false
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xl) {
                ProTicketView(title: String(localized: "Ledger limit reached"), subtitle: String(localized: "The free plan allows 2 active ledgers you created. Upgrade to Pro to make room for the next trip."))
                    .padding(.top, Spacing.xl * 2 + Spacing.l)
                VStack(alignment: .leading, spacing: Spacing.s) {
                    VStack(alignment: .leading, spacing: Spacing.xs) {
                        Text("Or mark a ledger as done").font(.subheadline.weight(.semibold))
                        Text("Its records stay and can still be edited and settled. Reopen it to add new expenses.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.xs)
                    VStack(spacing: 0) {
                        ForEach(ledgers) { ledger in
                            if ledger.id != ledgers.first?.id { Divider().padding(.leading, Spacing.l + 40 + Spacing.m) }
                            row(ledger)
                        }
                    }
                    .background(Color.cardBackground, in: .rect(cornerRadius: Spacing.radius, style: .continuous))
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            .padding(.horizontal, Spacing.l).padding(.bottom, Spacing.xl)
        }
        .scrollEdgeEffectStyle(.soft, for: .bottom)
        .safeAreaBar(edge: .bottom) {
            ReceiptPrimaryButton(title: String(localized: "Upgrade to Musubicho Pro"), id: "billing-upgrade") { showsStore = true }
                .padding(.horizontal, Spacing.l).padding(.top, Spacing.m)
        }
        .background(Color.pageBackground)
        .overlay(alignment: .topTrailing) {
            Button("Close", systemImage: "xmark") { dismiss() }
                .font(.system(size: 17, weight: .semibold))
                .labelStyle(.iconOnly).buttonStyle(.glass).controlSize(.large).buttonBorderShape(.circle)
                .frame(width: 44, height: 44).padding(Spacing.m)
                .accessibilityIdentifier("billing-close")
        }
        .presentationDragIndicator(.visible)
        .task { refresh() }
        .confirmationDialog("Mark Ledger as Done", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { ledger in
            Button("Mark “\(ledger.name)” as Done") {
                do { try AppServices.store.archiveLedger(id: ledger.id); refresh() }
                catch { self.error = error.localizedDescription }
            }
        } message: { _ in
            Text("Existing records can still be viewed, edited, and settled. To add expenses or plans, reopen it.")
        }
        .sheet(isPresented: $showsStore) {
            ProStoreView { showsStore = false; dismiss() }
        }
    }

    private func row(_ ledger: Ledger) -> some View {
        HStack(spacing: Spacing.m) {
            Image("cover-" + LedgerCovers.cover(type: ledger.type, name: ledger.name))
                .resizable().scaledToFit().frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(ledger.name).font(.body.weight(.medium)).lineLimit(1)
                if ledger.isTrip, let range = DayFormat.range(ledger.startsOn, ledger.endsOn) {
                    Text(range).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: Spacing.s)
            Button("Mark done") { selected = ledger }
                .buttonStyle(.glass).controlSize(.small)
                .accessibilityLabel("Mark \(ledger.name) as done")
        }
        .padding(.leading, Spacing.l).padding(.trailing, Spacing.m).padding(.vertical, Spacing.m)
    }

    private func refresh() {
        do { ledgers = try AppServices.store.ownedActiveLedgers(); error = nil }
        catch { self.error = error.localizedDescription }
    }
}

extension UIViewController {
    func showLedgerLimit(_ error: Error) -> Bool {
        guard error as? BillingAccessError == .ledgerLimit else { return false }
        let controller = UIHostingController(rootView: LedgerLimitView())
        controller.sheetPresentationController?.prefersGrabberVisible = true
        present(controller, animated: true)
        return true
    }
}
