import LedgerDomain
import XCTest
@testable import Nyatabi

final class WidgetResolverTests: XCTestCase {
    private let tokyo = "Asia/Tokyo"
    private let kyoto = EntityID(rawValue: 1)
    private let hokkaido = EntityID(rawValue: 2)
    private let osaka = EntityID(rawValue: 3)
    private let daily = EntityID(rawValue: 4)

    private func at(_ day: String, _ time: String) throws -> Date {
        try XCTUnwrap(LocalClock.instant(day, time, tokyo))
    }

    private func plan(_ id: Int64, _ day: String, _ time: String, _ title: String) throws -> WidgetPlan {
        WidgetPlan(id: EntityID(rawValue: id), kind: .train, title: title, start: try at(day, time), localDate: day, localTime: time)
    }

    private func snapshot(pro: Bool = true, expiresAt: Date? = nil) throws -> WidgetSnapshot {
        let kyotoLedger = WidgetLedger(id: kyoto, name: "Kyoto", isTrip: true, startsOn: "2026-10-12", endsOn: "2026-10-18",
                                       timeZone: tokyo, currency: "JPY", locked: false, day: "2026-10-14",
                                       todayTotal: 12_480, todayCount: 4, month: "2026-10", total: 60_000,
                                       latest: .init(title: "Lunch", amount: Money(minor: 1_800, currency: "JPY")),
                                       plans: [try plan(10, "2026-10-14", "14:20", "Shinkansen"), try plan(11, "2026-10-15", "09:00", "Temple")])
        let hokkaidoLedger = WidgetLedger(id: hokkaido, name: "Hokkaido", isTrip: true, startsOn: "2026-10-19", endsOn: "2026-10-24",
                                          timeZone: tokyo, currency: "CNY", locked: false, day: "2026-10-14", month: "2026-10", total: 18_600,
                                          plans: [try plan(20, "2026-10-19", "08:40", "Flight")])
        let osakaLedger = WidgetLedger(id: osaka, name: "Osaka", isTrip: true, startsOn: "2026-10-01", endsOn: "2026-10-05",
                                       timeZone: tokyo, currency: "CNY", locked: false, day: "2026-10-14", month: "2026-10", total: 9_860,
                                       balance: .init(net: Money(minor: -32_000, currency: "CNY"), counterpart: "Kobayashi", others: 1))
        let dailyLedger = WidgetLedger(id: daily, name: "Daily", isTrip: false, timeZone: tokyo, currency: "CNY", locked: false,
                                       day: "2026-10-14", month: "2026-10", monthTotal: 832_000)
        return WidgetSnapshot(pro: .init(active: pro, expiresAt: expiresAt), autoOrder: [kyoto, hokkaido, osaka, daily],
                              ledgers: [kyotoLedger, hokkaidoLedger, osakaLedger, dailyLedger])
    }

    private func face(_ snapshot: WidgetSnapshot, ledger: EntityID? = nil, content: WidgetContent = .auto,
                      pick: EntityID? = nil, at date: Date) -> WidgetFace {
        WidgetResolver.face(snapshot, config: .init(ledger: ledger, content: content), autoPick: pick, date: date, showsAmounts: true)
    }

    func testAutoFollowsFirstLedgerAndOffersSwitcherAcrossActiveTrips() throws {
        let face = face(try snapshot(), at: try at("2026-10-14", "12:00"))
        XCTAssertEqual(face.ledgerId, kyoto)
        XCTAssertEqual(face.switcher, .init(index: 1, count: 2))
        XCTAssertEqual(face.header, .day(3, of: 7))
    }

    func testSwitchingCyclesTripsAndPinnedLedgerHidesSwitcher() throws {
        let snapshot = try snapshot()
        let noon = try at("2026-10-14", "12:00")
        XCTAssertEqual(WidgetResolver.nextPick(snapshot, current: kyoto, date: noon), hokkaido)
        XCTAssertEqual(WidgetResolver.nextPick(snapshot, current: hokkaido, date: noon), kyoto)
        XCTAssertEqual(face(snapshot, pick: hokkaido, at: noon).switcher, .init(index: 2, count: 2))
        XCTAssertEqual(face(snapshot, pick: osaka, at: noon).ledgerId, kyoto)
        let pinned = face(snapshot, ledger: hokkaido, at: noon)
        XCTAssertEqual(pinned.ledgerId, hokkaido)
        XCTAssertNil(pinned.switcher)
        XCTAssertEqual(face(snapshot, ledger: EntityID(rawValue: 99), at: noon).ledgerId, kyoto)
    }

    func testAutoContentShowsJourneyWhileTodayHasPlansThenSpend() throws {
        let snapshot = try snapshot()
        let morning = face(snapshot, at: try at("2026-10-14", "12:00"))
        XCTAssertEqual(morning.primary, .plan(try plan(10, "2026-10-14", "14:20", "Shinkansen")))
        XCTAssertEqual(morning.secondary, .spend(.today(count: 4), Money(minor: 12_480, currency: "JPY")))
        XCTAssertEqual(morning.link, WidgetLink(.plan, ledgerId: kyoto, planId: EntityID(rawValue: 10)))
        let evening = face(snapshot, at: try at("2026-10-14", "20:00"))
        XCTAssertEqual(evening.primary, .spend(.today(count: 4), Money(minor: 12_480, currency: "JPY")))
        XCTAssertEqual(evening.secondary, .latest("Lunch", Money(minor: 1_800, currency: "JPY")))
        let journey = face(snapshot, content: .journey, at: try at("2026-10-14", "20:00"))
        XCTAssertEqual(journey.primary, .plan(try plan(11, "2026-10-15", "09:00", "Temple")))
    }

