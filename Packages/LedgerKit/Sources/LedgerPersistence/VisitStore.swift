import Foundation
import GRDB
import LedgerDomain

extension LedgerStore {
    @discardableResult
    public func recordVisit(_ draft: VisitDraft) throws -> Visit? {
        try syncWrite { db in
            try Self.requireOpenLedgerForNewEntry(db, ledgerId: draft.ledgerId)
            let seen = try Visit.filter(Column("ledgerId") == draft.ledgerId.description && Column("createdBy") == actorId.description
                                        && Column("countryCode") == draft.countryCode && Column("region") == draft.region
                                        && Column("city") == draft.city && Column("deletedAt") == nil).fetchCount(db)
            guard seen == 0 else { return nil }
            var cityLevel = draft
            cityLevel.latitude = (draft.latitude * 100).rounded() / 100
            cityLevel.longitude = (draft.longitude * 100).rounded() / 100
            let visit = Visit(id: EntityID(), draft: cityLevel, createdAt: Date(), version: 1, createdBy: actorId)
            try visit.insert(db)
            try SyncLog.touch(db, .visit, visit.id)
            return visit
        }
    }

    public func myVisits() throws -> [Visit] {
        try writer.read { try Visit.filter(Column("createdBy") == actorId.description && Column("deletedAt") == nil).order(Column("arrivedAt")).fetchAll($0) }
    }

    public static func fetchVisits(_ db: Database, ledgerId: EntityID) throws -> [Visit] {
        try Visit.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("arrivedAt")).fetchAll(db)
    }
}
