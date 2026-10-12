import Foundation

public enum QuickExpense {
    public static func draft(ledgerId: EntityID, payer: EntityID, participants: [EntityID], amountMinor: Int64, currency: String,
                             category: String, title: String, occurredAt: Date) -> ExpenseDraft {
        let merchant = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let line = LineDraft(name: merchant.isEmpty ? category : merchant, amountMinor: amountMinor, consumers: participants.map { ConsumerDraft($0) })
        return ExpenseDraft(ledgerId: ledgerId, merchant: merchant, category: category, occurredAt: occurredAt, currency: currency,
                            lines: [line], payments: [PaymentDraft(payer, amountMinor: amountMinor)])
    }
}

public struct PersonalBalance: Hashable, Sendable {
    public enum State: Hashable, Sendable {
        case settled
        case owes(Int64)
        case receives(Int64)
    }

    public struct Line: Hashable, Sendable {
        public var counterpart: EntityID
        public var minor: Int64

        public init(counterpart: EntityID, minor: Int64) {
            self.counterpart = counterpart
            self.minor = minor
        }
    }

    public var state: State
    public var lines: [Line]

    public init(transfers: [PlannedTransfer], me: EntityID) {
        let owed = transfers.filter { $0.from == me }.map { Line(counterpart: $0.to, minor: $0.minor) }
        let receivable = transfers.filter { $0.to == me }.map { Line(counterpart: $0.from, minor: $0.minor) }
        if !owed.isEmpty {
            state = .owes(owed.reduce(0) { $0 + $1.minor })
            lines = owed.sorted { $0.minor > $1.minor }
        } else if !receivable.isEmpty {
            state = .receives(receivable.reduce(0) { $0 + $1.minor })
            lines = receivable.sorted { $0.minor > $1.minor }
        } else {
            state = .settled
            lines = []
        }
    }
}
