@testable import Nyatabi
import Testing
import UIKit

@MainActor
@Test func aTappableCardRunsItsHandlerOnTouchUpInside() {
    var taps = 0
    let card = GroupLocationCard(symbol: "location", title: "Send Current Location") { taps += 1 }
    card.sendActions(for: .touchUpInside)
    #expect(taps == 1)
}

@MainActor
@Test func voiceOverActivationRunsTheHandlerOnlyWhileEnabled() {
    var taps = 0
    let card = GroupLocationCard(symbol: "mappin", title: "Choose a Place") { taps += 1 }
    #expect(card.accessibilityActivate())
    #expect(taps == 1)
    card.isEnabled = false
    #expect(!card.accessibilityActivate())
    #expect(taps == 1)
}

@MainActor
@Test func liveSharingEndsAtTheLastSecondOfTheLocalDay() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "Asia/Tokyo"))
    let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 15, hour: 18, minute: 30)))
    let end = GroupLocationSheet.LiveOption.today.expiry(from: now, calendar: calendar)
    #expect(calendar.dateComponents([.day, .hour, .minute, .second], from: end) == DateComponents(day: 15, hour: 23, minute: 59, second: 59))
    #expect(GroupLocationSheet.LiveOption.quarterHour.expiry(from: now, calendar: calendar) == now.addingTimeInterval(900))
}
