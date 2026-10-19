import LedgerDomain
import XCTest
@testable import Nyatabi

final class TripActivitySourceTests: XCTestCase {
    private let tokyo = "Asia/Tokyo"
    private let kyoto = EntityID(rawValue: 1)
    private let osaka = EntityID(rawValue: 2)
    private let station = EntityID(rawValue: 50)
    private let hotel = EntityID(rawValue: 51)

    private func at(_ day: String, _ time: String) throws -> Date {
        try XCTUnwrap(LocalClock.instant(day, time, tokyo))
    }

    private func ledger(_ id: EntityID, startsOn: String = "2026-10-12", endsOn: String = "2026-10-18", locked: Bool = false) -> WidgetLedger {
        WidgetLedger(id: id, name: "Trip \(id)", isTrip: true, startsOn: startsOn, endsOn: endsOn, timeZone: tokyo, currency: "JPY",
                     locked: locked, day: "2026-10-14", todayTotal: 12_480, todayCount: 6, month: "2026-10")
    }

    private func plan(_ id: Int64, _ kind: PlanKind, _ date: String?, _ time: String?, endDate: String? = nil, endTime: String? = nil,
                      endZone: String? = nil, place: EntityID? = nil, endPlace: EntityID? = nil, canceled: Bool = false) -> Plan {
        let draft = PlanDraft(ledgerId: kyoto, kind: kind, title: "plan \(id)", placeId: place, endPlaceId: endPlace, startDate: date, startTime: time,
                              endDate: endDate, endTime: endTime, timeZone: tokyo, endTimeZone: endZone)
        return Plan(id: EntityID(rawValue: id), draft: draft, canceledAt: canceled ? Date(timeIntervalSince1970: 0) : nil,
                    createdAt: Date(timeIntervalSince1970: TimeInterval(id)), updatedAt: Date(timeIntervalSince1970: 0),
                    version: 1, createdBy: kyoto, updatedBy: kyoto)
    }

    private func place(_ id: EntityID, _ latitude: Double, _ longitude: Double) -> Place {
        Place(id: id, ledgerId: kyoto, name: "place \(id)", latitude: latitude, longitude: longitude, provider: "test",
              createdAt: Date(timeIntervalSince1970: 0), updatedAt: Date(timeIntervalSince1970: 0))
    }

    func testCandidatesAreUnlockedTripsInProgressOrEndedYesterdayInHomeOrder() throws {
        let now = try at("2026-10-14", "09:00")
        let snapshot = WidgetSnapshot(pro: .init(active: false), autoOrder: [osaka, kyoto, hotel, station],
                                      ledgers: [ledger(kyoto), ledger(osaka, startsOn: "2026-10-20", endsOn: "2026-10-22"),
                                                ledger(hotel, startsOn: "2026-10-10", endsOn: "2026-10-13"),
                                                ledger(station, locked: true)])
        XCTAssertEqual(TripActivitySource.candidates(in: snapshot, now: now).map(\.id), [kyoto, hotel])
    }

    func testATripDayWithoutTimedPlansGivesNoInput() throws {
        let input = TripActivitySource.input(ledger: ledger(kyoto), plans: [plan(1, .sight, "2026-10-14", nil)], places: [],
                                             now: try at("2026-10-14", "09:00"))
        XCTAssertNil(input)
    }

    func testAfterMidnightYesterdaysLateRideIsCarried() throws {
        let flight = plan(1, .flight, "2026-10-13", "23:00", endDate: "2026-10-14", endTime: "01:30")
        let input = try XCTUnwrap(TripActivitySource.input(ledger: ledger(kyoto), plans: [flight, plan(2, .meal, "2026-10-14", "12:00")],
                                                          places: [], now: try at("2026-10-14", "00:30")))
        XCTAssertEqual(input.carry.map(\.id), [EntityID(rawValue: 1)])
        XCTAssertEqual(input.stops.map(\.id), [EntityID(rawValue: 2)])
        XCTAssertEqual(input.day, 3)
    }

    func testTheDayAfterTheTripKeepsOnlyALiveCarry() throws {
        let last = ledger(kyoto, startsOn: "2026-10-12", endsOn: "2026-10-13")
        let flight = plan(1, .flight, "2026-10-13", "23:00", endDate: "2026-10-14", endTime: "01:30")
        let carried = try XCTUnwrap(TripActivitySource.input(ledger: last, plans: [flight], places: [], now: try at("2026-10-14", "00:30")))
        XCTAssertEqual(carried.carry.map(\.id), [EntityID(rawValue: 1)])
        XCTAssertEqual(carried.stops, [])
        XCTAssertNil(TripActivitySource.input(ledger: last, plans: [flight], places: [], now: try at("2026-10-14", "03:00")))
    }

