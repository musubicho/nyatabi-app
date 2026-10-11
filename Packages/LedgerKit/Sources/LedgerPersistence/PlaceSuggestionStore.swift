import Foundation
import GRDB
import LedgerDomain

public struct PlaceSuggestion: Hashable, Sendable {
    public var place: Place
    public var category: String?
    public var planKind: PlanKind?
    public var day: String?
}

extension LedgerStore {
    public static func fetchTripPlaceSuggestions(_ db: Database, ledgerId: EntityID, timeZone: TimeZone) throws -> [PlaceSuggestion] {
        struct Use { var day: String?; var category: String?; var planKind: PlanKind? }
        var uses: [EntityID: Use] = [:]
        func note(_ placeId: EntityID?, _ use: Use) {
            guard let placeId else { return }
            if let existing = uses[placeId], let day = existing.day, use.day.map({ day <= $0 }) ?? true { return }
            uses[placeId] = use
        }
        let expenses = try Row.fetchAll(db, sql: """
            SELECT placeId, category, occurredAt FROM expense WHERE ledgerId = ? AND deletedAt IS NULL AND placeId IS NOT NULL
            """, arguments: [ledgerId.description])
        for row in expenses {
            let occurredAt: Date = row["occurredAt"]
            note(row["placeId"], Use(day: LocalClock.string(occurredAt, in: timeZone), category: row["category"]))
        }
        for plan in try fetchPlans(db, ledgerId: ledgerId) where plan.deletedAt == nil && plan.canceledAt == nil {
            note(plan.placeId, Use(day: plan.startDate, planKind: plan.kind))
            note(plan.endPlaceId, Use(day: plan.endDate ?? plan.startDate, planKind: plan.kind))
        }
        let places = try Place.filter(keys: uses.keys.map(\.description)).fetchAll(db)
        return places.compactMap { place in
            uses[place.id].map { PlaceSuggestion(place: place, category: $0.category, planKind: $0.planKind, day: $0.day) }
        }
        .sorted { ($0.day ?? "~", $0.place.name) < ($1.day ?? "~", $1.place.name) }
    }

    public static func fetchRecentPlaces(_ db: Database, excluding ledgerIds: Set<EntityID>, limit: Int) throws -> [Place] {
        let excluded = ledgerIds.map(\.description)
        let places = try Place.fetchAll(db, sql: """
            SELECT p.* FROM place p JOIN ledger l ON l.id = p.ledgerId
            WHERE l.deletedAt IS NULL AND p.ledgerId NOT IN (\(databaseQuestionMarks(count: excluded.count)))
            ORDER BY p.updatedAt DESC LIMIT ?
            """, arguments: StatementArguments(excluded) + [limit * 4])
        var seen = Set<String>()
        return Array(places.filter { place in
            seen.insert("\(place.name.lowercased())|\((place.latitude * 10_000).rounded())|\((place.longitude * 10_000).rounded())").inserted
        }.prefix(limit))
    }
}
