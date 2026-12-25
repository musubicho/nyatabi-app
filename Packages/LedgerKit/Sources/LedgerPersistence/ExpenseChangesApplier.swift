import Foundation
import GRDB
import LedgerDomain

private typealias Problem = ExpenseChangesProposal.Problem

// The resent bill would drop split detail the propose_expense format cannot carry.
struct SplitDetailLost: Error {}

enum ExpenseChangeMath {
    // The model resends the whole bill; what propose_expense cannot express is kept from the stored one.
    static func updatedDraft(_ db: Database, expense: Expense, proposal: ExpenseProposal) throws -> ExpenseDraft {
        let old = try LedgerStore.storedDraft(db, expense)
        let participants = try Participant.filter(Column("ledgerId") == expense.ledgerId.description && Column("deletedAt") == nil)
            .order(Column("createdAt")).fetchAll(db)
        var draft = try proposal.draft(ledgerId: expense.ledgerId, participants: participants, now: expense.occurredAt,
                                       timeZone: TimeZone(identifier: expense.timeZone) ?? .current)
        draft.timeZone = old.timeZone
        if sameLines(old.lines, draft.lines) {
            // Only payer, merchant, time or notes changed: keep the stored lines with their weights, kinds and rules.
            draft.lines = old.lines
            draft.includedTaxMinor = old.includedTaxMinor
            draft.newGuests = draft.newGuests.filter { guest in draft.payments.contains { $0.participantId == guest.id } }
        } else if hasDetail(old) || (old.lines.count > 1 && draft.lines.count < old.lines.count) {
            throw SplitDetailLost()
        }
        if proposal.endsAt == nil { draft.endsAt = old.endsAt }
        if proposal.category == nil { draft.category = old.category }
        if proposal.note == nil { draft.note = old.note }
        if proposal.originalAmount == nil { draft.original = old.original }
        draft.location = old.location
        draft.source = old.source
        draft.planId = proposal.plan == nil ? old.planId : proposal.matchPlan(in: try LedgerStore.fetchPlans(db, ledgerId: expense.ledgerId))?.id ?? old.planId
        if draft.lines != old.lines, proposal.includedTax == nil, proposal.addedTax == nil, let tax = old.includedTaxMinor, tax <= draft.totalMinor {
            draft.includedTaxMinor = tax
        }
        for index in draft.payments.indices {
            guard let prior = old.payments.first(where: { $0.participantId == draft.payments[index].participantId }) else { continue }
            if proposal.paymentMethod == nil {
                draft.payments[index].method = prior.method
                draft.payments[index].cardNetwork = prior.cardNetwork
                draft.payments[index].cardLast4 = prior.cardLast4
            }
            draft.payments[index].cashback = prior.cashback
        }
        return draft
    }

    // Same items in the same order, with the same amounts and the same people sharing each; kinds and weights cannot be resent.
    static func sameLines(_ stored: [LineDraft], _ resent: [LineDraft]) -> Bool {
        let sharers = { (line: LineDraft) in Set(line.consumers.filter { $0.weight > 0 || ($0.exactMinor ?? 0) > 0 }.map(\.participantId)) }
        return stored.count == resent.count && zip(stored, resent).allSatisfy { old, new in
            old.name.trimmingCharacters(in: .whitespacesAndNewlines) == new.name.trimmingCharacters(in: .whitespacesAndNewlines)
                && old.amountMinor == new.amountMinor && (old.splitRule == .proportional || sharers(old) == sharers(new))
        }
    }

    // Service, tip and rounding lines, proportional or multi-line exact splits, and weights that are not a treat.
    static func hasDetail(_ draft: ExpenseDraft) -> Bool {
        draft.lines.contains { line in
            [.service, .tip, .rounding].contains(line.kind) || line.splitRule == .proportional
                || (line.splitRule == .exact && draft.lines.count > 1) || TreatShape(line.consumers) == .custom
        }
    }

    static func share(_ db: Database, draft: ExpenseDraft, participantId: EntityID, actorId: EntityID) throws -> Int64 {
        let ids = try Participant.filter(Column("ledgerId") == draft.ledgerId.description && Column("deletedAt") == nil).fetchAll(db).map(\.id)
        let aggregate = try ExpenseBuilder.build(draft, ledgerParticipantIds: Set(ids + draft.newGuests.map(\.id)), actorId: actorId)
        return -aggregate.entries.filter { $0.lineId != nil && $0.participantId == participantId }.reduce(0) { $0 + $1.amountMinor }
    }

