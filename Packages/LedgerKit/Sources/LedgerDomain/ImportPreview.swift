import Foundation

// What an import card will leave in the ledger, worked out the way Import records it (ExpenseProposal.draft, then the
// journal), so the card and its row list show the same split Import writes. Amounts across currencies add up only with
// every rate; without one there is no total and no balance, only each currency's own sum.
public struct ImportPreview: Sendable {
    public struct Row: Hashable, Sendable {
        public var row: Int?
        // yyyy-MM-dd as the file gave it, nil when the row had no date.
        public var day: String?
        public var merchant: String
        public var category: String?
        public var amount: Money
        public var payer: String
        // Who shares it, in ledger order; exact when the shares are not even.
        public var consumers: [String]
        public var isEven: Bool
    }

    public struct Person: Hashable, Sendable {
        public var name: String
        public var paid: Money
        public var share: Money
        public var net: Money { Money(minor: paid.minor - share.minor, currency: paid.currency) }
    }

    public struct Category: Hashable, Sendable {
        public var category: String
        public var amount: Money
    }

    public struct RowError: Error, Equatable {
        public var row: Int?
        public var error: ProposalError
    }

    public var settlement: String
    public var rows: [Row]
    public var plans: [ImportProposal.Entry<PlanProposal.Item>]
    public var skipped: [ImportProposal.Skipped]
    // Each currency's sum, by currency code.
    public var totals: [Money]
    public var missingRates: [String]
    public var total: Money?
    // Largest first, in the settlement currency; empty without every rate.
    public var categories: [Category]
    // In ledger order, in the settlement currency; nil without every rate.
    public var people: [Person]?
    public var firstDay: String?
    public var lastDay: String?

    public var days: Int {
        let days = Set(rows.compactMap(\.day) + plans.compactMap(\.value.startDate))
        guard let firstDay, let lastDay, let span = LocalClock.days(from: firstDay, to: lastDay) else { return days.count }
        return span + 1
    }

    // `people` names the ledger's members in order (a new ledger: its owner, then its members); `rates` gives how much of
    // the settlement currency one unit of each other currency is.
    public init(_ proposal: ImportProposal, people: [String], settlement: String, rates: [String: Decimal]) throws {
        let ledgerId = EntityID()
        let now = Date()
        let participants = people.map {
            Participant(id: EntityID(), ledgerId: ledgerId, name: $0, createdAt: now, updatedAt: now, version: 1, createdBy: ledgerId, updatedBy: ledgerId)
        }
        var names = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) })
        var order = people
        var rows: [Row] = []
        // Per person, per currency, in minor units of that currency.
        var paid: [String: [String: Int64]] = [:], shares: [String: [String: Int64]] = [:]
        var byCurrency: [String: Int64] = [:], byCategory: [String: [String: Int64]] = [:]
        for entry in proposal.expenses {
            let draft: ExpenseDraft
            do {
                draft = try entry.value.draft(ledgerId: ledgerId, participants: participants, now: now, timeZone: TimeZone(identifier: "UTC") ?? .current)
            } catch let error as ProposalError { throw RowError(row: entry.row, error: error) }
            for guest in draft.newGuests where names[guest.id] == nil {
                names[guest.id] = guest.name
                order.append(guest.name)
            }
            let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(names.keys), actorId: ledgerId, now: now)
            let currency = draft.currency
            for payment in aggregate.payments { paid[names[payment.participantId] ?? "", default: [:]][currency, default: 0] += payment.amountMinor }
            for owed in aggregate.entries where owed.lineId != nil {
                shares[names[owed.participantId] ?? "", default: [:]][currency, default: 0] -= owed.amountMinor
            }
            byCurrency[currency, default: 0] += draft.totalMinor
            byCategory[draft.category.flatMap { $0.isEmpty ? nil : $0 } ?? CategoryPresets.other, default: [:]][currency, default: 0] += draft.totalMinor
            var consumers: [String] = []
            for consumer in aggregate.consumers {
                if let name = names[consumer.participantId], !consumers.contains(name) { consumers.append(name) }
            }
            // Even when every share is within one minor unit of the others (an even split's rounding).
            let owed = aggregate.entries.filter { $0.lineId != nil }.map(\.amountMinor)
            rows.append(Row(row: entry.row, day: entry.value.occurredAt.map { String($0.prefix(10)) }, merchant: draft.merchant, category: draft.category,
                            amount: Money(minor: draft.totalMinor, currency: currency), payer: entry.value.payer.trimmingCharacters(in: .whitespaces),
                            consumers: consumers.sorted { (order.firstIndex(of: $0) ?? .max) < (order.firstIndex(of: $1) ?? .max) },
                            isEven: (owed.max() ?? 0) - (owed.min() ?? 0) <= 1))
        }
        self.settlement = settlement
        self.rows = rows.sorted { ($0.day ?? "~", $0.row ?? .max) < ($1.day ?? "~", $1.row ?? .max) }
        plans = proposal.plans
        skipped = proposal.unrecognized
        totals = byCurrency.keys.sorted().map { Money(minor: byCurrency[$0] ?? 0, currency: $0) }
        let rate = { (currency: String) -> Decimal? in currency == settlement ? 1 : rates[currency].flatMap { $0 > 0 ? $0 : nil } }
        missingRates = byCurrency.keys.sorted().filter { rate($0) == nil }
        let convert = { (amounts: [String: Int64]) -> Money in
            Money(minor: amounts.reduce(Int64(0)) { sum, amount in
                sum + Money(minor: amount.value, currency: amount.key).converted(to: settlement, rate: rate(amount.key) ?? 0).minor
            }, currency: settlement)
        }
        let complete = missingRates.isEmpty
        total = complete ? convert(byCurrency) : nil
        categories = complete
            ? byCategory.map { Category(category: $0.key, amount: convert($0.value)) }.sorted { $0.amount.minor > $1.amount.minor }
            : []
        self.people = complete
            ? order.map { Person(name: $0, paid: convert(paid[$0] ?? [:]), share: convert(shares[$0] ?? [:])) }
            : nil
        let days = rows.compactMap(\.day) + plans.compactMap(\.value.startDate)
        firstDay = days.min()
        lastDay = days.max()
    }
}
