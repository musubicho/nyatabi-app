#if DEBUG
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
import Synchronization

struct PromoCast: Sendable {
    var trip: Ledger
    var me: Participant
    var alex: Participant
    var sam: Participant
    var home: Ledger
    var homeMe: Participant
    var homeSam: Participant
}

enum PromoSeed {
    static var tripName: String { PromoContent.current.tripName }
    static var homeName: String { PromoContent.current.homeName }
    static let myName = "Innei"
    static let alexActor = EntityID(rawValue: 1_001)
    static let samActor = EntityID(rawValue: 1_002)

    enum Failure: Error {
        case clock, cast
    }

    static let failure = Mutex<String?>(nil)

    static func prepare(_ store: LedgerStore, for scene: PromoScene) {
        do {
            guard try cast(store) == nil else { return }
            try store.setBillingAccess(proExpiresAt: .distantFuture)
            try seedHome(store)
            try seedTrip(store, stage: scene.stage)
            try store.setProfileAvatar("tabibito")
            guard let cast = try cast(store) else { throw Failure.cast }
            try scene.setup(store, cast)
        } catch {
            print("promo seed failed: \(error)")
            failure.withLock { $0 = "the seed failed: \(error)" }
        }
    }

    static func cast(_ store: LedgerStore) throws -> PromoCast? {
        try store.writer.read { db in
            func ledger(_ name: String) throws -> Ledger? {
                try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne(db)
            }
            func people(_ ledger: Ledger) throws -> [String: Participant] {
                let rows = try Participant.filter(Column("ledgerId") == ledger.id.description && Column("deletedAt") == nil).fetchAll(db)
                return Dictionary(rows.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
            }
            guard let trip = try ledger(tripName), let home = try ledger(homeName) else { return nil }
            let travelers = try people(trip)
            let housemates = try people(home)
            guard let me = travelers[myName], let alex = travelers["Alex"], let sam = travelers["Sam"],
                  let homeMe = housemates[myName], let homeSam = housemates["Sam"] else { return nil }
            return PromoCast(trip: trip, me: me, alex: alex, sam: sam, home: home, homeMe: homeMe, homeSam: homeSam)
        }
    }

    static func addCompanion(_ store: LedgerStore, ledgerId: EntityID, name: String, avatar: String, actor: EntityID) throws -> Participant {
        let person = try store.addParticipant(ledgerId: ledgerId, name: name)
        try store.writer.write { db in
            try db.execute(sql: "UPDATE participant SET avatar = ?, updatedAt = ?, version = version + 1 WHERE id = ?",
                           arguments: [avatar, Date(), person.id.description])
            try SyncLog.touch(db, .participant, person.id)
        }
        try addMember(store, ledgerId: ledgerId, participantId: person.id, actor: actor)
        return person
    }

    static func addMember(_ store: LedgerStore, ledgerId: EntityID, participantId: EntityID, actor: EntityID) throws {
        try store.writer.write { db in
            let now = Date()
            try db.execute(sql: """
                INSERT INTO member (id, ledgerId, participantId, actorId, role, createdAt, updatedAt, version, createdBy, updatedBy)
                VALUES (?, ?, ?, ?, 'editor', ?, ?, 1, ?, ?)
                """, arguments: [EntityID().description, ledgerId.description, participantId.description, actor.description, now, now,
                                 actor.description, actor.description])
        }
    }

    static func share(_ store: LedgerStore, ledgerId: EntityID) throws {
        try store.writer.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO syncLedger (ledgerId, cursor, state, sharedAt, shared, role) VALUES (?, 0, 'active', ?, 1, 'owner')",
                           arguments: [ledgerId.description, Date()])
        }
    }

    static let syncedAmount: Int64 = 6_400
    private static let kansaiSyncedBill = "Groceries"

    static var syncedBill: (merchant: String, amount: Int64) {
        (PromoWorld.current == .bangkok ? bangkokSyncedBill : kansaiSyncedBill, syncedAmount)
    }

    struct Bill {
        var merchant: String
        var category: String
        var amount: Int64
        var samPaid = false
        var shared = true
    }

    private static var bills: [Bill] { PromoWorld.current == .bangkok ? bangkokBills : kansaiBills }

    private static let kansaiBills: [Bill] = [
        Bill(merchant: "Green Basket Market", category: "groceries", amount: 14_260),
        Bill(merchant: "Bolt Fiber", category: "utilities", amount: 6_500, samPaid: true),
        Bill(merchant: "Corner Cafe", category: "drinks", amount: 480, shared: false),
        Bill(merchant: "City Water", category: "utilities", amount: 4_820),
        Bill(merchant: "Thai takeout", category: "takeout", amount: 3_840, samPaid: true),
        Bill(merchant: kansaiSyncedBill, category: "groceries", amount: syncedAmount, samPaid: true),
        Bill(merchant: "Hearth & Home", category: "household", amount: 5_420),
        Bill(merchant: "Pizza night", category: "takeout", amount: 3_260),
        Bill(merchant: "Northwind Gas", category: "utilities", amount: 4_100, samPaid: true),
        Bill(merchant: "Farmers market", category: "groceries", amount: 2_740),
        Bill(merchant: "Reelbox", category: "subscriptions", amount: 1_598, samPaid: true),
        Bill(merchant: "Ramen night", category: "food", amount: 4_620),
        Bill(merchant: "Green Basket Market", category: "groceries", amount: 15_120, samPaid: true),
        Bill(merchant: "Laundromat", category: "household", amount: 1_200),
        Bill(merchant: "Cleaning service", category: "household", amount: 12_000, samPaid: true),
        Bill(merchant: "Brunch", category: "food", amount: 5_860),
        Bill(merchant: "Bike tune-up", category: "other", amount: 4_500, shared: false),
        Bill(merchant: "Green Basket Market", category: "groceries", amount: 8_820),
        Bill(merchant: "Movie night", category: "entertainment", amount: 3_100, samPaid: true),
        Bill(merchant: "Bulk Barn", category: "household", amount: 19_762, samPaid: true),
    ]

    private static func seedHome(_ store: LedgerStore, now: Date = Date()) throws {
        let (home, me) = try store.createLedger(name: homeName, type: "notebook", currency: PromoContent.current.homeCurrency, myName: myName)
        let sam = try addCompanion(store, ledgerId: home.id, name: "Sam", avatar: "neko", actor: samActor)
        try share(store, ledgerId: home.id)
        let calendar = Calendar.current
        guard let monthStart = calendar.dateInterval(of: .month, for: now)?.start else { throw Failure.clock }
        let elapsed = calendar.component(.day, from: now)
        let hours = [9, 19, 8, 12, 20, 18, 11, 21, 10, 9, 22, 20, 17, 15, 10, 11, 16, 18, 21, 13]
        for (index, bill) in bills.enumerated() {
            let day = (index * max(0, elapsed - 2)) / max(1, bills.count - 1)
            guard let planned = calendar.date(byAdding: DateComponents(day: day, hour: hours[index % hours.count]), to: monthStart) else { throw Failure.clock }
            let date = max(monthStart, min(planned, now.addingTimeInterval(-60 * Double(bills.count - index))))
            let payer = bill.samPaid ? sam : me
            let consumers = bill.shared ? [me, sam] : [payer]
            try store.createExpense(ExpenseDraft(
                ledgerId: home.id, merchant: bill.merchant, category: bill.category, occurredAt: date, timeZone: TimeZone.current.identifier,
                currency: PromoContent.current.homeCurrency, lines: [LineDraft(name: bill.merchant, amountMinor: bill.amount, consumers: consumers.map { ConsumerDraft($0.id) })],
                payments: [PaymentDraft(payer.id, amountMinor: bill.amount)]
            ))
        }
    }
}
#endif
