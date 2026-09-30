import Foundation
import GRDB
import LedgerDomain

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
            guard var plan = try Plan.fetchOne(db, key: id.description), plan.deletedAt == nil else { throw PlanError.notFound }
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
    static func insertPlan(_ db: Database, _ draft: PlanDraft, actorId: EntityID) throws -> Plan {
        let now = Date()
        let plan = Plan(id: EntityID(), draft: try validated(db, draft), createdAt: now, updatedAt: now, version: 1, createdBy: actorId, updatedBy: actorId)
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
        try changePlan(id: id) { plan in plan.deletedAt = Date() }
    }

    public func restorePlan(id: EntityID) throws {
        try changePlan(id: id, deleted: true) { plan in plan.deletedAt = nil }
    }

    public func setExpensePlan(expenseId: EntityID, planId: EntityID?) throws {
        try syncWrite { db in
            guard let expense = try Expense.fetchOne(db, key: expenseId.description), expense.deletedAt == nil else { throw ExpenseStoreError.notFound }
            try Self.validatePlan(db, planId, ledgerId: expense.ledgerId)
            try db.execute(sql: "UPDATE expense SET planId = ?, updatedAt = ?, updatedBy = ?, version = version + 1 WHERE id = ?",
                           arguments: [planId?.description, Date(), actorId.description, expenseId.description])
            try SyncLog.touch(db, .expense, expenseId)
        }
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
    private func changePlan(id: EntityID, deleted: Bool = false, _ change: (inout Plan) -> Void) throws -> Plan {
        try syncWrite { db in
            guard var plan = try Plan.fetchOne(db, key: id.description), (plan.deletedAt != nil) == deleted else { throw PlanError.notFound }
            change(&plan)
            plan.updatedAt = Date()
            plan.updatedBy = actorId
            plan.version += 1
            try plan.update(db)
            try SyncLog.touch(db, .plan, id)
            return plan
        }
    }

    static func validatePlan(_ db: Database, _ planId: EntityID?, ledgerId: EntityID) throws {
        guard let planId else { return }
        guard let plan = try Plan.fetchOne(db, key: planId.description), plan.ledgerId == ledgerId, plan.deletedAt == nil else { throw PlanError.notFound }
    }

    private static func validated(_ db: Database, _ draft: PlanDraft) throws -> PlanDraft {
        let zone = try String.fetchOne(db, sql: "SELECT timeZone FROM ledger WHERE id = ?", arguments: [draft.ledgerId.description])
        return try draft.validated(defaultTimeZone: zone ?? TimeZone.current.identifier)
    }
}
