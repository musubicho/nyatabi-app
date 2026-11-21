import Foundation
import LedgerDomain
import Testing

private let shanghai = TimeZone(identifier: "Asia/Shanghai")!

private func at(_ day: Int, hour: Int = 12, minute: Int = 0) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = shanghai
    return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
}

private func trip(_ startsOn: String, _ endsOn: String) -> Ledger {
    Ledger(id: EntityID(), name: "杭州", type: "trip", defaultCurrency: "CNY", settlementCurrency: "CNY", createdAt: .distantPast, updatedAt: .distantPast,
           startsOn: startsOn, endsOn: endsOn, timeZone: shanghai.identifier, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private func outing(from start: Date, to end: Date? = nil) -> ManualSession {
    ManualSession(id: EntityID(), ledgerId: nil, startsAt: start, endsAt: end)
}

@Test func anOpenOutingIsActiveForPro() {
    let open = outing(from: at(22, hour: 15))
    #expect(FootprintPlan.activeOuting(sessions: [open], pro: true, now: at(22, hour: 15, minute: 30)) == open)
    #expect(FootprintPlan.activeOuting(sessions: [open], pro: false, now: at(22, hour: 15, minute: 30)) == nil)
    #expect(FootprintPlan.activeOuting(sessions: [outing(from: at(22, hour: 15), to: at(22, hour: 16))], pro: true, now: at(22, hour: 17)) == nil)
}

@Test func aTripSessionIsNotAnOuting() {
    let tripSession = ManualSession(id: EntityID(), ledgerId: EntityID(), startsAt: at(22, hour: 9), endsAt: nil)
    #expect(FootprintPlan.activeOuting(sessions: [tripSession], pro: true, now: at(22)) == nil)
}

@Test func anOutingRecordsFineEvenWithEverydayOff() {
    let open = outing(from: at(22, hour: 15))
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(), lowPower: false, outing: open) == .fine)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(everyday: .saver), lowPower: false, outing: open) == .fine)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(everyday: .saver), lowPower: false, outing: nil) == .saver)
}

@Test func anOutingOnATripDayMakesTheTripFine() {
    let westLake = trip("2026-11-21", "2026-11-23")
    let open = outing(from: at(22, hour: 15))
    let windows = FootprintPlan.windows(ledgers: [westLake], sessions: [open], settings: FootprintSettings(), lowPower: false, pro: true, now: at(22, hour: 16))
    #expect(windows == [FootprintWindow(ledgerId: westLake.id, precision: .fine)])
    let free = FootprintPlan.windows(ledgers: [westLake], sessions: [open], settings: FootprintSettings(), lowPower: false, pro: false, now: at(22, hour: 16))
    #expect(free == [FootprintWindow(ledgerId: westLake.id, precision: .saver)])
}

@Test func cleanupKeepsOutingsAndClosesThemAfterFourHours() {
    let open = outing(from: at(22, hour: 12))
    #expect(FootprintPlan.cleanup(ledgers: [], sessions: [open], now: at(22, hour: 15)) == FootprintCleanup(close: [], forget: []))
    #expect(FootprintPlan.cleanup(ledgers: [], sessions: [open], now: at(22, hour: 16)) == FootprintCleanup(close: [], forget: [], closeOutings: [open.id]))
    #expect(FootprintPlan.cleanup(ledgers: [], sessions: [outing(from: at(20), to: at(20, hour: 13))], now: at(22)) == FootprintCleanup(close: [], forget: []))
}

@Test func anOutingDoesNotExtendATripTrack() {
    let westLake = trip("2026-11-21", "2026-11-23")
    let intervals = FootprintPlan.intervals(for: westLake, sessions: [outing(from: at(19, hour: 9), to: at(19, hour: 11))], now: at(22))
    #expect(intervals.count == 1)
}
