import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func addPlanAlternative(planId: EntityID, _ draft: PlanDraft, place: Candidate?, endPlace: Candidate?) throws -> PlanAlternative {
        try syncWrite { db in
            guard let plan = try Plan.fetchOne(db, key: planId.description), plan.deletedAt == nil else { throw PlanError.notFound(.alternativePlan) }
            var draft = draft
            draft.ledgerId = plan.ledgerId
            return try Self.insertAlternative(db, planId: planId, try Self.resolvedPlaces(db, draft, place: place, endPlace: endPlace), actorId: actorId)
        }
    }

    @discardableResult
    static func insertAlternative(_ db: Database, planId: EntityID, _ draft: PlanDraft, actorId: EntityID, id: EntityID = EntityID()) throws -> PlanAlternative {
        guard let plan = try Plan.fetchOne(db, key: planId.description), plan.deletedAt == nil else { throw PlanError.notFound(.alternativePlan) }
        try requireOpenLedgerForNewEntry(db, ledgerId: plan.ledgerId)
        let siblings = try liveAlternatives(db, planId: planId)
        guard siblings.count < PlanAlternative.limit else { throw PlanError.tooManyAlternatives }
        var draft = draft
        draft.ledgerId = plan.ledgerId
        let alternative = PlanAlternative(id: id, planId: planId, draft: try validated(db, draft),
                                          sortIndex: (siblings.map(\.sortIndex).max() ?? -1) + 1, createdAt: Date(), version: 1, createdBy: actorId)
        try alternative.insert(db)
        try SyncLog.touch(db, .planAlternative, alternative.id)
        return alternative
    }

    @discardableResult
    public func updatePlanAlternative(id: EntityID, _ draft: PlanDraft, place: Candidate?, endPlace: Candidate?) throws -> PlanAlternative {
        try syncWrite { db in
            guard var alternative = try PlanAlternative.fetchOne(db, key: id.description), alternative.deletedAt == nil else { throw PlanError.notFound(.alternative) }
            var draft = draft
            draft.ledgerId = alternative.ledgerId
            alternative.draft = try Self.validated(db, try Self.resolvedPlaces(db, draft, place: place, endPlace: endPlace))
            try Self.save(db, &alternative, actorId: actorId)
            return alternative
        }
    }

    public func deletePlanAlternative(id: EntityID) throws {
        try syncWrite { db in
            guard var alternative = try PlanAlternative.fetchOne(db, key: id.description), alternative.deletedAt == nil else { throw PlanError.notFound(.alternative) }
            alternative.deletedAt = Date()
            try Self.save(db, &alternative, actorId: actorId)
        }
    }

    public func swapPlanAlternative(id: EntityID, reason: PlanSwapReason?) throws {
        try syncWrite { db in try Self.swapAlternative(db, id: id, reason: reason, actorId: actorId) }
    }

    static func swapAlternative(_ db: Database, id: EntityID, reason: PlanSwapReason?, actorId: EntityID) throws {
        guard var alternative = try PlanAlternative.fetchOne(db, key: id.description), alternative.deletedAt == nil,
              var plan = try Plan.fetchOne(db, key: alternative.planId.description), plan.deletedAt == nil else { throw PlanError.notFound(.alternative) }
        let incoming = alternative.draft
        let demoting = alternative.swappedAt == nil
        alternative.draft = plan.draft
        alternative.swappedAt = demoting ? Date() : nil
        alternative.swapReason = demoting ? reason : nil
        plan.draft = incoming
        plan.updatedAt = Date()
        plan.updatedBy = actorId
        plan.version += 1
        try plan.update(db)
        try SyncLog.touch(db, .plan, plan.id)
        try save(db, &alternative, actorId: actorId)
    }

    public static func fetchPlanAlternatives(_ db: Database, ledgerId: EntityID) throws -> [PlanAlternative] {
        try PlanAlternative.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil)
            .order(Column("planId"), Column("sortIndex"), Column("createdAt"))
            .fetchAll(db)
    }

    static func moveAlternatives(_ db: Database, planId: EntityID, from old: String?, to new: String?, actorId: EntityID) throws {
        guard let old, let new, old != new, let days = dayDistance(from: old, to: new) else { return }
        for var alternative in try liveAlternatives(db, planId: planId) {
            alternative.startDate = alternative.startDate.flatMap { shifted($0, by: days) } ?? alternative.startDate
            alternative.endDate = alternative.endDate.flatMap { shifted($0, by: days) } ?? alternative.endDate
            try save(db, &alternative, actorId: actorId)
        }
    }

    private static let dayFormat: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    private static func dayDistance(from old: String, to new: String) -> Int? {
        guard let start = dayFormat.date(from: old), let end = dayFormat.date(from: new) else { return nil }
        return Int((end.timeIntervalSince(start) / 86_400).rounded())
    }

    private static func shifted(_ day: String, by days: Int) -> String? {
        dayFormat.date(from: day).map { dayFormat.string(from: $0.addingTimeInterval(Double(days) * 86_400)) }
    }

    static func retireAlternatives(_ db: Database, planId: EntityID, at date: Date, actorId: EntityID) throws {
        for var alternative in try liveAlternatives(db, planId: planId) {
            alternative.deletedAt = date
            try save(db, &alternative, actorId: actorId)
        }
    }

    static func reviveAlternatives(_ db: Database, planId: EntityID, deletedAt: Date?, actorId: EntityID) throws {
        guard let deletedAt else { return }
        let retired = try PlanAlternative.filter(Column("planId") == planId.description && Column("deletedAt") == deletedAt).fetchAll(db)
        for var alternative in retired {
            alternative.deletedAt = nil
            try save(db, &alternative, actorId: actorId)
        }
    }

    private static func liveAlternatives(_ db: Database, planId: EntityID) throws -> [PlanAlternative] {
        try PlanAlternative.filter(Column("planId") == planId.description && Column("deletedAt") == nil).fetchAll(db)
    }

    private static func resolvedPlaces(_ db: Database, _ draft: PlanDraft, place: Candidate?, endPlace: Candidate?) throws -> PlanDraft {
        var draft = draft
        if let place { draft.placeId = try upsertPlace(db, ledgerId: draft.ledgerId, candidate: place).id }
        if let endPlace { draft.endPlaceId = try upsertPlace(db, ledgerId: draft.ledgerId, candidate: endPlace).id }
        return draft
    }

    private static func save(_ db: Database, _ alternative: inout PlanAlternative, actorId: EntityID) throws {
        alternative.updatedAt = Date()
        alternative.updatedBy = actorId
        alternative.version += 1
        try alternative.update(db)
        try SyncLog.touch(db, .planAlternative, alternative.id)
    }
}
