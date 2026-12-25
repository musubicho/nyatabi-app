import Foundation
import GRDB
import LedgerDomain

public enum MoveBlock: Hashable, Sendable {
    case completed, readOnly, ambiguousName(String)
}

public enum ExpenseMoveError: Error, Equatable, Sendable {
    case sameLedger, cannotLeaveOut
}

public struct MoveTarget: Hashable, Sendable, Identifiable {
    public var ledger: Ledger
    public var memberCount: Int
    public var missingNames: [String]
    public var needsRate: Bool
    public var blocked: MoveBlock?

    public var id: EntityID { ledger.id }
}

public struct MovePlan: Hashable, Sendable {
    public struct Person: Hashable, Sendable, Identifiable {
        public var id: EntityID
        public var name: String
        public var pays: Bool
        public var shares: Bool
        public var isInTarget: Bool
        public var canLeaveOut: Bool
    }

    public var target: Ledger
    public var people: [Person]
    public var settlementEstimate: Money?
    public var unlinkedPlanTitle: String?
    public var isOutsideTripDates: Bool

    public var needsConfirmation: Bool {
        people.contains { !$0.isInTarget } || unlinkedPlanTitle != nil || isOutsideTripDates
    }
}

public struct MovedExpense: Hashable, Sendable, Codable {
    public var previousId: EntityID
    public var newId: EntityID
}

private struct MoveMatch {
    struct Person {
        var source: Participant
        var targetId: EntityID?
        var pays: Bool
        var shares: Bool
    }

    var people: [Person]
    var ambiguous: String?
}

