import Foundation
import GRDB
import LedgerDomain

public struct PlanRelocation: Hashable, Sendable {
    public var planId: EntityID
    // The change's index on the card: its place.ref resolves at changes/<change>/place.
    public var change: Int
    public var hint: PlaceHint
    public var alternativeId: EntityID?
}

extension LedgerStore {
    @discardableResult
    public func createPlan(_ draft: PlanDraft) throws -> Plan {
        try savePlan(id: nil, draft, place: nil, endPlace: nil)
    }

    @discardableResult
    public func savePlan(id: EntityID?, _ draft: PlanDraft, place: Candidate?, endPlace: Candidate?) throws -> Plan {
        try syncWrite { db in
            var draft = draft
            if let place { draft.placeId = try Self.upsertPlace(db, ledgerId: draft.ledgerId, candidate: place).id }
            if let endPlace { draft.endPlaceId = try Self.upsertPlace(db, ledgerId: draft.ledgerId, candidate: endPlace).id }
            draft = try Self.validated(db, draft)
            guard let id else { return try Self.insertPlan(db, draft, actorId: actorId) }
            guard var plan = try Plan.fetchOne(db, key: id.description), plan.deletedAt == nil else { throw PlanError.notFound(.update) }
            try Self.moveAlternatives(db, planId: id, from: plan.startDate, to: draft.startDate, actorId: actorId)
            plan.draft = draft
            plan.updatedAt = Date()
            plan.updatedBy = actorId
            plan.version += 1
            try plan.update(db)
            try SyncLog.touch(db, .plan, id)
            return plan
        }
    }

