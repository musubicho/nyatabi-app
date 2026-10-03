import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func proposalMessage(_ store: LedgerStore) throws -> EntityID {
    let (ledger, _) = try store.createLedger(name: "Okinawa", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    try store.appendProposal(conversationId: conversation, payload: "{}")
    return try #require(try store.writer.read { try EntityID.fetchOne($0, sql: "SELECT id FROM message WHERE kind = 'proposal'") })
}

private let aquarium = Candidate(name: "美ら海水族館", latitude: 26.694, longitude: 127.878)

@Test func aSavedRouteReadsBackAndOverwrites() throws {
    let store = try LedgerStore.inMemory()
    let messageId = try proposalMessage(store)
    #expect(try store.planRoute(messageId: messageId) == nil)
    var route = PlanRoute(stops: [.init(item: 0, place: aquarium), .init(item: 1, place: nil)],
                          legs: [.init(from: 0, to: 2, times: [.walk: 900, .car: 240], noRoute: [.transit])])
    try store.savePlanRoute(route, messageId: messageId)
    #expect(try store.planRoute(messageId: messageId) == route)
    route.legs[0].chosen = .car
    try store.savePlanRoute(route, messageId: messageId)
    #expect(try store.planRoute(messageId: messageId)?.legs.first?.chosen == .car)
}

@Test func aRouteGoesAwayWithItsMessage() throws {
    let store = try LedgerStore.inMemory()
    let messageId = try proposalMessage(store)
    try store.savePlanRoute(PlanRoute(stops: [.init(item: 0, place: aquarium)]), messageId: messageId)
    try store.writer.write { try $0.execute(sql: "DELETE FROM message WHERE id = ?", arguments: [messageId.description]) }
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM planRoute") } == 0)
}