extension LedgerStore {
    public func moveTargets(expenseId: EntityID) throws -> [MoveTarget] {
        try writer.read { db in
            let (expense, draft) = try Self.movable(db, expenseId)
            let ledgers = try Ledger
                .filter(Column("deletedAt") == nil && Column("id") != expense.ledgerId.description)
                .order(Column("createdAt").desc)
                .fetchAll(db)
            return try ledgers.map { ledger in
                let match = try Self.moveMatch(db, draft, to: ledger.id)
                let readOnly = try Self.isLedgerMembershipReadOnly(db, ledgerId: ledger.id)
                let hasRate = try Self.fetchRates(db, ledgerId: ledger.id).contains { $0.currency == expense.currency && $0.rate > 0 }
                return MoveTarget(
                    ledger: ledger,
                    memberCount: try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil && Column("isGuest") == false).fetchCount(db),
                    missingNames: match.people.filter { $0.targetId == nil }.map(\.source.name),
                    needsRate: expense.currency != ledger.settlementCurrency && !hasRate,
                    blocked: ledger.archivedAt != nil ? .completed : readOnly ? .readOnly : match.ambiguous.map(MoveBlock.ambiguousName)
                )
            }
        }
    }

    public func movePlan(expenseId: EntityID, to ledgerId: EntityID) throws -> MovePlan {
        try writer.read { db in
            let (expense, draft) = try Self.movable(db, expenseId)
            guard let target = try Ledger.fetchOne(db, key: ledgerId.description), target.deletedAt == nil else { throw LedgerLifecycleError.notFound }
            let match = try Self.moveMatch(db, draft, to: ledgerId)
            if let name = match.ambiguous { throw ProposalError.ambiguousMember(name) }
            let rate = try Self.fetchRates(db, ledgerId: ledgerId).first { $0.currency == expense.currency }?.rate
            let plan = try expense.planId.flatMap { try Plan.fetchOne(db, key: $0.description) }
            return MovePlan(
                target: target,
                people: match.people.map { person in
                    MovePlan.Person(id: person.source.id, name: person.source.name, pays: person.pays, shares: person.shares,
                                    isInTarget: person.targetId != nil,
                                    canLeaveOut: person.targetId == nil && Self.leavingOut([person.source.id], from: draft) != nil)
                },
                settlementEstimate: expense.currency == target.settlementCurrency ? nil : rate.map {
                    Money(minor: draft.totalMinor, currency: expense.currency).converted(to: target.settlementCurrency, rate: $0)
                },
                unlinkedPlanTitle: plan?.deletedAt == nil ? plan?.title : nil,
                isOutsideTripDates: Self.isOutsideTripDates(expense, target)
            )
        }
    }

    // Sync actions are delivered per ledger, so an expense can't change ledgers in place: members of the old ledger
    // who aren't in the new one would never learn it left. It is recreated in the target and deleted at the source.
    @discardableResult
    public func moveExpense(id: EntityID, to ledgerId: EntityID, leavingOut: Set<EntityID> = []) throws -> MovedExpense {
        try syncWrite { db in try Self.moveExpense(db, id: id, to: ledgerId, leavingOut: leavingOut, actorId: actorId) }
    }

    static func moveExpense(_ db: Database, id: EntityID, to ledgerId: EntityID, leavingOut: Set<EntityID>, actorId: EntityID) throws -> MovedExpense {
        let (expense, stored) = try Self.movable(db, id)
        guard expense.ledgerId != ledgerId else { throw ExpenseMoveError.sameLedger }
        guard try !Self.isLedgerReadOnly(db, ledgerId: expense.ledgerId), try !Self.isLedgerReadOnly(db, ledgerId: ledgerId) else { throw SyncWriteError.ledgerReadOnly }
        let match = try Self.moveMatch(db, stored, to: ledgerId)
        if let name = match.ambiguous { throw ProposalError.ambiguousMember(name) }
        let missing = Set(match.people.filter { $0.targetId == nil }.map(\.source.id))
        guard leavingOut.isSubset(of: missing), var draft = Self.leavingOut(leavingOut, from: stored) else { throw ExpenseMoveError.cannotLeaveOut }

        var targetIds: [EntityID: EntityID] = [:]
        for person in match.people where !leavingOut.contains(person.source.id) {
            if let targetId = person.targetId {
                targetIds[person.source.id] = targetId
            } else {
                let guest = GuestDraft(name: person.source.name)
                draft.newGuests.append(guest)
                targetIds[person.source.id] = guest.id
            }
        }
        for index in draft.payments.indices {
            draft.payments[index].participantId = targetIds[draft.payments[index].participantId] ?? draft.payments[index].participantId
        }
        for line in draft.lines.indices {
            for consumer in draft.lines[line].consumers.indices {
                let id = draft.lines[line].consumers[consumer].participantId
                draft.lines[line].consumers[consumer].participantId = targetIds[id] ?? id
            }
        }
        draft.ledgerId = ledgerId
        draft.planId = nil
        let created = try Self.insertExpense(db, draft, actorId: actorId)

        let place = try expense.placeId.flatMap { try Place.fetchOne(db, key: $0.description) }.map { try Self.placeCopy(db, $0, in: ledgerId) }
        try db.execute(sql: "UPDATE expense SET placeId = ?, placeQuery = ? WHERE id = ?", arguments: [place?.id, expense.placeQuery, created.id])

        for receipt in try Receipt.filter(Column("expenseId") == id.description).fetchAll(db) {
            let copy = Receipt(id: EntityID(), ledgerId: ledgerId, createdAt: receipt.createdAt, expenseId: created.id, thumbhash: receipt.thumbhash)
            try copy.insert(db)
            try db.execute(sql: """
                INSERT INTO receiptPage (receiptId, page, imageHash, imageBytes, originalHash, originalBytes, thumbnailHash)
                SELECT ?, page, imageHash, imageBytes, originalHash, originalBytes, thumbnailHash FROM receiptPage WHERE receiptId = ?
                """, arguments: [copy.id, receipt.id])
            try SyncLog.touch(db, .receipt, copy.id)
        }

        try Self.carryMyReimbursement(db, from: expense, to: created, actorId: actorId)
        try Self.softDeleteExpense(db, id: id, actorId: actorId)
        return MovedExpense(previousId: id, newId: created.id)
    }

    public func undoMove(_ moved: MovedExpense) throws {
        try syncWrite { db in try Self.undoMove(db, moved, actorId: actorId) }
    }

    static func undoMove(_ db: Database, _ moved: MovedExpense, actorId: EntityID) throws {
        try softDeleteExpense(db, id: moved.newId, actorId: actorId)
        try restoreExpense(db, id: moved.previousId, actorId: actorId)
    }

    private static func movable(_ db: Database, _ id: EntityID) throws -> (Expense, ExpenseDraft) {
        guard let expense = try Expense.fetchOne(db, key: id.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.move) }
        return (expense, try storedDraft(db, expense))
    }

    private static func moveMatch(_ db: Database, _ draft: ExpenseDraft, to ledgerId: EntityID) throws -> MoveMatch {
        let payers = draft.payments.map(\.participantId), sharers = Set(draft.lines.flatMap { $0.consumers.map(\.participantId) })
        var seen = Set<EntityID>()
        let ids = (payers + draft.lines.flatMap { $0.consumers.map(\.participantId) }).filter { seen.insert($0).inserted }
        let locals = try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db)
        var match = MoveMatch(people: [])
        var taken = Set<String>()
        for id in ids {
            guard let source = try Participant.fetchOne(db, key: id.description) else { continue }
            let linked = try EntityID.fetchOne(db, sql: """
                SELECT there.participantId FROM member here JOIN member there ON there.actorId = here.actorId
                JOIN participant p ON p.id = there.participantId
                WHERE here.participantId = ? AND here.deletedAt IS NULL
                    AND there.ledgerId = ? AND there.deletedAt IS NULL AND p.deletedAt IS NULL
                """, arguments: [id.description, ledgerId.description])
            let named = locals.filter { $0.name.caseInsensitiveCompare(source.name) == .orderedSame }
            let targetId = linked ?? named.first?.id
            let key = targetId?.description ?? "name:" + source.name.lowercased()
            if (linked == nil && named.count > 1) || !taken.insert(key).inserted { match.ambiguous = match.ambiguous ?? source.name }
            match.people.append(MoveMatch.Person(source: source, targetId: targetId, pays: payers.contains(id), shares: sharers.contains(id)))
        }
        return match
    }

    private static func leavingOut(_ ids: Set<EntityID>, from draft: ExpenseDraft) -> ExpenseDraft? {
        guard !ids.isEmpty else { return draft }
        guard !draft.payments.contains(where: { ids.contains($0.participantId) }) else { return nil }
        var draft = draft
        for index in draft.lines.indices {
            let consumers = draft.lines[index].consumers
            guard !consumers.contains(where: { ids.contains($0.participantId) && $0.exactMinor != nil }) else { return nil }
            draft.lines[index].consumers = consumers.filter { !ids.contains($0.participantId) }
            guard consumers.isEmpty || !draft.lines[index].consumers.isEmpty else { return nil }
        }
        let everyone = Set(draft.payments.map(\.participantId) + draft.lines.flatMap { $0.consumers.map(\.participantId) })
        var check = draft
        check.planId = nil
        return (try? ExpenseBuilder.build(check, ledgerParticipantIds: everyone, actorId: EntityID())) == nil ? nil : draft
    }

    private static func placeCopy(_ db: Database, _ place: Place, in ledgerId: EntityID) throws -> Place {
        if let providerId = place.providerId,
           let existing = try Place
            .filter(Column("ledgerId") == ledgerId.description && Column("provider") == place.provider && Column("providerId") == providerId)
            .order(Column("id"))
            .fetchOne(db) {
            return existing
        }
        var copy = place
        copy.id = EntityID()
        copy.ledgerId = ledgerId
        copy.createdAt = Date()
        copy.updatedAt = copy.createdAt
        try copy.insert(db)
        try SyncLog.touch(db, .place, copy.id)
        return copy
    }

    private static func isOutsideTripDates(_ expense: Expense, _ ledger: Ledger) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: expense.timeZone) ?? .current
        let parts = calendar.dateComponents([.year, .month, .day], from: expense.occurredAt)
        let day = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        if let start = ledger.startsOn, day < start { return true }
        if let end = ledger.endsOn, day > end { return true }
        return false
    }
}
