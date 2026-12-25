import Foundation

public struct LineDraft: Hashable, Sendable, Codable {
    public var kind: LineKind
    public var name: String
    public var quantity: Int64
    public var unitMinor: Int64?
    public var amountMinor: Int64
    public var splitRule: SplitRule
    public var consumers: [ConsumerDraft]
    public var refundedAt: Date?

    public init(kind: LineKind = .item, name: String, quantity: Int64 = 1, unitMinor: Int64? = nil, amountMinor: Int64, splitRule: SplitRule = .weighted, consumers: [ConsumerDraft] = [],
                refundedAt: Date? = nil) {
        self.kind = kind
        self.name = name
        self.quantity = quantity
        self.unitMinor = unitMinor
        self.amountMinor = amountMinor
        self.splitRule = splitRule
        self.consumers = consumers
        self.refundedAt = refundedAt
    }
}

public struct ConsumerDraft: Hashable, Sendable, Codable {
    public var participantId: EntityID
    public var weight: Int64
    public var exactMinor: Int64?

    public init(_ participantId: EntityID, weight: Int64 = 1, exactMinor: Int64? = nil) {
        self.participantId = participantId
        self.weight = weight
        self.exactMinor = exactMinor
    }
}

public struct PaymentDraft: Hashable, Sendable, Codable {
    public var participantId: EntityID
    public var amountMinor: Int64
    public var method: String?
    public var cardNetwork: CardNetwork?
    public var cardLast4: String?
    public var cashback: Money?

    public init(_ participantId: EntityID, amountMinor: Int64, method: String? = nil, cardNetwork: CardNetwork? = nil, cardLast4: String? = nil, cashback: Money? = nil) {
        self.participantId = participantId
        self.amountMinor = amountMinor
        self.method = method
        self.cardNetwork = cardNetwork
        self.cardLast4 = cardLast4
        self.cashback = cashback
    }
}

public struct ExpenseDraft: Hashable, Sendable, Codable {
    public var ledgerId: EntityID
    public var merchant: String
    public var note: String?
    public var category: String?
    public var occurredAt: Date
    public var endsAt: Date?
    public var timeZone: String
    public var currency: String
    public var original: Money?
    public var location: Location?
    public var source: ExpenseSource
    public var lines: [LineDraft]
    public var payments: [PaymentDraft]
    public var planId: EntityID?
    public var newGuests: [GuestDraft]
    public var includedTaxMinor: Int64?

    public init(ledgerId: EntityID, merchant: String, note: String? = nil, category: String? = nil, occurredAt: Date, endsAt: Date? = nil, timeZone: String = TimeZone.current.identifier, currency: String, original: Money? = nil, location: Location? = nil, source: ExpenseSource = .manual, lines: [LineDraft], payments: [PaymentDraft], planId: EntityID? = nil, newGuests: [GuestDraft] = [], includedTaxMinor: Int64? = nil) {
        self.ledgerId = ledgerId
        self.merchant = merchant
        self.note = note
        self.category = category
        self.occurredAt = occurredAt
        self.endsAt = endsAt
        self.timeZone = timeZone
        self.currency = currency
        self.original = original
        self.location = location
        self.source = source
        self.lines = lines
        self.payments = payments
        self.planId = planId
        self.newGuests = newGuests
        self.includedTaxMinor = includedTaxMinor
    }

    public var totalMinor: Int64 { lines.reduce(0) { $0 + $1.amountMinor } }
}

public struct ExpenseAggregate: Hashable, Sendable {
    public var expense: Expense
    public var lines: [ExpenseLine]
    public var consumers: [LineConsumer]
    public var payments: [ExpensePayment]
    public var journalTx: JournalTx
    public var entries: [JournalEntry]
}

