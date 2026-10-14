import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

final class WidgetSnapshotWriterTests: XCTestCase {
    func testSnapshotCarriesTodayBalancePlansAndHidesProtectedLedgers() throws {
        let me = EntityID()
        let store = try LedgerStore.inMemory(actorId: me)
        let now = Date()
        let today = LocalClock.string(now, in: .current)
        let tomorrow = try XCTUnwrap(LocalClock.adding(days: 1, to: today))
        let (trip, mine) = try store.createLedger(name: "Kyoto", currency: "JPY", startsOn: LocalClock.adding(days: -1, to: today),
                                                  endsOn: LocalClock.adding(days: 3, to: today), myName: "innei")
        let friend = try store.addParticipant(ledgerId: trip.id, name: "Kobayashi")
        _ = try store.createExpense(ExpenseDraft(ledgerId: trip.id, merchant: "Ramen", occurredAt: now, currency: "JPY",
                                                 lines: [LineDraft(name: "ramen", amountMinor: 2_000, consumers: [ConsumerDraft(mine.id), ConsumerDraft(friend.id)])],
                                                 payments: [PaymentDraft(friend.id, amountMinor: 2_000)]))
        _ = try store.createPlan(PlanDraft(ledgerId: trip.id, kind: .train, title: "Shinkansen", startDate: tomorrow, startTime: "09:00"))
        _ = try store.createPlan(PlanDraft(ledgerId: trip.id, kind: .sight, title: "Someday"))
        let (daily, myself) = try store.createLedger(name: "Daily", type: "daily", currency: "CNY", myName: "innei")
        _ = try store.createExpense(ExpenseDraft(ledgerId: daily.id, merchant: "Coffee", occurredAt: now, currency: "CNY",
                                                 lines: [LineDraft(name: "coffee", amountMinor: 3_000, consumers: [ConsumerDraft(myself.id)])],
                                                 payments: [PaymentDraft(myself.id, amountMinor: 3_000)]))

        let snapshot = try store.writer.read { db in
            try WidgetSnapshotWriter.build(db, actorId: me, pro: .init(active: true), protected: [daily.id], now: now)
        }

        XCTAssertEqual(snapshot.autoOrder.first, trip.id)
        let kyoto = try XCTUnwrap(snapshot.ledger(trip.id))
        XCTAssertTrue(kyoto.isTrip)
        XCTAssertEqual(kyoto.todayCount, 1)
        XCTAssertEqual(kyoto.todayTotal, 2_000)
        XCTAssertEqual(kyoto.currency, "JPY")
        XCTAssertEqual(kyoto.latest?.title, "Ramen")
        XCTAssertEqual(kyoto.balance, .init(net: Money(minor: -1_000, currency: "JPY"), counterpart: "Kobayashi", others: 0))
        XCTAssertEqual(kyoto.plans.map(\.title), ["Shinkansen"])
        XCTAssertEqual(kyoto.plans.first?.localDate, tomorrow)
        XCTAssertEqual(kyoto.plans.first?.localTime, "09:00")
        let locked = try XCTUnwrap(snapshot.ledger(daily.id))
        XCTAssertTrue(locked.locked)
        XCTAssertEqual(locked.monthTotal, 0)
        XCTAssertNil(locked.latest)
    }
}