    func testStopsAreTodaysTimedPlansWithRealEndTimes() throws {
        let plans = [plan(1, .train, "2026-10-14", "11:30", endTime: "13:45", place: station, endPlace: hotel),
                     plan(2, .flight, "2026-10-14", "20:00", endDate: "2026-10-15", endTime: "01:30", endZone: "Asia/Shanghai"),
                     plan(3, .sight, "2026-10-14", nil), plan(4, .meal, "2026-10-15", "12:00"),
                     plan(5, .meal, "2026-10-14", "18:00", canceled: true)]
        let stops = TripActivitySource.stops(plans, places: [place(station, 34.98, 135.75), place(hotel, 35.68, 139.76)],
                                             now: try at("2026-10-14", "09:00"), zone: tokyo)
        XCTAssertEqual(stops.map(\.id), [EntityID(rawValue: 1), EntityID(rawValue: 2)])
        XCTAssertEqual(stops[0].end, try at("2026-10-14", "13:45"))
        XCTAssertEqual(stops[0].origin, TripPoint(latitude: 34.98, longitude: 135.75))
        XCTAssertEqual(stops[0].destination, TripPoint(latitude: 35.68, longitude: 139.76))
        XCTAssertEqual(stops[1].end, LocalClock.instant("2026-10-15", "01:30", "Asia/Shanghai"))
    }

    func testANonTransportStopsDestinationIsItsOwnPlace() throws {
        let stops = TripActivitySource.stops([plan(1, .sight, "2026-10-14", "17:00", place: station)], places: [place(station, 35.71, 139.79)],
                                             now: try at("2026-10-14", "09:00"), zone: tokyo)
        XCTAssertEqual(stops.first?.destination, TripPoint(latitude: 35.71, longitude: 139.79))
    }

    func testTonightsLodgingCoversEveryNightOfTheStay() throws {
        let stay = plan(9, .lodging, "2026-10-13", "15:00", endDate: "2026-10-16", endTime: "10:00", place: hotel)
        let places = [place(hotel, 35.0, 135.7)]
        XCTAssertEqual(TripActivitySource.lodging([stay], places: places, today: "2026-10-14"), TripPoint(latitude: 35.0, longitude: 135.7))
        XCTAssertNil(TripActivitySource.lodging([stay], places: places, today: "2026-10-16"))
    }

    func testSpendFollowsTheSettings() {
        let money = Money(minor: 12_480, currency: "JPY")
        XCTAssertEqual(TripActivitySource.spend(money, count: 6, showsSpend: true, showsAmounts: true), .shown(money, count: 6))
        XCTAssertEqual(TripActivitySource.spend(money, count: 6, showsSpend: true, showsAmounts: false), .masked(currency: "JPY", count: 6))
        XCTAssertEqual(TripActivitySource.spend(money, count: 6, showsSpend: false, showsAmounts: true), .hidden)
    }

    func testContentStateCarriesTheMomentDayAndSpend() throws {
        let train = TripStop(id: EntityID(rawValue: 2), kind: .train, title: "Nozomi", start: try at("2026-10-14", "11:30"), end: try at("2026-10-14", "13:45"))
        let progress = TripActivityProgress(startedAt: train.start, arrival: try at("2026-10-14", "13:45"))
        let moment = TripActivityMoment(phase: .onBoard, plan: train, progress: progress, staleDate: progress.arrival)
        let state = TripActivitySource.state(moment, day: 3, dayCount: 5, spend: .hidden)
        XCTAssertEqual(state, TripActivityAttributes.ContentState(
            phase: .onBoard, plan: .init(id: train.id, kind: .train, title: "Nozomi", start: train.start, end: train.end),
            later: nil, progress: progress, spend: .hidden, day: 3, dayCount: 5))
    }

    func testSpendTapsOpenTheLedgerStats() throws {
        let link = WidgetLink(url: try XCTUnwrap(URL(string: "\(WidgetLink.scheme)://widget/stats?ledger=1")))
        XCTAssertEqual(link?.action.rawValue, "stats")
        XCTAssertEqual(link?.ledgerId, kyoto)
    }
}
