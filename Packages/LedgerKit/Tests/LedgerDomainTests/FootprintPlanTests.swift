import Foundation
import LedgerDomain
import Testing

private let tokyo = TimeZone(identifier: "Asia/Tokyo")!

private func trip(_ startsOn: String?, _ endsOn: String?, archived: Bool = false) -> Ledger {
    Ledger(id: EntityID(), name: "关西", type: "trip", defaultCurrency: "JPY", settlementCurrency: "JPY", createdAt: .distantPast, updatedAt: .distantPast,
           archivedAt: archived ? Date() : nil, startsOn: startsOn, endsOn: endsOn, timeZone: tokyo.identifier, version: 1, createdBy: EntityID(), updatedBy: EntityID())
}

private func at(_ day: Int, hour: Int = 12) -> Date {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = tokyo
    return calendar.date(from: DateComponents(year: 2026, month: 10, day: day, hour: hour))!
}

@Test func onlyTripsInProgressRecord() {
    let kansai = trip("2026-10-03", "2026-10-08")
    let later = trip("2026-11-01", "2026-11-03")
    let daily = trip(nil, nil)
    let windows = FootprintPlan.windows(ledgers: [kansai, later, daily], sessions: [], settings: FootprintSettings(), lowPower: false, pro: true, now: at(5))
    #expect(windows == [FootprintWindow(ledgerId: kansai.id, precision: .saver)])
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(), lowPower: false, pro: true, now: at(9)).isEmpty)
}

@Test func tripDaysFollowTheTripTimeZone() {
    let kansai = trip("2026-10-03", "2026-10-08")
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(), lowPower: false, pro: true, now: at(8, hour: 23)).count == 1)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(), lowPower: false, pro: true, now: at(9, hour: 0)).isEmpty)
}

@Test func archivedTripsStopRecording() {
    let kansai = trip("2026-10-03", "2026-10-08", archived: true)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(), lowPower: false, pro: true, now: at(5)).isEmpty)
}

@Test func anOpenManualSessionRecordsOutsideTheTripDates() {
    let tokyoTrip = trip("2026-10-12", "2026-10-14")
    let open = ManualSession(id: EntityID(), ledgerId: tokyoTrip.id, startsAt: at(7, hour: 9), endsAt: nil)
    let closed = ManualSession(id: EntityID(), ledgerId: tokyoTrip.id, startsAt: at(6, hour: 9), endsAt: at(6, hour: 18))
    #expect(FootprintPlan.windows(ledgers: [tokyoTrip], sessions: [closed], settings: FootprintSettings(), lowPower: false, pro: true, now: at(7)).isEmpty)
    #expect(FootprintPlan.windows(ledgers: [tokyoTrip], sessions: [closed, open], settings: FootprintSettings(), lowPower: false, pro: true, now: at(7))
            == [FootprintWindow(ledgerId: tokyoTrip.id, precision: .saver)])
}

@Test func todayBeatsTheTripWhichBeatsTheGlobalDefault() {
    let kansai = trip("2026-10-03", "2026-10-08")
    var settings = FootprintSettings(tripDefault: .fine)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: settings, lowPower: false, pro: true, now: at(5)).first?.precision == .fine)
    settings.trips[kansai.id] = .saver
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: settings, lowPower: false, pro: true, now: at(5)).first?.precision == .saver)
    settings.today[kansai.id] = DayOverride(date: "2026-10-05", precision: .fine)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: settings, lowPower: false, pro: true, now: at(5)).first?.precision == .fine)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: settings, lowPower: false, pro: true, now: at(6)).first?.precision == .saver)
}

@Test func lowPowerFallsBackToSaver() {
    let kansai = trip("2026-10-03", "2026-10-08")
    let windows = FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(tripDefault: .fine), lowPower: true, pro: true, now: at(5))
    #expect(windows.first?.precision == .saver)
}

@Test func theRecorderRunsAtTheFinestPrecisionAnyWindowAsksFor() {
    let a = EntityID(), b = EntityID()
    #expect(FootprintPlan.mode([]) == nil)
    #expect(FootprintPlan.mode([FootprintWindow(ledgerId: a, precision: .saver)]) == .saver)
    #expect(FootprintPlan.mode([FootprintWindow(ledgerId: a, precision: .saver), FootprintWindow(ledgerId: b, precision: .fine)]) == .fine)
}

@Test func aTripTrackCoversItsDatesAndItsManualSessions() {
    let kansai = trip("2026-10-03", "2026-10-08")
    let early = ManualSession(id: EntityID(), ledgerId: kansai.id, startsAt: at(2, hour: 9), endsAt: at(2, hour: 18))
    let running = ManualSession(id: EntityID(), ledgerId: EntityID(), startsAt: at(1), endsAt: nil)
    let intervals = FootprintPlan.intervals(for: kansai, sessions: [early, running], now: at(5))
    #expect(intervals == [DateInterval(start: at(3, hour: 0), end: at(9, hour: 0)), DateInterval(start: at(2, hour: 9), end: at(2, hour: 18))])
}

@Test func anOpenSessionRunsUntilNow() {
    let daily = trip(nil, nil)
    let open = ManualSession(id: EntityID(), ledgerId: daily.id, startsAt: at(4, hour: 9), endsAt: nil)
    #expect(FootprintPlan.intervals(for: daily, sessions: [open], now: at(4, hour: 15)) == [DateInterval(start: at(4, hour: 9), end: at(4, hour: 15))])
}

