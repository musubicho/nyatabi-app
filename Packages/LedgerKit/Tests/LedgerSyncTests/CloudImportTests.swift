import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private func localHistory() throws -> LedgerStore {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let prepared = try store.beginAgentRun(conversationId: home.id, text: "旧消息")
    try store.finishAgentRun(conversationId: home.id, runId: prepared.run.id, status: .failed, error: "boom")
    let (ledger, _) = try store.createLedger(name: "京都", currency: "JPY", myName: "me")
    _ = try store.appendUserTurn(conversationId: try store.openConversation(scope: .ledger(ledger.id)).id, text: "京都")
    return store
}

@Test func anOversizedConversationIsRetriedWithoutItsTranscript() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let token = try await client.signIn(appleIdToken: "alice", nonce: "n")
    var attempts: [Int] = []
    relay.withState {
        $0.importReply = { conversation in
            let transcript = (conversation["transcript"] as? [Any])?.count ?? 0
            attempts.append(transcript)
            return transcript > 0 ? (413, nil) : (200, nil)
        }
    }
    #expect(try await client.importLocalHistory(sessionToken: token, store: localHistory()))
    #expect(attempts == [1, 0, 0])
}

@Test func importIsNotDoneWhileALedgerIsNotSharedYet() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let token = try await client.signIn(appleIdToken: "alice", nonce: "n")
    relay.withState {
        $0.importReply = { conversation in
            (conversation["conversation"] as? [String: Any])?["scope"] as? String == "ledger" ? (200, "notMember") : (200, nil)
        }
    }
    #expect(try await !client.importLocalHistory(sessionToken: token, store: localHistory()))
}

@Test func aServerFailureAbortsTheImport() async throws {
    let relay = FakeRelay()
    let client = makeClient(relay)
    let token = try await client.signIn(appleIdToken: "alice", nonce: "n")
    relay.withState { $0.importReply = { _ in (500, nil) } }
    await #expect(throws: RelayError.server(500)) { try await client.importLocalHistory(sessionToken: token, store: localHistory()) }
    #expect(relay.withState { $0.importedMemories } == 0)
}
