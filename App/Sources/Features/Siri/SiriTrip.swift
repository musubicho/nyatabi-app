import CoreLocation
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

struct SiriTrip: Sendable {
    enum Lookup: Sendable {
        case trip(SiriTrip)
        case locked(Ledger)
        case none
    }

    var ledger: Ledger
    var plans: [Plan]
    var places: [EntityID: Place]
    var spentToday = Money(minor: 0, currency: "")
    var expensesToday = 0
    var itemsToday: [(merchant: String, amount: Money)] = []

    var zone: TimeZone { HomePicker.zone(of: ledger) }

    func agenda(now: Date = Date()) -> TripAgenda { TripAgenda(plans: plans, now: now, timeZone: zone) }

    func place(of plan: Plan) -> Place? { plan.placeId.flatMap { places[$0] } }

    static func current(now: Date = Date()) throws -> Lookup {
        let actorId = AppServices.actorId
        let lastOpened = UserDefaults.standard.string(forKey: "lastOpenedLedger").flatMap(EntityID.init)
        let locked = LedgerLockPreferences.ids
        return try AppServices.store.writer.read { db in
            let rows = try HomeRow.fetchAll(db, actorId: actorId, now: now).filter { $0.ledger.archivedAt == nil && $0.ledger.deletedAt == nil }
            let activity = Dictionary(uniqueKeysWithValues: rows.compactMap { row in row.lastActivity.map { (row.id, $0) } })
            guard let ledger = HomePicker.target(nil, ledgers: rows.map(\.ledger), writable: Set(rows.filter { !$0.isReadOnly }.map(\.id)),
                                                 open: Set(rows.filter(\.open).map(\.id)), lastOpened: lastOpened, activity: activity, now: now),
                  let row = rows.first(where: { $0.id == ledger.id }) else { return .none }
            guard !locked.contains(ledger.id.description) else { return .locked(ledger) }
            let placeIds = row.plans.compactMap(\.placeId).map(\.description)
            let places = Dictionary(try Place.filter(keys: placeIds).fetchAll(db).map { ($0.id, $0) }) { first, _ in first }
            return .trip(SiriTrip(ledger: ledger, plans: row.plans, places: places, spentToday: row.today, expensesToday: row.todayCount,
                                  itemsToday: row.todayItems.map { ($0.merchant, $0.amount) }))
        }
    }

    static func distance(to place: Place) -> Measurement<UnitLength>? { distance(latitude: place.latitude, longitude: place.longitude) }

    static func distance(latitude: Double, longitude: Double) -> Measurement<UnitLength>? {
        guard let here = CLLocationManager().location else { return nil }
        return Measurement(value: here.distance(from: CLLocation(latitude: latitude, longitude: longitude)), unit: .meters)
    }
}