    @discardableResult
    static func insertPlan(_ db: Database, _ draft: PlanDraft, actorId: EntityID, id: EntityID = EntityID()) throws -> Plan {
        try requireOpenLedgerForNewEntry(db, ledgerId: draft.ledgerId)
        let now = Date()
        let plan = Plan(id: id, draft: try validated(db, draft), createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
        try plan.insert(db)
        try SyncLog.touch(db, .plan, plan.id)
        return plan
    }

    @discardableResult
    public func updatePlan(id: EntityID, _ draft: PlanDraft) throws -> Plan {
        try savePlan(id: id, draft, place: nil, endPlace: nil)
    }

    public func setPlanCanceled(id: EntityID, _ canceled: Bool) throws {
        try changePlan(id: id) { plan in plan.canceledAt = canceled ? Date() : nil }
    }

    public func deletePlan(id: EntityID) throws {
        let now = Date()
        try changePlan(id: id, alongside: { db, _ in try Self.retireAlternatives(db, planId: id, at: now, actorId: self.actorId) }) { plan in plan.deletedAt = now }
    }

    public func restorePlan(id: EntityID) throws {
        try changePlan(id: id, deleted: true, alongside: { db, old in
            try Self.reviveAlternatives(db, planId: id, deletedAt: old.deletedAt, actorId: self.actorId)
        }) { plan in plan.deletedAt = nil }
    }

    public func setExpensePlan(expenseId: EntityID, planId: EntityID?) throws {
        try syncWrite { db in
            guard let expense = try Expense.fetchOne(db, key: expenseId.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound(.expensePlan) }
            try Self.validatePlan(db, planId, ledgerId: expense.ledgerId)
            try db.execute(sql: "UPDATE expense SET planId = ?, updatedAt = ?, updatedBy = ?, version = version + 1 WHERE id = ?",
                           arguments: [planId?.description, Date(), actorId.description, expenseId.description])
            try SyncLog.touch(db, .expense, expenseId)
        }
    }

    public func acceptPlanChanges(messageId: EntityID, ledgerId: EntityID, selected: [Int]) throws -> [PlanRelocation] {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .planChanges,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending(.planChangesCard) }
            let relocations = try applyPlanChanges(db, payload: payload, ledgerId: ledgerId, selected: selected)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', updatedAt = ? WHERE id = ?", arguments: [Date(), messageId.description])
            return relocations
        }
    }

    func applyPlanChanges(_ db: Database, payload: String, ledgerId: EntityID, selected: [Int], ids: CardIDs = .fresh) throws -> [PlanRelocation] {
        let changes = try PlanChangeProposal.decode(payload).changes
        let plans = try Self.fetchPlans(db, ledgerId: ledgerId)
        let alternatives = try Self.fetchPlanAlternatives(db, ledgerId: ledgerId)
        var relocations: [PlanRelocation] = []
        for index in Set(selected).sorted().filter(changes.indices.contains) {
            let change = changes[index]
            guard var plan = change.match(in: plans) else { throw PlanError.notFound(.planChange) }
            switch change.action {
            case .relocate:
                if let hint = change.placeHint { relocations.append(PlanRelocation(planId: plan.id, change: index, hint: hint)) }
                continue
            case .addAlternative:
                let added = try Self.insertAlternative(db, planId: plan.id, change.applied(to: plan), actorId: actorId, id: ids.id(index))
                if let hint = change.placeHint {
                    relocations.append(PlanRelocation(planId: plan.id, change: index, hint: hint, alternativeId: added.id))
                }
                continue
            case .swapAlternative:
                guard let alternative = change.matchAlternative(in: alternatives, of: plan) else { throw PlanError.notFound(.alternative) }
                try Self.swapAlternative(db, id: alternative.id, reason: nil, actorId: actorId)
                continue
            case .cancel: plan.canceledAt = Date()
            case .restore: plan.canceledAt = nil
            case .reschedule, .editNote:
                let draft = try Self.validated(db, change.applied(to: plan))
                try Self.moveAlternatives(db, planId: plan.id, from: plan.startDate, to: draft.startDate, actorId: actorId)
                plan.draft = draft
            }
            plan.updatedAt = Date()
            plan.updatedBy = actorId
            plan.version += 1
            try plan.update(db)
            try SyncLog.touch(db, .plan, plan.id)
        }
        return relocations
    }

    public func acceptBooking(messageId: EntityID, ledgerId: EntityID, timeZone: TimeZone = .current) throws -> (plan: Plan, expense: Expense?) {
        try syncWrite { db in
            guard let message = try Message.fetchOne(db, key: messageId.description), message.kind == .booking,
                  message.proposalState == .pending, let payload = message.payload,
                  let conversation = try Conversation.fetchOne(db, key: message.conversationId.description),
                  conversation.ledgerId == ledgerId else { throw ProposalError.notPending(.bookingCard) }
            let (plan, expense) = try applyBooking(db, payload: payload, createdAt: message.createdAt, ledgerId: ledgerId, timeZone: timeZone,
                                                   paymentPlace: message.resolvedPlace("payment/place")?.candidate)
            try db.execute(sql: "UPDATE message SET proposalState = 'accepted', expenseId = ?, updatedAt = ? WHERE id = ?",
                           arguments: [expense?.id.description, Date(), messageId.description])
            return (plan, expense)
        }
    }

    func applyBooking(_ db: Database, payload: String, createdAt: Date, ledgerId: EntityID, timeZone: TimeZone,
                      ids: CardIDs = .fresh, paymentPlace: Candidate? = nil) throws -> (plan: Plan, expense: Expense?) {
        let proposal = try BookingProposal.decode(payload)
        var plan: Plan
        if proposal.plan != nil {
            guard let found = proposal.matchPlan(in: try Self.fetchPlans(db, ledgerId: ledgerId)) else { throw PlanError.notFound(.bookingPlan) }
            plan = found
            plan.draft = try Self.validated(db, proposal.applied(to: found))
            plan.updatedAt = Date()
            plan.updatedBy = actorId
            plan.version += 1
            try plan.update(db)
            try SyncLog.touch(db, .plan, plan.id)
        } else {
            plan = try Self.insertPlan(db, proposal.booking.draft(ledgerId: ledgerId), actorId: actorId, id: ids.id(0))
        }
        var expense: Expense?
        if let payment = proposal.payment {
            expense = try insertProposalExpense(db, proposal: payment, now: createdAt, ledgerId: ledgerId, planId: plan.id, timeZone: timeZone,
                                                place: paymentPlace, ids: ids, slot: 1)
        }
        return (plan, expense)
    }

    public static func fetchPlans(_ db: Database, ledgerId: EntityID) throws -> [Plan] {
        try Plan.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
            .order(Column("startDate"), Column("startTime"), Column("createdAt"))
            .fetchAll(db)
    }

    public func observePlans(ledgerId: EntityID) -> ValueObservation<ValueReducers.Fetch<[Plan]>> {
        ValueObservation.tracking { try Self.fetchPlans($0, ledgerId: ledgerId) }
    }

    @discardableResult
    private func changePlan(id: EntityID, deleted: Bool = false, alongside: (Database, Plan) throws -> Void = { _, _ in },
                            _ change: (inout Plan) -> Void) throws -> Plan {
        try syncWrite { db in
            guard var plan = try Plan.fetchOne(db, key: id.description), (plan.deletedAt != nil) == deleted else { throw PlanError.notFound(.changePlan) }
            let old = plan
            change(&plan)
            plan.updatedAt = Date()
            plan.updatedBy = actorId
            plan.version += 1
            try plan.update(db)
            try SyncLog.touch(db, .plan, id)
            try alongside(db, old)
            return plan
        }
    }

    static func validatePlan(_ db: Database, _ planId: EntityID?, ledgerId: EntityID) throws {
        guard let planId else { return }
        guard let plan = try Plan.fetchOne(db, key: planId.description), plan.ledgerId == ledgerId, plan.deletedAt == nil else { throw PlanError.notFound(.linkedPlan) }
    }

    static func validated(_ db: Database, _ draft: PlanDraft) throws -> PlanDraft {
        let zone = try String.fetchOne(db, sql: "SELECT timeZone FROM ledger WHERE id = ?", arguments: [draft.ledgerId.description])
        return try draft.validated(defaultTimeZone: zone ?? TimeZone.current.identifier)
    }
}
