import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

struct PaywallLedgerList: View {
    var onDone: () -> Void
    @State private var ledgers: [Ledger] = []
    @State private var selected: Ledger?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Or mark a ledger as done").font(.subheadline.weight(.semibold))
                Text("Its records stay available for viewing and analysis. Reopen it to make changes.")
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
            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
        }
        .task { refresh() }
        .confirmationDialog("Mark Ledger as Done", isPresented: Binding(get: { selected != nil }, set: { if !$0 { selected = nil } }), presenting: selected) { ledger in
            Button("Mark “\(ledger.name)” as Done") {
                do {
                    try AppServices.store.archiveLedger(id: ledger.id)
                    onDone()
                } catch {
                    self.error = NetworkFailure.message(error)
                }
            }
        } message: { _ in
            Text("Existing records stay available for viewing and analysis. Reopen it to add or change anything.")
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
        catch { self.error = NetworkFailure.message(error) }
    }
}

extension UIViewController {
    func showLedgerLimit(_ error: Error) -> Bool {
        guard error as? BillingAccessError == .ledgerLimit else { return false }
        let controller = UIHostingController(rootView: PaywallSheet(context: .ledgerLimit))
        controller.sheetPresentationController?.prefersGrabberVisible = true
        present(controller, animated: true)
        return true
    }
}