    static func liveExpense(_ db: Database, _ raw: String?) throws -> Expense {
        guard let id = raw.flatMap(EntityID.init), let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else {
            throw ExpenseStoreError.notFound(.update)
        }
        return expense
    }
}

final class ExpenseChangesPlanner {
    private let db: Database
    private let me: EntityID?
    private let actorId: EntityID
    private let ledgerId: EntityID
    private var sharesAfterUpdate: [EntityID: Int64] = [:]
    // After accepting, the stored bill is the new one; the card still shows what it was before.
    private let appliedBefore: [Int: ExpenseDraft]

    init(db: Database, ledgerId: EntityID, actorId: EntityID, outcome: ExpenseChangesProposal.Outcome? = nil) throws {
        self.db = db
        self.actorId = actorId
        self.ledgerId = ledgerId
        var before: [Int: ExpenseDraft] = [:]
        if let outcome, !outcome.undone {
            for case let .expense(index, _, draft, _) in outcome.undo { before[index] = draft }
        }
        appliedBefore = before
        me = try LedgerStore.fetchMyParticipantId(db, ledgerId: ledgerId, actorId: actorId)
    }

    func row(_ index: Int, _ change: ExpenseChangesProposal.Change) -> ExpenseChangeRow {
        do {
            return try build(index, change)
        } catch {
            return ExpenseChangeRow(id: index, kind: Self.kind(change.op), title: "", currency: "", problem: .invalid)
        }
    }

    private static func kind(_ op: ExpenseChangesProposal.Op) -> ExpenseChangeRow.Kind {
        switch op {
        case .update: .update
        case .delete: .delete
        case .reimburse: .reimburse
        case .unreimburse: .unreimburse
        case .cashback: .cashback
        case .refund: .refund
        case .move: .move
        case .deleteTransfer: .deleteTransfer
        }
    }

    private func build(_ index: Int, _ change: ExpenseChangesProposal.Change) throws -> ExpenseChangeRow {
        if change.op == .deleteTransfer {
            guard let id = change.transferId.flatMap(EntityID.init), let transfer = try Transfer.fetchOne(db, key: id.description) else { throw ProposalError.malformed(.expenseChangesCard) }
            let names = try [transfer.fromParticipantId, transfer.toParticipantId].map { try Participant.fetchOne(db, key: $0.description)?.name ?? "" }
            return ExpenseChangeRow(id: index, kind: .deleteTransfer, title: names.joined(separator: " → "), occurredAt: transfer.occurredAt,
                                    currency: transfer.currency, amount: Money(minor: transfer.amountMinor, currency: transfer.currency))
        }
        guard let id = change.expenseId.flatMap(EntityID.init), let expense = try Expense.fetchOne(db, key: id.description) else { throw ProposalError.malformed(.expenseChangesCard) }
        let currency = expense.currency
        let total = try Int64.fetchOne(db, sql: "SELECT COALESCE(SUM(amountMinor), 0) FROM expenseLine WHERE expenseId = ?", arguments: [id.description]) ?? 0
        let stored = try me.map { try LedgerStore.fetchShare(db, expenseId: id, participantId: $0) } ?? 0
        let share = sharesAfterUpdate[id] ?? stored
        let reimbursed = try me.flatMap { try LedgerStore.fetchReimbursements(db, expenseId: id)[$0] } ?? 0
        var row = ExpenseChangeRow(id: index, kind: Self.kind(change.op), title: expense.merchant, category: expense.category,
                                   occurredAt: expense.occurredAt, currency: currency)
        switch change.op {
        case .update:
            if let before = appliedBefore[index] {
                let now = try LedgerStore.storedDraft(db, expense)
                row.before = Money(minor: before.totalMinor, currency: before.currency)
                row.amount = Money(minor: now.totalMinor, currency: now.currency)
                row.myShareBefore = try me.map { try ExpenseChangeMath.share(db, draft: before, participantId: $0, actorId: actorId) }
                row.myShareAfter = stored
                return row
            }
            guard let proposal = change.expense else { throw ProposalError.malformed(.expenseChangesCard) }
            row.before = Money(minor: total, currency: currency)
            let draft: ExpenseDraft
            do {
                draft = try ExpenseChangeMath.updatedDraft(db, expense: expense, proposal: proposal)
            } catch is SplitDetailLost {
                row.problem = .detail
                return row
            }
            let after = try me.map { try ExpenseChangeMath.share(db, draft: draft, participantId: $0, actorId: actorId) } ?? 0
            sharesAfterUpdate[id] = after
            row.title = draft.merchant
            row.before = Money(minor: total, currency: currency)
            row.amount = Money(minor: draft.totalMinor, currency: draft.currency)
            row.myShareBefore = share
            row.myShareAfter = after
            row.mySpendDelta = after - share
        case .delete:
            row.amount = Money(minor: total, currency: currency)
            row.mySpendDelta = -(share - reimbursed)
        case .reimburse:
            let amount = try change.amount.map { try ExpenseChangesProposal.minorUnits($0, currency: currency) } ?? share
            row.amount = Money(minor: amount, currency: currency)
            row.wholeBill = share == total
            row.mySpendDelta = -(amount - reimbursed)
        case .unreimburse:
            row.amount = Money(minor: reimbursed, currency: currency)
            row.mySpendDelta = reimbursed
        case .cashback:
            let code = (change.currency ?? currency).uppercased()
            row.amount = Money(minor: try ExpenseChangesProposal.minorUnits(change.amount ?? "", currency: code), currency: code)
        case .refund:
            try refundRow(&row, index, change, expense: expense, share: share)
        case .move:
            row.amount = Money(minor: total, currency: currency)
            row.targetLedger = change.ledger?.trimmingCharacters(in: .whitespacesAndNewlines)
            do {
                row.targetLedger = try ExpenseChangeMath.moveTarget(db, from: ledgerId, name: change.ledger).name
            } catch is MoveTargetUnavailable {
                row.problem = .target
            } catch {
                row.problem = .invalid
            }
        case .deleteTransfer:
            break
        }
        return row
    }

