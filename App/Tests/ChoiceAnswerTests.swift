import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence
@testable import Nyatabi
import Testing

private let placeCard = #"{"scene":"place","question":"你现在在哪？","center":{"latitude":35.0037,"longitude":135.7788},"places":[{"ref":1,"placeId":"A","name":"% Arabica","address":"京都市东山区星野町 87-5","latitude":35.004,"longitude":135.779,"distanceM":40},{"ref":2,"placeId":"B","name":"八坂之塔","latitude":35.0045,"longitude":135.78,"distanceM":130}]}"#

private func message(_ conversation: EntityID, _ kind: MessageKind, run: EntityID?, payload: String?, state: ProposalState? = nil) -> Message {
    var message = Message.draft(conversationId: conversation, kind: kind, payload: payload, targetLedgerId: nil)
    message.id = EntityID()
    message.status = .complete
    message.proposalState = state
    message.agentRunId = run
    return message
}

@MainActor @Test func tappingAPlaceSendsItAsTheUsersMessageAndSettlesTheCard() async throws {
    let store = try LedgerStore.inMemory()
    let ledger = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Me").ledger
    let conversation = try store.openConversation(ledgerId: ledger.id)
    let card = message(conversation.id, .choice, run: nil, payload: placeCard, state: .pending)
    try await store.writer.write { try card.insert($0) }
    let choice = try #require(ChoiceCard.decode(card.payload))
    let place = choice.places[0].candidate
    let access = LedgerAccess(protectedIds: [], authenticate: { true }, save: { _ in }, updatePrivacy: { _ in })
    let runner = try DeviceRunner(scope: .ledger(ledger), defaultTargetId: nil, store: store,
                                  requestLocation: { .init(status: .unavailable) }, report: { _ in }, access: access)
    let answer = try ChoiceAnswer(messageId: card.id, scene: .place, values: [choice.places[0].placeId], label: place.name, place: place)
    let userId = try runner.send("我在 % Arabica", images: [], answer: answer)
    await runner.shutdown()
    let (user, settled) = try await store.writer.read { db in
        (try Message.fetchOne(db, key: userId.description), try Message.fetchOne(db, key: card.id.description))
    }
    #expect(user?.answer == answer && user?.bubblePlaces == [place])
    #expect(settled?.proposalState == .accepted && ChoiceCard.decode(settled?.payload)?.answer?.label == "% Arabica")
}

@Test func aPlaceCardHidesTheNearbyListOfItsOwnRunOnly() {
    let conversation = EntityID(), asked = EntityID(), other = EntityID()
    let nearby = message(conversation, .nearbyResult, run: asked, payload: "{}")
    let earlier = message(conversation, .nearbyResult, run: other, payload: "{}")
    let choice = message(conversation, .choice, run: asked, payload: placeCard, state: .pending)
    #expect(ChoiceCard.hiddenNearby([earlier, nearby, choice]) == [nearby.id])
    let date = message(conversation, .choice, run: other, payload: #"{"scene":"date","question":"哪天？","dates":["2026-11-20","2026-11-21"]}"#)
    #expect(ChoiceCard.hiddenNearby([earlier, date]).isEmpty)
}
