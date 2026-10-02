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

    static func make(payload: String?, createdAt: Date, ledger: Ledger, store: LedgerStore, expenseId: EntityID? = nil) -> Result<ProposalPreview, Error> {
        Result {
            let participants = try store.participants(ledgerId: ledger.id)
            let draft = try expenseId.map { try store.editableExpense(id: $0).draft }
                ?? ExpenseProposal.decode(payload ?? "").draft(ledgerId: ledger.id, participants: participants, now: createdAt)
            return try make(draft: draft, participants: participants, ledger: ledger, store: store)
        }
    }

    static func make(draft: ExpenseDraft, participants: [Participant], ledger: Ledger, store: LedgerStore) throws -> ProposalPreview {
        let participants = participants + draft.newGuests.map { $0.participant(ledgerId: ledger.id, actorId: store.actorId) }
        let names = Dictionary(uniqueKeysWithValues: participants.map { ($0.id, $0.name) })
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(participants.map(\.id)), actorId: store.actorId)
        let totals = Dictionary(grouping: aggregate.entries.filter { $0.lineId != nil }, by: \.participantId)
            .mapValues { -$0.reduce(0) { $0 + $1.amountMinor } }
        let shares = participants.compactMap { person in
            totals[person.id].map { Share(name: person.name, amount: Money(minor: $0, currency: draft.currency)) }
        }
        let total = Money(minor: draft.totalMinor, currency: draft.currency)
        let lines = draft.lines.map { line in
            Line(name: line.name, quantity: line.quantity, amount: Money(minor: line.amountMinor, currency: draft.currency),
                 consumers: line.consumers.compactMap { consumer in
                     names[consumer.participantId].map { name in
                         consumer.exactMinor.map { "\(name) \(Money(minor: $0, currency: draft.currency).formatted)" } ?? name
                     }
                 },
                 exact: line.splitRule == .exact)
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

struct ProposalCardView: View {
    var state: ProposalState
    var preview: Result<ProposalPreview, Error>
    var placeRow: ProposalPlaceRow?
    var planRow: ProposalPlanRow?
    var onAccept: () -> Void
    var onDismiss: () -> Void
    var onOpen: () -> Void
    var onSelectPlace: (Candidate?) -> Void = { _ in }
    var onSelectPlan: (Plan?) -> Void = { _ in }

    var body: some View {
        Group {
            if state == .accepted, case .success(let preview) = preview {
                acceptedRow(preview)
            } else {
                VStack(alignment: .leading, spacing: Spacing.m) {
                    switch preview {
                    case .success(let preview): details(preview)
                    case .failure(let error):
                        Label(error.localizedDescription, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    actions
                }
                .padding(Spacing.l)
                .chatCard()
            }
        }
        .opacity(state == .dismissed ? 0.55 : 1)
        .padding(.vertical, 4)
    }

    private func tile(_ preview: ProposalPreview) -> some View {
        IconTile(symbol: CategoryStyle.symbol(for: preview.category), color: Color(uiColor: CategoryStyle.color(for: preview.category)))
    }

    private func acceptedRow(_ preview: ProposalPreview) -> some View {
        Button(action: onOpen) {
            HStack(spacing: Spacing.m) {
                tile(preview)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.merchant)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                    HStack(spacing: Spacing.xs) {
                        Image(systemName: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(Color.matcha)
                        Text(acceptedDetail(preview))
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    if case .fixed(let plan) = planRow {
                        Text("行程 · \(ProposalPlanRow.label(plan))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: Spacing.s)
                Text(preview.total.formatted)
                    .font(.system(.body, design: .rounded, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, Spacing.m)
            .padding(.horizontal, Spacing.l)
            .chatCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func acceptedDetail(_ preview: ProposalPreview) -> String {
        let split = preview.lines.count == 1 ? preview.lines.first.map(Self.shortSplit) : "\(preview.lines.count) 项"
        return ["已记账", preview.payer.isEmpty ? nil : "\(preview.payer) 付", split].compactMap { $0 }.joined(separator: " · ")
    }

    static func shortSplit(_ line: ProposalPreview.Line) -> String {
        if line.exact { return "按金额分" }
        return line.consumers.count == 1 ? "\(line.consumers[0]) 个人" : "\(line.consumers.count) 人均分"
    }

    private func details(_ preview: ProposalPreview) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(alignment: .top, spacing: Spacing.m) {
                tile(preview)
                VStack(alignment: .leading, spacing: 2) {
                    Text(preview.merchant)
                        .font(.body.weight(.medium))
                    Text([preview.category, ExpenseDates.label(preview.occurredAt, preview.endsAt)].compactMap { $0 }.joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: Spacing.s)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(preview.total.formatted)
                        .font(.system(.title3, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                    if let settled = preview.settled {
                        Text("≈ \(settled.formatted)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
            Divider()
            Grid(alignment: .leading, horizontalSpacing: Spacing.m, verticalSpacing: Spacing.s) {
                row("付款", preview.payer)
                if preview.lines.count == 1, let line = preview.lines.first {
                    row("分摊", splitLabel(line))
                }
                if let original = preview.original { row("标价", original.formatted) }
                if let note = preview.note, !note.isEmpty { row("备注", note) }
                if !preview.guests.isEmpty { row("来宾", preview.guests.joined(separator: "、")) }
                if let planRow {
                    GridRow {
                        Text("行程").foregroundStyle(.secondary)
                        ProposalPlanValue(row: planRow, onSelect: onSelectPlan)
                    }
                }
                if let placeRow {
                    GridRow {
                        Text("地点").foregroundStyle(.secondary)
                        ProposalPlaceValue(row: placeRow, onSelect: onSelectPlace)
                    }
                }
            }
            .font(.subheadline)
            if !preview.guests.isEmpty {
                Text("来宾只参与选中的消费，后续不会默认选中。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if preview.lines.count > 1 {
                VStack(alignment: .leading, spacing: 8) {
                    Text("项目明细").font(.subheadline.weight(.semibold))
                    ForEach(preview.lines.indices, id: \.self) { index in
                        let line = preview.lines[index]
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(line.name)
                                if line.quantity > 1 { Text("× \(line.quantity)").foregroundStyle(.secondary) }
                                Spacer()
                                Text(line.amount.formatted).monospacedDigit()
                            }
                            Text("分摊：\(splitLabel(line))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Divider()
                Text("每人应承担").font(.subheadline.weight(.semibold))
                ForEach(preview.shares.indices, id: \.self) { index in
                    HStack {
                        Text(preview.shares[index].name)
                        Spacer()
                        Text(preview.shares[index].amount.formatted).monospacedDigit()
                    }
                    .font(.subheadline)
                }
            }
        }
    }

    private func splitLabel(_ line: ProposalPreview.Line) -> String {
        let consumers = line.consumers
        if line.exact { return consumers.joined(separator: "、") }
        return consumers.count == 1 ? "\(consumers[0]) 个人" : "\(consumers.joined(separator: "、"))（\(consumers.count) 人均分）"
    }

    private func row(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title).foregroundStyle(.secondary)
            Text(value)
        }
    }

    @ViewBuilder
    private var actions: some View {
        switch state {
        case .pending:
            HStack(spacing: Spacing.s) {
                Spacer()
                Button("不用了", role: .cancel, action: onDismiss).buttonStyle(.glass)
                if case .success = preview {
                    Button("记账", action: onAccept)
                        .buttonStyle(.glassProminent)
                        .accessibilityIdentifier("proposal-accept")
                }
            }
        case .accepted:
            Button(action: onOpen) {
                Label("已记账", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.glass)
            .foregroundStyle(Color.matcha)
        case .dismissed:
            Text("已忽略")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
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
                Text("正在解析…")
            }
            .foregroundStyle(.secondary)
        case .fixed(let name, _):
            Text(name)
        case .unresolved:
            Text("待确认").foregroundStyle(.secondary)
        case .auto(let candidates, let selected):
            placeMenu(candidates: candidates, selected: selected, title: selected?.name ?? "不关联地点", count: nil)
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
            Button("不关联地点", role: .destructive) { onSelect(nil) }
        } label: {
            HStack(spacing: Spacing.xs) {
                Text(title).foregroundStyle(.primary).lineLimit(1)
                if let count { Text("· \(count) 个候选").foregroundStyle(.secondary).fixedSize() }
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
