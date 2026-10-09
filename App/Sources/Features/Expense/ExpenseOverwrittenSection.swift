import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ExpenseOverwrittenSection: View {
    let expenseId: EntityID
    // Unused in body on purpose: a changed version makes SwiftUI re-evaluate the section after sync or restore.
    let version: Int64
    var store: LedgerStore = AppServices.store
    @State private var error: String?

    var body: some View {
        if let overwritten = try? store.overwrittenExpense(id: expenseId) {
            Section {
                HStack(spacing: Spacing.m) {
                    MusubiIcon(symbol: "person.2.wave.2")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Color.kin)
                        .frame(width: 32, height: 32)
                        .background(Color.kin.opacity(0.16), in: RoundedRectangle(cornerRadius: Spacing.s, style: .continuous))
                    Text("Last changed by \(overwritten.editorName ?? String(localized: "another member"))")
                        .font(.body.weight(.medium))
                    Spacer()
                    Button("Restore My Version") { restore() }
                        .font(.footnote.weight(.semibold))
                }
            } footer: {
                if let error { Text(error).foregroundStyle(.red) }
            }
            .listRowBackground(Color.cardBackground)
        }
    }

    private func restore() {
        do {
            try store.restoreMyVersion(expenseId: expenseId)
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }
}