    private func refundRow(_ row: inout ExpenseChangeRow, _ index: Int, _ change: ExpenseChangesProposal.Change, expense: Expense, share: Int64) throws {
        let total = try LedgerStore.storedDraft(db, expense).totalMinor
        row.amount = Money(minor: (try? ExpenseChangesProposal.minorUnits(change.amount ?? "", currency: expense.currency)) ?? 0, currency: expense.currency)
        if let before = appliedBefore[index] {
            row.before = Money(minor: before.totalMinor, currency: before.currency)
            row.myShareBefore = try me.map { try ExpenseChangeMath.share(db, draft: before, participantId: $0, actorId: actorId) }
            row.myShareAfter = share
            return
        }
        row.before = Money(minor: total, currency: expense.currency)
        let after: Int64
        do {
            let draft = try ExpenseChangeMath.refundedDraft(db, expense: expense, change: change)
            after = try me.map { try ExpenseChangeMath.share(db, draft: draft, participantId: $0, actorId: actorId) } ?? 0
        } catch is RefundNeedsOnePayer {
            row.problem = .payers
            return
        } catch {
            row.problem = .invalid
            return
        }
        sharesAfterUpdate[expense.id] = after
        row.myShareBefore = share
        row.myShareAfter = after
        row.mySpendDelta = after - share
    }
}

struct ExpenseChangesApplier {
    let db: Database
    let ledgerId: EntityID
    let actorId: EntityID
    var leavingOut: [Int: Set<EntityID>] = [:]

    // Moves go last: once a bill has left this ledger, the other rows could no longer reach it.
    func apply(_ proposal: ExpenseChangesProposal, selected: Set<Int>) throws -> ExpenseChangesProposal.Outcome {
        var outcome = ExpenseChangesProposal.Outcome()
        var versions: [EntityID: Int64] = [:]
        let me = try LedgerStore.fetchMyParticipantId(db, ledgerId: ledgerId, actorId: actorId)
        let chosen = proposal.changes.indices.filter { selected.contains($0) }
        let ordered = chosen.filter { proposal.changes[$0].op != .move } + chosen.filter { proposal.changes[$0].op == .move }
        for index in ordered {
            let change = proposal.changes[index]
            var done: (ExpenseChangesProposal.UndoStep, EntityID?, Int64?)?
            do {
                try db.inSavepoint {
                    done = try applyOne(index, change, me: me, versions: versions)
                    return .commit
                }
            } catch {
                outcome.skipped[index] = Self.problem(error)
                continue
            }
            guard let (step, id, version) = done else { continue }
            outcome.undo.append(step)
            outcome.applied.append(index)
            if let id, let version { versions[id] = version }
        }
        return outcome
    }

