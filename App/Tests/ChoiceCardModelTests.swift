import Foundation
import LedgerDomain
import LedgerPersistence
@testable import Nyatabi
import Testing

private let pending = #"{"scene":"place","question":"你现在在哪？","center":{"latitude":35.0037,"longitude":135.7788},"places":[{"ref":2,"placeId":"B","name":"八坂之塔","latitude":35.0045,"longitude":135.78,"distanceM":130},{"ref":1,"placeId":"A","name":"% Arabica","address":"京都市东山区星野町 87-5","latitude":35.004,"longitude":135.779,"distanceM":40},{"ref":3,"placeId":"C","name":"星巴克","latitude":35.0048,"longitude":135.7801}]}"#

private func card(_ payload: String, _ state: ProposalState?) -> Message {
    var message = Message.draft(conversationId: EntityID(), kind: .choice, payload: payload, targetLedgerId: nil)
    message.id = EntityID()
    message.status = .complete
    message.proposalState = state
    return message
}

@Test func aPlaceCardOpensOnTheNearestPlaceAndAnswersWithTheTappedRow() throws {
    let choice = try #require(ChoiceCard.decode(pending))
    #expect(choice.scene == .place && choice.places.map(\.ref) == [2, 1, 3])
    #expect(choice.nearestRef == 1)
    let message = card(pending, .pending)
    #expect(ChoiceCard.phase(message) == .pending(choice))
    let answer = try choice.answer(messageId: message.id, place: choice.places[1])
    #expect(answer.scene == .place && answer.values == ["A"] && answer.label == "% Arabica")
    #expect(answer.place == Candidate(name: "% Arabica", address: "京都市东山区星野町 87-5", latitude: 35.004, longitude: 135.779, providerId: "A", provider: "apple"))
}

@Test func aPlacePickedOnTheMapAnswersTheSameCard() throws {
    let choice = try #require(ChoiceCard.decode(pending))
    let message = card(pending, .pending)
    let elsewhere = Candidate(name: "Kiyomizu-dera", latitude: 34.9949, longitude: 135.785, providerId: "K", provider: "apple")
    let answer = try choice.answer(messageId: message.id, picked: elsewhere)
    #expect(answer.values == ["K"] && answer.label == "Kiyomizu-dera" && answer.place == elsewhere)
    let unnamed = Candidate(name: "Dropped pin", latitude: 34.99, longitude: 135.78)
    #expect(try choice.answer(messageId: message.id, picked: unnamed).values == ["34.99,135.78"])
}

@Test func dateBlocksNameTodayAndTheTripDayAndLeaveOtherDaysPlain() throws {
    let days = ChoiceCard.days(["2026-11-20", "2026-11-21", "2026-11-22", "2026-11-25"], startsOn: "2026-11-20", endsOn: "2026-11-23", today: "2026-11-21")
    #expect(days.map(\.top) == ["Day 1", "Today", "Day 3", nil])
    #expect(days.map(\.isToday) == [false, true, false, false])
    #expect(ChoiceCard.days(["2026-11-20", "2026-11-24"], startsOn: nil, endsOn: nil, today: "2026-11-21").map(\.top) == ["Yesterday", nil])
    let choice = try #require(ChoiceCard.decode(#"{"scene":"date","question":"Which day?","dates":["2026-11-20","2026-11-21"]}"#))
    let answer = try choice.answer(messageId: EntityID(rawValue: 7), date: "2026-11-21")
    #expect(answer.scene == .date && answer.values == ["2026-11-21"] && answer.label == DayFormat.monthDay("2026-11-21"))
}

@Test func aPeopleAnswerKeepsTheCardOrderAndNamesEveryone() throws {
    let choice = try #require(ChoiceCard.decode(#"{"scene":"people","question":"Split with?","people":[{"id":"P1","name":"Me"},{"id":"P2","name":"Yuri"},{"id":"P3","name":"Neko"}],"preselected":["P1","P2"]}"#))
    #expect(choice.preselected == ["P1", "P2"])
    let answer = try choice.answer(messageId: EntityID(rawValue: 7), people: ["P3", "P1"])
    #expect(answer.scene == .people && answer.values == ["P1", "P3"] && answer.label == ["Me", "Neko"].formatted(.list(type: .and)))
    #expect(throws: (any Error).self) { _ = try choice.answer(messageId: EntityID(rawValue: 7), people: []) }
}

@Test func anAnsweredCardKeepsThePickAndADismissedOneOnlyItsQuestion() throws {
    let answered = pending.dropLast() + #","answer":{"values":["A"],"label":"% Arabica","place":{"name":"% Arabica","latitude":35.004,"longitude":135.779,"providerId":"A","provider":"apple"}}}"#
    guard case .answered(let choice, let chosen) = ChoiceCard.phase(card(String(answered), .accepted)) else { Issue.record("expected answered"); return }
    #expect(chosen.label == "% Arabica" && choice.hiddenCount(answered: chosen) == 2)
    guard case .dismissed(let question) = ChoiceCard.phase(card(pending, .dismissed)) else { Issue.record("expected dismissed"); return }
    #expect(question == "你现在在哪？")
    #expect(ChoiceCard.phase(card("{", .pending)) == nil)
}
