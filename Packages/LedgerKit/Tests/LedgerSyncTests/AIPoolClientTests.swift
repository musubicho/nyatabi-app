import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

@Test func readsTheSharedPointsPoolAndStoresMySetting() async throws {
    let relay = FakeRelay()
    let phone = try await SyncDevice(relay)
    let (session, _) = try await phone.signIn("alice")
    relay.aiPool = [
        "mine": ["enabled": false, "monthlyCapPoints": 0],
        "contributors": [["userId": "u-bob", "participantId": "p-bob", "name": "Bob", "capPoints": 200, "usedPoints": 200],
                         ["userId": "u-cy", "participantId": NSNull(), "capPoints": 50, "usedPoints": 10]],
        "usage": [["userId": "u-alice", "participantId": "p-alice", "payerUserId": "u-bob", "points": 12]],
        "month": "2026-12",
    ]
    let ledger = EntityID(rawValue: 77)
    let pool = try await phone.client.aiPool(ledgerId: ledger, sessionToken: session)
    #expect(pool.mine == AIPool.Setting(enabled: false, monthlyCapPoints: 0))
    #expect(pool.contributors == [AIPool.Contributor(userId: "u-bob", participantId: "p-bob", name: "Bob", capPoints: 200, usedPoints: 200),
                                  AIPool.Contributor(userId: "u-cy", participantId: nil, name: nil, capPoints: 50, usedPoints: 10)])
    #expect(pool.usage == [AIPool.Usage(userId: "u-alice", participantId: "p-alice", payerUserId: "u-bob", points: 12)])
    #expect(pool.month == "2026-12")
    #expect(pool.hasPointsLeft)

    let saved = try await phone.client.setAIPool(ledgerId: ledger, AIPool.Setting(enabled: true, monthlyCapPoints: 300), sessionToken: session)
    #expect(saved.mine == AIPool.Setting(enabled: true, monthlyCapPoints: 300))
    #expect(relay.aiPoolPuts == ["77 true 300"])
}

@Test func aPoolWhoseContributorsAreSpentHasNoPointsLeft() throws {
    let json = #"{"mine":{"enabled":true,"monthlyCapPoints":5},"contributors":[{"userId":"u","participantId":null,"capPoints":5,"usedPoints":5}],"usage":[],"month":"2026-12"}"#
    #expect(try JSONDecoder().decode(AIPool.self, from: Data(json.utf8)).hasPointsLeft == false)
    let empty = #"{"mine":{"enabled":false,"monthlyCapPoints":0},"contributors":[],"usage":[],"month":"2026-12"}"#
    #expect(try JSONDecoder().decode(AIPool.self, from: Data(empty.utf8)).hasPointsLeft == false)
}
