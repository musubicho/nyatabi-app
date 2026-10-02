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
            VStack(spacing: Spacing.xl) {
                ProTicketView(title: String(localized: "Ledger limit reached"), subtitle: String(localized: "The free plan allows 2 active ledgers you created.\nUpgrade to Pro to make room for the next trip."))
                    .padding(.horizontal, Spacing.l).padding(.top, Spacing.xl * 2 + Spacing.l)
                VStack(alignment: .leading, spacing: Spacing.xl) {
                    Button { showsStore = true } label: {
                        HStack {
                            Spacer()
                            Text("Upgrade to Musubicho Pro")
                            Image(systemName: "arrow.right")
                            Spacer()
                        }
                        .frame(minHeight: 38)
                    }
                    .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
                    .accessibilityIdentifier("billing-upgrade")
                    VStack(alignment: .leading, spacing: Spacing.m) {
                        Text("Or mark a ledger as done first").font(.subheadline.weight(.semibold))
                        Text("Its records stay and can still be edited and settled. Reopen it to add new expenses.")
                            .font(.footnote).foregroundStyle(.secondary)
                        ForEach(ledgers) { ledger in
                            HStack {
                                Text(ledger.name).font(.subheadline)
                                Spacer()
                                Button("Done") { selected = ledger }.buttonStyle(.bordered).controlSize(.large)
                                    .buttonBorderShape(.capsule).frame(minHeight: 44)
                                    .accessibilityLabel("Mark \(ledger.name) as done")
                            }
                            .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.xs)
                            .background(Color.cardBackground, in: .rect(cornerRadius: Spacing.radius))
                        }
                    }
                    if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                }
                .padding(.horizontal, Spacing.xl).padding(.bottom, Spacing.xl)
            }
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