@Test func trackDistanceSumsTheLegs() {
    let points = [
        TrackPoint(at: at(5, hour: 9), latitude: 35.0, longitude: 135.0, accuracy: 10, source: .fine),
        TrackPoint(at: at(5, hour: 10), latitude: 35.01, longitude: 135.0, accuracy: 10, source: .fine),
        TrackPoint(at: at(5, hour: 11), latitude: 35.02, longitude: 135.0, accuracy: 10, source: .fine),
    ]
    #expect(abs(TrackPoint.distance(points) - 2_224) < 5)
    #expect(TrackPoint.distance(Array(points.prefix(1))) == 0)
}

@Test func aTripDayRunsMidnightToMidnightInTheTripTimeZone() {
    let kansai = trip("2026-10-03", "2026-10-08")
    #expect(FootprintPlan.day("2026-10-05", in: kansai) == DateInterval(start: at(5, hour: 0), end: at(6, hour: 0)))
    #expect(FootprintPlan.day("not-a-date", in: kansai) == nil)
}

@Test func aManualSessionClosesOnceItsTripStarts() {
    let kansai = trip("2026-10-03", "2026-10-08")
    let early = ManualSession(id: EntityID(), ledgerId: kansai.id, startsAt: at(2), endsAt: nil)
    #expect(FootprintPlan.cleanup(ledgers: [kansai], sessions: [early], now: at(2, hour: 20)) == FootprintCleanup(close: [], forget: []))
    #expect(FootprintPlan.cleanup(ledgers: [kansai], sessions: [early], now: at(3, hour: 8)) == FootprintCleanup(close: [kansai.id], forget: []))
}

@Test func sessionsOfDeletedTripsAreForgotten() {
    let gone = EntityID()
    let closed = ManualSession(id: EntityID(), ledgerId: gone, startsAt: at(1), endsAt: at(2))
    #expect(FootprintPlan.cleanup(ledgers: [], sessions: [closed], now: at(5)) == FootprintCleanup(close: [], forget: [gone]))
}

@Test func everydayIsOffByDefaultAndPausingAndSuggestionsAreOn() {
    let settings = FootprintSettings()
    #expect(settings.everyday == nil)
    #expect(settings.pauseWhenStill)
    #expect(settings.suggestPlaces)
}

@Test func everydayRecordsOnlyWhenNoTripWindowIsOpen() {
    let kansai = trip("2026-10-03", "2026-10-08")
    let settings = FootprintSettings(everyday: .saver)
    #expect(FootprintPlan.everyday(trips: [], settings: settings, lowPower: false) == .saver)
    #expect(FootprintPlan.everyday(trips: [FootprintWindow(ledgerId: kansai.id, precision: .saver)], settings: settings, lowPower: false) == nil)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(), lowPower: false) == nil)
}

@Test func lowPowerTurnsFineEverydayIntoSaver() {
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(everyday: .fine), lowPower: false) == .fine)
    #expect(FootprintPlan.everyday(trips: [], settings: FootprintSettings(everyday: .fine), lowPower: true) == .saver)
}

@Test func freeTripsRecordAtBatterySaverWhateverThePrecisionSettings() {
    let kansai = trip("2026-10-03", "2026-10-08")
    var settings = FootprintSettings(tripDefault: .fine)
    settings.trips[kansai.id] = .fine
    settings.today[kansai.id] = DayOverride(date: "2026-10-05", precision: .fine)
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: settings, lowPower: false, pro: false, now: at(5))
            == [FootprintWindow(ledgerId: kansai.id, precision: .saver)])
}

@Test func freeUsersCannotStartATripEarly() {
    let tokyoTrip = trip("2026-10-12", "2026-10-14")
    let open = ManualSession(id: EntityID(), ledgerId: tokyoTrip.id, startsAt: at(7, hour: 9), endsAt: nil)
    #expect(FootprintPlan.windows(ledgers: [tokyoTrip], sessions: [open], settings: FootprintSettings(), lowPower: false, pro: false, now: at(7)).isEmpty)
}

@Test func freeUsersKeepTheirStoredChoiceWhenTappingTheShownOne() {
    #expect(FootprintPlan.pick(.saver, shown: .saver, pro: false) == .keep)
    #expect(FootprintPlan.pick(nil, shown: nil, pro: false) == .keep)
    #expect(FootprintPlan.pick(.fine, shown: .saver, pro: false) == .upgrade)
    #expect(FootprintPlan.pick(.saver, shown: nil, pro: false) == .upgrade)
    #expect(FootprintPlan.pick(.saver, shown: .fine, pro: true) == .apply)
}

@Test func anEarlyStartOnlyCountsAsRecordingForPro() {
    let ledger = EntityID()
    let open = ManualSession(id: EntityID(), ledgerId: ledger, startsAt: at(7, hour: 9), endsAt: nil)
    #expect(FootprintPlan.recordingManually(ledger, sessions: [open], pro: true))
    #expect(!FootprintPlan.recordingManually(ledger, sessions: [open], pro: false))
}

@Test func freeUsersSeeTheBatterySaverTheyActuallyRecordAt() {
    let settings = FootprintSettings(tripDefault: .fine, everyday: .saver)
    #expect(settings.shownTripDefault(pro: false) == .saver)
    #expect(settings.shownEveryday(pro: false) == nil)
    #expect(settings.shownTripDefault(pro: true) == .fine)
    #expect(settings.shownEveryday(pro: true) == .saver)
}

@Test func freeTripsStayAtBatterySaverInLowPowerMode() {
    let kansai = trip("2026-10-03", "2026-10-08")
    #expect(FootprintPlan.windows(ledgers: [kansai], sessions: [], settings: FootprintSettings(), lowPower: true, pro: false, now: at(5))
            == [FootprintWindow(ledgerId: kansai.id, precision: .saver)])
}