    private static func problem(_ error: Error) -> Problem {
        switch error {
        case ExpenseStoreError.versionConflict, ExpenseStoreError.notFound: .changed
        case is SplitDetailLost: .detail
        case is RefundNeedsOnePayer: .payers
        case is MoveTargetUnavailable, SyncWriteError.ledgerReadOnly: .target
        default: .invalid
        }
    }

    private func expected(_ change: ExpenseChangesProposal.Change, _ id: EntityID, _ versions: [EntityID: Int64]) throws -> Int64 {
        guard let version = versions[id] ?? Int64(change.version) else { throw ProposalError.malformed(.expenseChangesCard) }
        return version
    }

    private func applyOne(_ index: Int, _ change: ExpenseChangesProposal.Change, me: EntityID?, versions: [EntityID: Int64])
        throws -> (ExpenseChangesProposal.UndoStep, EntityID?, Int64?) {
        if change.op == .deleteTransfer {
            guard let id = change.transferId.flatMap(EntityID.init), let transfer = try Transfer.fetchOne(db, key: id.description),
                  transfer.ledgerId == ledgerId, transfer.deletedAt == nil else { throw ExpenseStoreError.notFound(.softDelete) }
            guard transfer.version == (try expected(change, id, versions)) else { throw ExpenseStoreError.versionConflict }
            try LedgerStore.deleteTransfer(db, id: id, actorId: actorId)
            return (.transfer(index: index, transferId: id, afterVersion: transfer.version + 1), nil, nil)
        }
        let expense = try ExpenseChangeMath.liveExpense(db, change.expenseId)
        guard expense.ledgerId == ledgerId else { throw ExpenseStoreError.notFound(.update) }
        let id = expense.id
        let version = try expected(change, id, versions)
        guard expense.version == version else { throw ExpenseStoreError.versionConflict }
        switch change.op {
        case .update:
            guard let proposal = change.expense else { throw ProposalError.malformed(.expenseChangesCard) }
            let before = try LedgerStore.storedDraft(db, expense)
            let after = try LedgerStore.updateExpense(db, id: id, try ExpenseChangeMath.updatedDraft(db, expense: expense, proposal: proposal),
                                                      expectedVersion: version, actorId: actorId)
            return (.expense(index: index, expenseId: id, before: before, afterVersion: after), id, after)
        case .delete:
            try LedgerStore.softDeleteExpense(db, id: id, actorId: actorId)
            return (.deleted(index: index, expenseId: id, afterVersion: version + 1), id, version + 1)
        case .reimburse, .unreimburse:
            guard let me else { throw ExpenseStoreError.notFound(.reimbursement) }
            let before = try LedgerStore.fetchReimbursements(db, expenseId: id)[me] ?? 0
            let amount: Int64 = change.op == .unreimburse ? 0
                : try change.amount.map { try ExpenseChangesProposal.minorUnits($0, currency: expense.currency) } ?? LedgerStore.fetchShare(db, expenseId: id, participantId: me)
            if change.op == .unreimburse, before == 0 { throw ProposalError.malformed(.expenseChangesCard) }
            try LedgerStore.setReimbursement(db, expense: expense, participantId: me, amountMinor: amount, actorId: actorId)
            return (.reimbursement(index: index, expenseId: id, participantId: me, before: before, after: amount), nil, nil)
        case .cashback:
            guard let me else { throw ExpenseStoreError.notFound(.cashbackPayer) }
            let code = (change.currency ?? expense.currency).uppercased()
            let cashback = Money(minor: try ExpenseChangesProposal.minorUnits(change.amount ?? "", currency: code), currency: code)
            let prior = try ExpensePayment.filter(Column("expenseId") == id.description && Column("participantId") == me.description).fetchOne(db)
            guard let prior, prior.method == "card" else { throw ExpenseStoreError.notFound(.cashbackPayer) }
            let after = try LedgerStore.setCashback(db, expenseId: id, participantId: me, cashback: cashback, actorId: actorId)
            return (.cashback(index: index, expenseId: id, participantId: me, before: prior.cashback, afterVersion: after), id, after)
        case .refund:
            let before = try LedgerStore.storedDraft(db, expense)
            let after = try LedgerStore.updateExpense(db, id: id, try ExpenseChangeMath.refundedDraft(db, expense: expense, change: change),
                                                      expectedVersion: version, actorId: actorId)
            return (.expense(index: index, expenseId: id, before: before, afterVersion: after), id, after)
        case .move:
            let target = try ExpenseChangeMath.moveTarget(db, from: ledgerId, name: change.ledger)
            let moved = try LedgerStore.moveExpense(db, id: id, to: target.id, leavingOut: leavingOut[index] ?? [], actorId: actorId)
            guard let newVersion = try self.version(of: moved.newId) else { throw ExpenseStoreError.notFound(.move) }
            return (.moved(index: index, previousId: id, newId: moved.newId, newVersion: newVersion), id, try self.version(of: id))
        case .deleteTransfer:
            throw ProposalError.malformed(.expenseChangesCard)
        }
    }