    func testSpendContentKeepsNextPlanAsSecondLine() throws {
        let face = face(try snapshot(), content: .spend, at: try at("2026-10-14", "12:00"))
        XCTAssertEqual(face.primary, .spend(.today(count: 4), Money(minor: 12_480, currency: "JPY")))
        XCTAssertEqual(face.secondary, .plan(try plan(10, "2026-10-14", "14:20", "Shinkansen")))
    }

    func testTodayTotalsResetAfterLocalMidnight() throws {
        let face = face(try snapshot(), content: .spend, at: try at("2026-10-15", "08:00"))
        XCTAssertEqual(face.header, .day(4, of: 7))
        XCTAssertEqual(face.primary, .spend(.today(count: 0), Money(minor: 0, currency: "JPY")))
        XCTAssertEqual(face.secondary, .plan(try plan(11, "2026-10-15", "09:00", "Temple")))
    }

    func testUpcomingFinishedAndDailyStates() throws {
        let snapshot = try snapshot()
        let noon = try at("2026-10-14", "12:00")
        let upcoming = face(snapshot, ledger: hokkaido, at: noon)
        XCTAssertEqual(upcoming.primary, .countdown(days: 5))
        XCTAssertEqual(upcoming.secondary, .plan(try plan(20, "2026-10-19", "08:40", "Flight")))
        XCTAssertEqual(face(snapshot, ledger: hokkaido, content: .spend, at: noon).primary, .spend(.recorded, Money(minor: 18_600, currency: "CNY")))
        let finished = face(snapshot, ledger: osaka, content: .journey, at: noon)
        XCTAssertEqual(finished.header, .ended)
        XCTAssertEqual(finished.primary, .balance(Money(minor: -32_000, currency: "CNY")))
        XCTAssertEqual(finished.secondary, .counterpart("Kobayashi", others: 1))
        XCTAssertEqual(finished.link, WidgetLink(.settle, ledgerId: osaka))
        let book = face(snapshot, ledger: daily, content: .journey, at: noon)
        XCTAssertEqual(book.header, .month("2026-10"))
        XCTAssertEqual(book.primary, .spend(.month, Money(minor: 832_000, currency: "CNY")))
        XCTAssertEqual(face(snapshot, ledger: daily, at: try at("2026-11-01", "09:00")).primary, .spend(.month, Money(minor: 0, currency: "CNY")))
    }

    func testProGateLockedLedgersAndEmptySnapshot() throws {
        let noon = try at("2026-10-14", "12:00")
        XCTAssertEqual(face(try snapshot(pro: false), at: noon).state, .locked)
        XCTAssertEqual(WidgetResolver.face(try snapshot(pro: false), config: .init(), autoPick: nil, date: noon,
                                           showsAmounts: true, requiresPro: false).state, .ledger)
        let expiring = try snapshot(expiresAt: try at("2026-10-14", "18:00"))
        XCTAssertEqual(face(expiring, at: noon).state, .ledger)
        XCTAssertEqual(face(expiring, at: try at("2026-10-14", "18:30")).state, .locked)
        var protected = try snapshot()
        protected.ledgers[0].locked = true
        let locked = face(protected, at: noon)
        XCTAssertEqual(locked.state, .protected)
        XCTAssertNil(locked.primary)
        XCTAssertEqual(face(WidgetSnapshot(pro: .init(active: true), autoOrder: [], ledgers: []), at: noon).state, .empty)
    }

    func testTimelineIncludesPlanStartsMidnightAndExpiry() throws {
        let noon = try at("2026-10-14", "12:00")
        let dates = WidgetResolver.entryDates(try snapshot(expiresAt: try at("2026-10-14", "18:00")), ledger: kyoto, from: noon)
        XCTAssertEqual(dates, [noon, try at("2026-10-14", "14:20"), try at("2026-10-14", "18:00"),
                               try at("2026-10-15", "00:00"), try at("2026-10-15", "09:00")])
    }

    func testLinksRoundTripAndRejectForeignOrAmbiguousURLs() throws {
        let links = [WidgetLink(.home), WidgetLink(.open, ledgerId: kyoto), WidgetLink(.plan, ledgerId: kyoto, planId: EntityID(rawValue: 10)),
                     WidgetLink(.scan), WidgetLink(.pro)]
        for link in links { XCTAssertEqual(WidgetLink(url: link.url), link) }
        for raw in ["nyatabi://join?token=x", "https://widget/open", "nyatabi://widget/unknown", "nyatabi://widget/open/extra",
                    "nyatabi://widget/open?ledger=abc", "nyatabi://widget/open?ledger=1&ledger=2"] {
            XCTAssertNil(WidgetLink(url: try XCTUnwrap(URL(string: raw))), raw)
        }
    }
}
