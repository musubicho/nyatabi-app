import Foundation
import LedgerDomain
import Testing

@Test func localMidnightInTheExpenseZoneIsDateOnly() {
    let midnight = LocalClock.instant("2026-10-05", "00:00", "Asia/Tokyo")!
    #expect(LocalClock.isDateOnly(midnight, in: "Asia/Tokyo"))
    #expect(!LocalClock.isDateOnly(midnight.addingTimeInterval(30), in: "Asia/Tokyo"))
    #expect(!LocalClock.isDateOnly(midnight.addingTimeInterval(0.25), in: "Asia/Tokyo"))
    #expect(!LocalClock.isDateOnly(LocalClock.instant("2026-10-05", "00:00", "UTC")!, in: "Asia/Tokyo"))
    #expect(!LocalClock.isDateOnly(midnight, in: "Not/AZone"))
}

@Test func startOfDayIsLocalMidnightOfTheSameLocalDay() {
    let lateEvening = LocalClock.instant("2026-10-05", "23:40", "Asia/Tokyo")!
    let start = LocalClock.startOfDay(lateEvening, in: "Asia/Tokyo")
    #expect(start == LocalClock.instant("2026-10-05", "00:00", "Asia/Tokyo"))
    #expect(LocalClock.isDateOnly(start, in: "Asia/Tokyo"))
}
