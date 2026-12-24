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

@Test func anAnsweredCardKeepsThePickAndADismissedOneOnlyItsQuestion() throws {
    let answered = pending.dropLast() + #","answer":{"values":["A"],"label":"% Arabica","place":{"name":"% Arabica","latitude":35.004,"longitude":135.779,"providerId":"A","provider":"apple"}}}"#
    guard case .answered(let choice, let chosen) = ChoiceCard.phase(card(String(answered), .accepted)) else { Issue.record("expected answered"); return }
    #expect(chosen.label == "% Arabica" && choice.hiddenCount(answered: chosen) == 2)
    guard case .dismissed(let question) = ChoiceCard.phase(card(pending, .dismissed)) else { Issue.record("expected dismissed"); return }
    #expect(question == "你现在在哪？")
    #expect(ChoiceCard.phase(card("{", .pending)) == nil)
}
