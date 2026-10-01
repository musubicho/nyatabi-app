import Foundation
import LedgerDomain
import Testing

private func ledger(_ name: String, _ start: String?, _ end: String?, zone: String? = "Asia/Tokyo", archived: Bool = false,
                    created: Date = .distantPast) -> Ledger {
    Ledger(id: EntityID(), name: name, type: "trip", defaultCurrency: "JPY", settlementCurrency: "JPY", createdAt: created, updatedAt: .distantPast,
           archivedAt: archived ? .distantPast : nil, startsOn: start, endsOn: end, timeZone: zone, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private func plan(_ kind: PlanKind, _ title: String, date: String? = nil, time: String? = nil, end: String? = nil,
                  placeId: EntityID? = nil, confirmation: String? = nil, canceled: Bool = false) -> Plan {
    Plan(id: EntityID(), draft: PlanDraft(ledgerId: EntityID(), kind: kind, title: title, placeId: placeId, startDate: date, startTime: time,
                                          endDate: end, confirmation: confirmation),
         canceledAt: canceled ? .distantPast : nil, createdAt: .distantPast, updatedAt: .distantPast, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!
private func at(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }

@Test func tripStageFollowsTheTripTimeZone() {
    let okinawa = ledger("冲绳", "2027-01-08", "2027-01-12")
    #expect(TripStage(ledger: okinawa, now: at("2026-09-30T03:00:00Z")) == .upcoming(daysLeft: 100))
    #expect(TripStage(ledger: okinawa, now: at("2027-01-07T15:30:00Z")) == .inProgress(day: 1, count: 5))
    #expect(TripStage(ledger: okinawa, now: at("2027-01-13T01:00:00Z")) == .finished)
    #expect(TripStage(ledger: ledger("合租", nil, nil), now: at("2027-01-10T01:00:00Z")) == nil)
}

@Test func theBigCardIsTheTripInProgressElseTheSoonestUpcoming() {
    let kyoto = ledger("京都", "2026-09-01", "2026-09-05")
    let tokyoTrip = ledger("东京", "2027-04-01", "2027-04-05")
    let okinawa = ledger("冲绳", "2027-01-08", "2027-01-12")
    let home = ledger("合租", nil, nil)
    let now = at("2026-09-30T03:00:00Z")
    #expect(HomePicker.featured([kyoto, tokyoTrip, okinawa, home], now: now)?.name == "冲绳")
    let during = ledger("首尔", "2026-09-29", "2026-10-02")
    #expect(HomePicker.featured([okinawa, during], now: now)?.name == "首尔")
    #expect(HomePicker.featured([kyoto, home, ledger("冲绳", "2027-01-08", "2027-01-12", archived: true)], now: now)?.name == "合租")
    #expect(HomePicker.featured([kyoto, ledger("冲绳", "2027-01-08", "2027-01-12", archived: true)], now: now) == nil)
    #expect(HomePicker.otherTrips([kyoto, tokyoTrip, okinawa, home], featured: okinawa, now: now).map(\.name) == ["东京", "京都"])
}

@Test func planningProgressCountsIdeasUnbookedAndScheduledDays() {
    let plans = [
        plan(.lodging, "那霸住宿", date: "2027-01-08", end: "2027-01-10"),
        plan(.lodging, "Hyatt", date: "2027-01-10", end: "2027-01-12", placeId: EntityID()),
        plan(.flight, "浦东 → 那霸", date: "2027-01-08", time: "10:05"),
        plan(.flight, "那霸 → 浦东", date: "2027-01-12", time: "14:30", confirmation: "MU1234"),
        plan(.sight, "美ら海水族馆", date: "2027-01-10", time: "13:00"),
        plan(.meal, "きしもと食堂", date: "2027-01-10", time: "11:45"),
        plan(.sight, "浅草寺", date: "2027-01-09", time: "09:00", canceled: true),
        plan(.sight, "古宇利岛"),
        plan(.sight, "备濑", canceled: true),
    ]
    let progress = TripProgress(plans: plans, startsOn: "2027-01-08", endsOn: "2027-01-12")
    #expect(progress == TripProgress(ideas: 1, unbooked: 2, scheduledDays: 3, totalDays: 5))
}

@Test func nextPlanIsTheFirstTimedPlanStillAheadToday() {
    let plans = [
        plan(.sight, "备濑福木林道", date: "2027-01-10", time: "10:30"),
        plan(.meal, "きしもと食堂", date: "2027-01-10", time: "11:45"),
        plan(.sight, "美ら海水族馆", date: "2027-01-10", time: "13:00"),
        plan(.sight, "取消的", date: "2027-01-10", time: "11:00", canceled: true),
        plan(.sight, "明天的", date: "2027-01-11", time: "09:00"),
    ]
    #expect(TripProgress.nextPlan(plans, now: at("2027-01-10T02:00:00Z"), timeZone: tokyo)?.title == "きしもと食堂")
    #expect(TripProgress.nextPlan(plans, now: at("2027-01-10T05:00:00Z"), timeZone: tokyo) == nil)
}

@Test func onlyAConfidentSingleMatchIsAttachedToAnIdea() {
    let poi = Candidate(name: "美ら海水族館", latitude: 26.69, longitude: 127.88, providerId: "apple-1")
    let centroid = Candidate(name: "美ら海水族馆", latitude: 26.6, longitude: 127.9)
    #expect(PlaceMatching.confident([poi]) == poi)
    #expect(PlaceMatching.confident([centroid]) == nil)
    #expect(PlaceMatching.confident([poi, poi]) == nil)
}

@Test func theChipTargetIsTheExplicitPickElseAWritableFeaturedTrip() {
    let now = at("2026-09-30T03:00:00Z")
    let okinawa = ledger("冲绳", "2027-01-08", "2027-01-12")
    let kyoto = ledger("京都", "2026-09-01", "2026-09-05")
    let shared = ledger("共享", "2026-10-10", "2026-10-12")
    let all = [okinawa, kyoto, shared]
    let writable: Set<EntityID> = [okinawa.id, kyoto.id]
    #expect(HomePicker.target(nil, ledgers: all, writable: writable, now: now)?.name == "冲绳")
    #expect(HomePicker.target(.ledger(kyoto.id), ledgers: all, writable: writable, now: now)?.name == "京都")
    #expect(HomePicker.target(.newTrip, ledgers: all, writable: writable, now: now) == nil)
    #expect(HomePicker.target(nil, ledgers: [shared, kyoto], writable: writable, now: now) == nil)
    #expect(HomePicker.target(.ledger(shared.id), ledgers: all, writable: writable, now: now)?.name == "冲绳")
}

@Test func theBigCardGoesInProgressThenUpcomingThenReturnedThenALedger() {
    let now = at("2026-09-30T03:00:00Z")
    let during = ledger("首尔", "2026-09-29", "2026-10-02")
    let upcoming = ledger("冲绳", "2027-01-08", "2027-01-12")
    let back = ledger("京都", "2026-09-20", "2026-09-25")
    let home = ledger("合租", nil, nil)
    let open: Set<EntityID> = [back.id]
    #expect(HomePicker.featured([home, back, upcoming, during], open: open, now: now)?.name == "首尔")
    #expect(HomePicker.featured([home, back, upcoming], open: open, now: now)?.name == "冲绳")
    #expect(HomePicker.featured([home, back], open: open, now: now)?.name == "京都")
    #expect(HomePicker.featured([home, back], now: now)?.name == "合租")
}

@Test func aTripCountsAsReturnedForFourteenDaysInItsOwnTimeZoneWhileItIsOpen() {
    let trip = ledger("京都", "2026-09-10", "2026-09-16")
    let open: Set<EntityID> = [trip.id]
    #expect(HomePicker.isReturned(trip, open: open, now: at("2026-09-29T03:00:00Z")))
    #expect(!HomePicker.isReturned(trip, open: open, now: at("2026-10-01T03:00:00Z")))
    #expect(!HomePicker.isReturned(trip, open: [], now: at("2026-09-29T03:00:00Z")))
    #expect(!HomePicker.isReturned(trip, open: open, now: at("2026-09-16T03:00:00Z")))
    #expect(HomePicker.isReturned(trip, open: open, now: at("2026-09-30T14:30:00Z")))
    #expect(!HomePicker.isReturned(trip, open: open, now: at("2026-09-30T16:00:00Z")))
    let west = ledger("西雅图", "2026-09-10", "2026-09-16", zone: "America/Los_Angeles")
    #expect(HomePicker.isReturned(west, open: [west.id], now: at("2026-09-30T16:00:00Z")))
}

@Test func theLedgerCardIsTheLastOpenedElseTheMostRecentlyUsedElseTheNewest() {
    let now = at("2026-09-30T03:00:00Z")
    let rent = ledger("合租", nil, nil, created: at("2026-01-01T00:00:00Z"))
    let daily = ledger("日常", nil, nil, created: at("2026-02-01T00:00:00Z"))
    let family = ledger("家庭", nil, nil, created: at("2026-03-01T00:00:00Z"))
    let archived = ledger("旧账", nil, nil, archived: true)
    let past = ledger("京都", "2026-09-01", "2026-09-05")
    let all = [rent, daily, family, archived, past]
    let activity = [rent.id: at("2026-09-29T00:00:00Z"), daily.id: at("2026-09-01T00:00:00Z")]
    #expect(HomePicker.featured(all, lastOpened: daily.id, activity: activity, now: now)?.name == "日常")
    #expect(HomePicker.featured(all, lastOpened: past.id, activity: activity, now: now)?.name == "合租")
    #expect(HomePicker.featured(all, lastOpened: archived.id, activity: activity, now: now)?.name == "合租")
    #expect(HomePicker.featured(all, now: now)?.name == "家庭")
}

@Test func theChipListsLiveTripsReturnedTripsAndLedgersButNotSettledReadOnlyOrArchivedOnes() {
    let now = at("2026-09-30T03:00:00Z")
    let during = ledger("首尔", "2026-09-29", "2026-10-02")
    let upcoming = ledger("冲绳", "2027-01-08", "2027-01-12")
    let back = ledger("京都", "2026-09-20", "2026-09-25")
    let settled = ledger("大阪", "2026-09-20", "2026-09-25")
    let rent = ledger("合租", nil, nil)
    let daily = ledger("日常", nil, nil)
    let shared = ledger("共享", nil, nil)
    let archived = ledger("旧账", nil, nil, archived: true)
    let all = [daily, rent, shared, archived, settled, back, upcoming, during]
    let writable = Set(all.filter { $0.id != shared.id }.map(\.id))
    let activity = [rent.id: at("2026-09-29T00:00:00Z"), daily.id: at("2026-09-01T00:00:00Z")]
    let names = HomePicker.choosable(all, writable: writable, open: [back.id], activity: activity, now: now).map(\.name)
    #expect(names == ["首尔", "冲绳", "京都", "合租", "日常"])
}

@Test func anArchivedPickFallsBackToTheDefaultTarget() {
    let now = at("2026-09-30T03:00:00Z")
    let rent = ledger("合租", nil, nil)
    let old = ledger("旧账", nil, nil, archived: true)
    let writable: Set<EntityID> = [rent.id, old.id]
    #expect(HomePicker.target(.ledger(old.id), ledgers: [rent, old], writable: writable, now: now)?.name == "合租")
    #expect(HomePicker.target(.ledger(rent.id), ledgers: [rent, old], writable: writable, now: now)?.name == "合租")
}