public enum ExpenseBuilder {
    public static func build(_ draft: ExpenseDraft, ledgerParticipantIds: Set<EntityID>, actorId: EntityID, now: Date = Date(), expenseId: EntityID = EntityID()) throws -> ExpenseAggregate {
        guard !draft.payments.isEmpty else { throw DomainError.noPayments }
        let paid = draft.payments.reduce(0) { $0 + $1.amountMinor }
        guard paid == draft.totalMinor else { throw DomainError.paymentsMismatch(expected: draft.totalMinor, actual: paid) }
        guard draft.payments.allSatisfy({ $0.amountMinor > 0 }) else { throw DomainError.invalidAmount }
        if let endsAt = draft.endsAt, endsAt < draft.occurredAt { throw DomainError.invalidDateRange }
        if let original = draft.original, original.minor <= 0 || original.currency == draft.currency { throw DomainError.invalidAmount }
        guard draft.payments.allSatisfy({ ($0.cashback?.minor ?? 1) > 0 }) else { throw DomainError.invalidAmount }
        guard draft.payments.allSatisfy({ $0.cardLast4.map { $0.count == 4 && $0.allSatisfy { $0.isASCII && $0.isNumber } } ?? true }) else { throw DomainError.invalidCard }
        if let tax = draft.includedTaxMinor {
            let items = draft.lines.filter { $0.kind == .item }.reduce(0) { $0 + $1.amountMinor }
            guard tax >= 0, tax <= items else { throw DomainError.invalidAmount }
        }
        let referenced = Set(draft.payments.map(\.participantId) + draft.lines.flatMap { $0.consumers.map(\.participantId) })
        if let outsider = referenced.first(where: { !ledgerParticipantIds.contains($0) }) {
            throw DomainError.participantNotInLedger(outsider)
        }

        let expense = Expense(id: expenseId, ledgerId: draft.ledgerId, merchant: draft.merchant, note: draft.note, category: draft.category, occurredAt: draft.occurredAt, endsAt: draft.endsAt, timeZone: draft.timeZone, currency: draft.currency, original: draft.original, location: draft.location, source: draft.source, createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId, planId: draft.planId, includedTaxMinor: draft.includedTaxMinor)

        var lines: [ExpenseLine] = []
        var consumers: [LineConsumer] = []
        for (index, lineDraft) in draft.lines.enumerated() {
            let line = ExpenseLine(id: EntityID(), expenseId: expenseId, kind: lineDraft.kind, name: lineDraft.name, quantity: lineDraft.quantity, unitMinor: lineDraft.unitMinor, amountMinor: lineDraft.amountMinor, splitRule: lineDraft.splitRule, sortOrder: Int64(index),
                                   refundedAt: lineDraft.refundedAt)
            lines.append(line)
            consumers += lineDraft.consumers.map { LineConsumer(lineId: line.id, participantId: $0.participantId, weight: $0.weight, exactMinor: $0.exactMinor) }
        }
        let payments = draft.payments.map { ExpensePayment(expenseId: expenseId, participantId: $0.participantId, amountMinor: $0.amountMinor, method: $0.method, cardNetwork: $0.cardNetwork, cardLast4: $0.cardLast4, cashback: $0.cashback) }

        let (tx, entries) = try journal(for: expense, lines: lines, consumers: consumers, payments: payments)
        return ExpenseAggregate(expense: expense, lines: lines, consumers: consumers, payments: payments, journalTx: tx, entries: entries)
    }

    public static func journal(for expense: Expense, lines: [ExpenseLine], consumers: [LineConsumer], payments: [ExpensePayment]) throws -> (JournalTx, [JournalEntry]) {
        let allocations = try SplitAllocator.allocate(lines: lines, consumers: consumers)
        let tx = JournalTx(id: EntityID(), ledgerId: expense.ledgerId, sourceType: .expense, sourceId: expense.id, occurredAt: expense.occurredAt)
        var entries = payments.map { JournalEntry(id: EntityID(), txId: tx.id, participantId: $0.participantId, currency: expense.currency, amountMinor: $0.amountMinor) }
        entries += allocations.map { JournalEntry(id: EntityID(), txId: tx.id, participantId: $0.participantId, currency: expense.currency, amountMinor: -$0.owedMinor, lineId: $0.lineId) }
        return (tx, entries)
    }
}