    // Reverse order; a bill someone changed after the card is left alone and reported.
    func undo(_ steps: [ExpenseChangesProposal.UndoStep]) throws -> [Int] {
        var skipped: [Int] = []
        var versions: [EntityID: Int64] = [:]
        for step in steps.reversed() {
            var moved: (EntityID, Int64)?
            do {
                try db.inSavepoint {
                    moved = try undoOne(step, versions: versions)
                    return .commit
                }
            } catch {
                skipped.append(step.index)
                continue
            }
            if let (id, version) = moved { versions[id] = version }
        }
        return skipped.sorted()
    }

    private func version(of id: EntityID) throws -> Int64? {
        try Int64.fetchOne(db, sql: "SELECT version FROM expense WHERE id = ?", arguments: [id.description])
    }

    private func undoOne(_ step: ExpenseChangesProposal.UndoStep, versions: [EntityID: Int64]) throws -> (EntityID, Int64)? {
        switch step {
        case let .expense(_, id, before, afterVersion):
            let want = versions[id] ?? afterVersion
            let after = try LedgerStore.updateExpense(db, id: id, before, expectedVersion: want, actorId: actorId)
            return (id, after)
        case let .deleted(_, id, afterVersion):
            guard let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt != nil,
                  expense.version == versions[id] ?? afterVersion else { throw ExpenseStoreError.versionConflict }
            try LedgerStore.restoreExpense(db, id: id, actorId: actorId)
            return try version(of: id).map { (id, $0) }
        case let .reimbursement(_, id, participantId, before, after):
            guard let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil,
                  (try LedgerStore.fetchReimbursements(db, expenseId: id)[participantId] ?? 0) == after else { throw ExpenseStoreError.versionConflict }
            try LedgerStore.setReimbursement(db, expense: expense, participantId: participantId, amountMinor: before, actorId: actorId)
            return nil
        case let .cashback(_, id, participantId, before, afterVersion):
            guard try version(of: id) == versions[id] ?? afterVersion else { throw ExpenseStoreError.versionConflict }
            let after = try LedgerStore.setCashback(db, expenseId: id, participantId: participantId, cashback: before, actorId: actorId)
            return (id, after)
        case let .moved(_, previousId, newId, newVersion):
            guard try version(of: newId) == newVersion, try Expense.fetchOne(db, key: newId.description)?.deletedAt == nil else {
                throw ExpenseStoreError.versionConflict
            }
            try LedgerStore.undoMove(db, MovedExpense(previousId: previousId, newId: newId), actorId: actorId)
            return try version(of: previousId).map { (previousId, $0) }
        case let .transfer(_, id, afterVersion):
            guard let transfer = try Transfer.fetchOne(db, key: id.description), transfer.deletedAt != nil, transfer.version == afterVersion else {
                throw ExpenseStoreError.versionConflict
            }
            try LedgerStore.restoreTransfer(db, id: id, actorId: actorId)
            return nil
        }
    }
}
