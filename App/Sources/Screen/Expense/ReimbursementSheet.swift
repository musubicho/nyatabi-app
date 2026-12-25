import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ReimbursementRow: View {
    var reimbursed: Money?
    var share: Money
    var indent: CGFloat = 0
    var editable: Bool
    var onTap: () -> Void

    var body: some View {
        if editable {
            Button(action: onTap) { content }
                .buttonStyle(.borderless)
                .frame(minHeight: 30)
                .padding(.leading, indent)
        } else {
            content.frame(minHeight: 30).padding(.leading, indent)
        }
    }

    @ViewBuilder private var content: some View {
        if let reimbursed {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.seal.fill").font(.caption).foregroundStyle(Color.matcha)
                Text(reimbursed.minor >= share.minor ? String(localized: "Reimbursed in full")
                     : String(localized: "Reimbursed · you paid \(Money(minor: share.minor - reimbursed.minor, currency: share.currency).formatted)"))
                    .font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: Spacing.s)
                Text(verbatim: reimbursed.formatted).font(.subheadline).foregroundStyle(Color.matcha).monospacedDigit()
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "plus").font(.caption.weight(.semibold))
                Text("Mark Reimbursed").font(.subheadline)
            }
            .foregroundStyle(Color.accentColor)
        }
    }
}

struct ReimbursementSheet: View {
    var store: LedgerStore = AppServices.store
    var expenseId: EntityID
    var merchant: String
    var share: Money
    var occurredAt: Date
    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var currency: String
    @State private var error: String?
    @FocusState private var focused: Bool

    init(store: LedgerStore = AppServices.store, expenseId: EntityID, merchant: String, share: Money, reimbursed: Money?, occurredAt: Date) {
        self.store = store
        self.expenseId = expenseId
        self.merchant = merchant
        self.share = share
        self.occurredAt = occurredAt
        _amount = State(initialValue: (reimbursed ?? share).plainText)
        _currency = State(initialValue: share.currency)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.l) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(merchant).font(.body.weight(.medium))
                    Text("Your share \(share.formatted) · \(occurredAt.formatted(.dateTime.month().day()))")
                        .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.horizontal, 14).padding(.vertical, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    AmountHeader(amount: $amount, currency: $currency, currencies: [share.currency], approx: nil, locked: false, focus: $focused, onMoreCurrencies: {}, currencyFixed: true)
                    Text("Paid back by a company or someone outside this ledger. Only your share; balances don't change. Clear it and save to remove.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.xs)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .background(Color.pageBackground)
            .navigationTitle("Reimbursed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", systemImage: "checkmark", action: save) }
            }
            .onAppear { focused = true }
            .alert("Couldn't save", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) { error = nil }
            } message: { Text(error ?? "") }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color.pageBackground)
    }

    private func save() {
        let text = amount.trimmingCharacters(in: .whitespaces)
        do {
            if text.isEmpty {
                try store.setMyReimbursement(expenseId: expenseId, amountMinor: nil)
            } else {
                guard let money = Money(parsing: text, currency: share.currency), money.minor > 0 else {
                    error = String(localized: "Invalid amount")
                    return
                }
                guard money.minor <= share.minor else {
                    error = String(localized: "More than your share of \(share.formatted)")
                    return
                }
                try store.setMyReimbursement(expenseId: expenseId, amountMinor: money.minor)
            }
            dismiss()
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }
}
