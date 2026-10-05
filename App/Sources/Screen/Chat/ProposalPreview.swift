import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI

struct ProposalPreview {
    struct Line {
        var name: String
        var quantity: Int64
        var amount: Money
        var consumers: [String]
        var exact = false
        var treat: String?
    }

    struct Share {
        var name: String
        var amount: Money
    }

    var shares: [Share]
    var merchant: String
    var total: Money
    var settled: Money?
    var payer: String
    var lines: [Line]
    var occurredAt: Date
    var endsAt: Date?
    var original: Money?
    var category: String?
    var note: String?
    var guests: [String]

    static func make(payload: String?, createdAt: Date, ledger: Ledger, store: LedgerStore, expenseId: EntityID? = nil, drafting: Bool = false) -> Result<ProposalPreview, Error> {
        Result {
            let participants = try store.participants(ledgerId: ledger.id)
            if let expenseId {
                return try make(draft: store.editableExpense(id: expenseId).draft, participants: participants, ledger: ledger, store: store)
            }
            let proposal = try ExpenseProposal.decode(payload ?? "")
            let draft = try proposal.draft(ledgerId: ledger.id, participants: participants, now: createdAt, partial: drafting)
            // A partial item list totals only the items so far; the card still shows the amount the model wrote.
            let total = drafting ? Money(parsing: proposal.amount, currency: draft.currency) : nil
            return try make(draft: draft, participants: participants, ledger: ledger, store: store, total: total)
        }
    }

    static func make(draft: ExpenseDraft, participants: [Participant], ledger: Ledger, store: LedgerStore, total: Money? = nil) throws -> ProposalPreview {
        let participants = participants + draft.newGuests.map { $0.participant(ledgerId: ledger.id, actorId: store.actorId) }
        let names = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) })
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participants.map(\.id)), actorId: store.actorId)
        let totals = Dictionary(grouping: aggregate.entries.filter { $0.lineId != nil }, by: \.participantId)
            .mapValues { -$0.reduce(0) { $0 + $1.amountMinor } }
        let shares = participants.compactMap { person in
            totals[person.id].map { Share(name: person.name, amount: Money(minor: $0, currency: draft.currency)) }
        }
        let total = total ?? Money(minor: draft.totalMinor, currency: draft.currency)
        let lines = draft.lines.map { line in
            Line(name: line.name, quantity: line.quantity, amount: Money(minor: line.amountMinor, currency: draft.currency),
                 consumers: line.consumers.compactMap { consumer in
                     names[consumer.participantId].map { name in
                         consumer.exactMinor.map { "\(name) \(Money(minor: $0, currency: draft.currency).formatted)" } ?? name
                     }
                 },
                 exact: line.splitRule == .exact,
                 treat: TreatText.line(line.consumers, names: names))
        }
        let (settlement, rate) = try store.writer.read { db in
            let settlement = try Ledger.fetchOne(db, key: ledger.id.description)?.settlementCurrency ?? ledger.settlementCurrency
            let rate = try LedgerStore.fetchRates(db, ledgerId: ledger.id).first { $0.currency == draft.currency }?.rate
            return (settlement, rate)
        }
        return ProposalPreview(
            shares: shares,
            merchant: draft.merchant,
            total: total,
            settled: settlement != draft.currency ? rate.map { total.converted(to: settlement, rate: $0) } : nil,
            payer: draft.payments.compactMap { names[$0.participantId] }.joined(separator: "、"),
            lines: lines,
            occurredAt: draft.occurredAt,
            endsAt: draft.endsAt,
            original: draft.original,
            category: draft.category,
            note: draft.note,
            guests: participants.filter { person in
                person.isGuest && (draft.payments.contains { $0.participantId == person.id } || draft.lines.contains { $0.consumers.contains { $0.participantId == person.id } })
            }.map(\.name)
        )
    }
}

enum ProposalPlaceRow {
    case searching
    case auto(candidates: [Candidate], selected: Candidate?)
    case multiple(hintName: String, candidates: [Candidate], selected: Candidate?)
    case unresolved
    case fixed(name: String, subtitle: String?)

    init(hint: PlaceHint, candidates list: [Candidate]?, choice: ProposalPlaceChoice?) {
        guard let list else { self = .searching; return }
        guard !list.isEmpty else { self = .unresolved; return }
        let auto = Self.auto(list, hint: hint)
        let selected = PlaceMatching.resolvedPlace(explicit: choice, auto: auto)
        self = auto == nil ? .multiple(hintName: hint.name, candidates: list, selected: selected) : .auto(candidates: list, selected: selected)
    }

    static func auto(_ list: [Candidate], hint: PlaceHint) -> Candidate? {
        guard let first = list.first else { return nil }
        let phone = hint.phone.map(PlaceMatching.normalizePhone)
        return list.count == 1 || (phone != nil && first.phone.map(PlaceMatching.normalizePhone) == phone) ? first : nil
    }

    static func chosen(hint: PlaceHint, candidates list: [Candidate]?, choice: ProposalPlaceChoice?) -> Candidate? {
        guard let list, !list.isEmpty else { return nil }
        return PlaceMatching.resolvedPlace(explicit: choice, auto: auto(list, hint: hint))
    }
}

struct ProposalPlaceValue: View {
    var row: ProposalPlaceRow
    var onSelect: (Candidate?) -> Void

    var body: some View {
        switch row {
        case .searching:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Looking up…")
            }
            .foregroundStyle(.secondary)
        case .fixed(let name, _):
            Text(name)
        case .unresolved:
            Text("To be confirmed").foregroundStyle(.secondary)
        case .auto(let candidates, let selected):
            placeMenu(candidates: candidates, selected: selected, title: selected?.name ?? String(localized: "No place"), count: nil)
        case .multiple(let hintName, let candidates, let selected):
            placeMenu(candidates: candidates, selected: selected, title: selected?.name ?? hintName, count: candidates.count)
        }
    }

    private func placeMenu(candidates: [Candidate], selected: Candidate?, title: String, count: Int?) -> some View {
        Menu {
            ForEach(candidates, id: \.self) { candidate in
                Button {
                    onSelect(candidate)
                } label: {
                    if candidate == selected {
                        Label(candidateLabel(candidate), systemImage: "checkmark")
                    } else {
                        Text(candidateLabel(candidate))
                    }
                }
            }
            Button("No place", role: .destructive) { onSelect(nil) }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(title).foregroundStyle(.primary).lineLimit(1)
                if let count { Text("· \(count) options").foregroundStyle(.secondary).fixedSize() }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func candidateLabel(_ candidate: Candidate) -> String {
        candidate.address.map { "\(candidate.name) · \($0)" } ?? candidate.name
    }
}
