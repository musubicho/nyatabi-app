import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func run(_ store: LedgerStore) throws -> EntityID {
    let conversation = try store.openConversation(ledgerId: store.createLedger(name: "Kyoto", currency: "JPY", myName: "me").ledger.id).id
    return try store.beginAgentRun(conversationId: conversation, text: "刚在这吃了 1200").run.id
}

private func here(at capturedAt: Date, status: UserLocationContext.Status = .available) -> UserLocationContext {
    var location = UserLocationContext(status: status)
    location.latitude = 35.0037
    location.longitude = 135.7788
    location.accuracyM = 25
    location.capturedAt = capturedAt.timeIntervalSince1970 * 1000
    return location
}

@Test func theRunKeepsWhereThePhoneWasWhenTheMessageWasSent() throws {
    let store = try LedgerStore.inMemory()
    let runId = try run(store)
    let sent = Date(timeIntervalSince1970: 1_798_000_000)
    try store.recordRunLocation(runId: runId, here(at: sent), now: sent.addingTimeInterval(30))
    // A resumed run asks again later; the position at send time stays.
    var later = here(at: sent.addingTimeInterval(3_600))
    later.latitude = 34.0
    try store.recordRunLocation(runId: runId, later, now: sent.addingTimeInterval(3_600))
    let location = try #require(try store.runLocation(runId: runId))
    #expect(location.latitude == 35.0037 && location.longitude == 135.7788 && location.accuracyM == 25)
    #expect(abs(location.capturedAt.timeIntervalSince(sent)) < 0.001)
}

@Test func anUnavailableOrStalePositionIsNotKept() throws {
    let store = try LedgerStore.inMemory()
    let runId = try run(store)
    let now = Date()
    try store.recordRunLocation(runId: runId, here(at: now, status: .denied), now: now)
    try store.recordRunLocation(runId: runId, here(at: now.addingTimeInterval(-600)), now: now)
    #expect(try store.runLocation(runId: runId) == nil)
}

@Test func thePositionStandsInOnlyForWhatHappenedWithinTwoHoursOfSending() {
    let sent = Date(timeIntervalSince1970: 1_798_000_000)
    let location = RunLocation(latitude: 35, longitude: 135, accuracyM: 20, capturedAt: sent)
    #expect(location.applies(to: sent.addingTimeInterval(-7_199)))
    #expect(location.applies(to: sent.addingTimeInterval(7_200)))
    #expect(!location.applies(to: sent.addingTimeInterval(-7_201)))
    #expect(!location.applies(to: sent.addingTimeInterval(86_400)))
}
