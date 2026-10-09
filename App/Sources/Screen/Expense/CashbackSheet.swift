import LedgerDomain
import LedgerPersistence
import SwiftUI

extension ExpenseDetail.Payment: @retroactive Identifiable {
    public var id: EntityID { participantId }
}

struct CashbackRow: View {
    var cashback: Money?
    var indent: CGFloat = 0
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            if let cashback {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward.circle.fill").font(.caption).foregroundStyle(Color.matcha)
                    Text("Cashback · not split").font(.footnote).foregroundStyle(Color(uiColor: .secondaryLabel))
                    Spacer(minLength: Spacing.s)
                    Text(verbatim: "+ \(cashback.formatted)").font(.subheadline).foregroundStyle(Color.matcha).monospacedDigit()
                }
            } else {
                HStack(spacing: 6) {
                    Image(systemName: "plus").font(.caption.weight(.semibold))
                    Text("Add Cashback").font(.subheadline)
                }
                .foregroundStyle(Color.accentColor)
            }
        }
        .buttonStyle(.borderless)
        .frame(minHeight: 30)
        .padding(.leading, indent)
    }
}

struct CashbackSheet: View {
    var store: LedgerStore = AppServices.store
    var expenseId: EntityID
    var payment: ExpenseDetail.Payment
    var paid: Money
    var occurredAt: Date
    @Environment(\.dismiss) private var dismiss
    @State private var amount: String
    @State private var currency: String
    @State private var choosingCurrency = false
    @State private var error: String?
    @FocusState private var focused: Bool

    init(store: LedgerStore = AppServices.store, expenseId: EntityID, payment: ExpenseDetail.Payment, paid: Money, occurredAt: Date) {
        self.store = store
        self.expenseId = expenseId
        self.payment = payment
        self.paid = paid
        self.occurredAt = occurredAt
        _amount = State(initialValue: payment.cashback?.plainText ?? "")
        _currency = State(initialValue: payment.cashback?.currency ?? paid.currency)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Spacing.l) {
                HStack(spacing: Spacing.m) {
                    CardBrandMark(network: payment.cardNetwork, height: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text([payment.participantName, payment.cardNetwork?.label, payment.cardLast4.map { "•• \($0)" }].compactMap { $0 }.joined(separator: " "))
                            .font(.body.weight(.medium))
                        Text("Paid \(paid.formatted) · \(occurredAt.formatted(.dateTime.month().day()))")
                            .font(.footnote).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, Spacing.m)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.cardBackground, in: RoundedRectangle(cornerRadius: Spacing.radius, style: .continuous))
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    AmountHeader(amount: $amount, currency: $currency, currencies: Set(CurrencyPresets.common + [paid.currency, currency]).sorted(),
                                 approx: nil, locked: false, focus: $focused) { choosingCurrency = true }
                    Text("Only \(payment.participantName)'s; not split. Clear it and save to remove.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.xs)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.l)
            .padding(.top, Spacing.s)
            .background(Color.pageBackground)
            .navigationTitle("Cashback")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", systemImage: "checkmark", action: save) }
            }
            .navigationDestination(isPresented: $choosingCurrency) { CurrencyPickerView(selection: $currency) }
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
                try store.setCashback(expenseId: expenseId, participantId: payment.participantId, cashback: nil)
            } else {
                guard let money = Money(parsing: text, currency: currency), money.minor > 0 else {
                    error = String(localized: "Invalid amount")
                    return
                }
                try store.setCashback(expenseId: expenseId, participantId: payment.participantId, cashback: money)
            }
            dismiss()
        } catch {
            self.error = NetworkFailure.message(error)
        }
    }
}
