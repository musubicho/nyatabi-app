import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Suite struct FootprintPlaceAnswerTests {
    private let ichiran = Candidate(name: "Ichiran Dotonbori", address: "7-18 Sohemoncho", latitude: 34.6688, longitude: 135.5014, providerId: "I", provider: "apple")
    private let lunch = DateInterval(start: Date(timeIntervalSince1970: 1_798_168_200), duration: 55 * 60)

    @Test func aPlacePickedFromTheFootprintIsWhereTheUserWasNotWhereTheyAre() throws {
        let answer = try ChoiceAnswer(messageId: EntityID(rawValue: 9), scene: .place, values: ["I"], label: "Ichiran Dotonbori", place: ichiran, stay: lunch)
        let text = try MessageAttachments(answer: answer).modelTexts.joined()
        #expect(text.contains("not their current location") && text.contains("34.6688"))
        // Local wall time, the same form footprint_places and occurred_at use, so the expense lands on the right day.
        let local = Date.VerbatimFormatStyle(format: "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits)T\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)):\(minute: .twoDigits)",
                                             timeZone: .current, calendar: Calendar(identifier: .gregorian))
        #expect(text.contains("from \(lunch.start.formatted(local)) to \(lunch.end.formatted(local)) local time"))
        #expect(!text.contains(lunch.start.formatted(.iso8601)))
        let round = try MessageAttachments.decode(try MessageAttachments(answer: answer).payload)
        #expect(round.answer?.stay == lunch)
    }

    @Test func anAnswerWrittenBeforeStaysExistedStillMeansNow() throws {
        let old = try MessageAttachments.decode(#"{"answer":{"messageId":"9","scene":"place","values":["I"],"label":"Ichiran","place":{"name":"Ichiran","latitude":34.6,"longitude":135.5}}}"#)
        #expect(old.answer?.stay == nil)
        #expect(try old.modelTexts.joined().contains("their current location") == true)
    }
}
