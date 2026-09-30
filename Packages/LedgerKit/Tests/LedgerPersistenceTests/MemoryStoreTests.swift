import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

struct MemoryStoreTests {
    private func start(_ store: LedgerStore, _ conversation: Conversation, _ text: String) throws -> PreparedAgentRun {
        let run = try store.beginAgentRun(conversationId: conversation.id, text: text)
        let state = try store.harnessLoadContext(runId: run.run.id.description, afterTools: false)
        try store.harnessSealContext([
            "runId": run.run.id.description, "boundary": "input", "sessionId": EntityID().description,
            "newSession": ["configurationKey": "config", "systemPrompt": "rules", "coveredSequence": 0, "summary": ""],
            "expectedLatestRequestId": NSNull(), "originalSessionId": (state["session"] as? [String: Any])?["id"] ?? NSNull(),
            "originalRequestId": (state["latest"] as? [String: Any])?["id"] ?? NSNull(), "entries": [], "contributions": [],
        ])
        return run
    }
    private func finish(_ store: LedgerStore, _ run: PreparedAgentRun) throws {
        try store.checkpointAgentMessage(conversationId: run.run.conversationId, runId: run.run.id, id: run.run.id.description + ":final",
            payload: #"{"role":"assistant","content":[{"type":"text","text":"done"}],"stopReason":"stop","api":"openai-completions","provider":"openai","model":"test","timestamp":1}"#)
        try store.finishAgentRun(conversationId: run.run.conversationId, runId: run.run.id, status: .complete)
    }
    private func remember(_ key: String = "split", _ text: String = "默认均摊", _ evidence: String = "以后默认均摊") -> MemoryCandidate {
        MemoryCandidate(key: key, text: text, evidence: evidence)
    }

    @Test func sealingDropsContextRequestsOlderThan15DaysButKeepsEachSessionsNewest() throws {
        let store = try LedgerStore.inMemory()
        let home = try store.openConversation(scope: .home)
        let first = try start(store, home, "a")
        try finish(store, first)
        let session = try store.writer.read { try String.fetchOne($0, sql: "SELECT sessionId FROM contextRequest")! }
        try store.writer.write { try $0.execute(sql: "UPDATE contextRequest SET createdAt = ?", arguments: [Date().addingTimeInterval(-20 * 86_400)]) }
        let (ledger, _) = try store.createLedger(name: "A", currency: "USD", myName: "me")
        try finish(store, try start(store, try store.openConversation(ledgerId: ledger.id), "b"))
        #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM contextRequest") } == 2)

        let second = try store.beginAgentRun(conversationId: home.id, text: "c")
        let latest = try store.writer.read { try Int64.fetchOne($0, sql: "SELECT MAX(id) FROM contextRequest WHERE sessionId = ?", arguments: [session]) }
        try store.harnessSealContext(["runId": second.run.id.description, "boundary": "input", "sessionId": session,
                                      "expectedLatestRequestId": latest ?? NSNull(), "entries": [], "contributions": []])
        let runs = try store.writer.read { try String.fetchAll($0, sql: "SELECT runId FROM contextRequest ORDER BY id") }
        #expect(runs.count == 2 && !runs.contains(first.run.id.description))
    }

    @Test func extractionIsAtomicGroundedAndIdempotent() throws {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let run = try start(store, conversation, "以后默认均摊")
        #expect(try store.nextMemoryExtraction() == nil)
        try finish(store, run)
        #expect(try store.nextMemoryExtraction()?.runId == run.run.id)
        #expect(throws: AgentStoreError.invalidMessage) {
            try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember(), remember("fake", "伪造", "不存在的证据")])
        }
        #expect(try store.memories().isEmpty)
        try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember()])
        try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember()])
        let rows = try store.memories()
        #expect(rows.count == 1)
        #expect(rows[0].version == 1 && rows[0].evidence == "以后默认均摊")
        #expect(try store.nextMemoryExtraction() == nil)
    }

    @Test func scopesAndActorIsolation() throws {
        let store = try LedgerStore.inMemory()
        let (a, _) = try store.createLedger(name: "A", currency: "USD", myName: "me")
        let (b, _) = try store.createLedger(name: "B", currency: "USD", myName: "me")
        let ca = try store.openConversation(ledgerId: a.id)
        let run = try start(store, ca, "以后默认均摊")
        try finish(store, run)
        try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember()])
        #expect(try store.memories().isEmpty)
        #expect(try store.memories(ledgerId: b.id).isEmpty)
        #expect(try store.memories(ledgerId: a.id).count == 1)
        let other = try LedgerStore(writer: store.writer, actorId: EntityID())
        #expect(try other.memories(allLedgers: true).isEmpty)
        #expect(throws: AgentStoreError.staleRun) { try other.completeMemoryExtraction(runId: run.run.id, candidates: []) }
    }

    @Test func delayedJobsCannotUndoDeletionAndFailuresAreBounded() throws {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let first = try start(store, conversation, "以后默认均摊")
        try finish(store, first)
        try store.completeMemoryExtraction(runId: first.run.id, candidates: [remember()])
        let delayed = try start(store, conversation, "以后默认按份数分摊")
        try finish(store, delayed)
        let memory = try #require(store.memories().first)
        try store.forgetMemory(id: memory.id)
        try store.completeMemoryExtraction(runId: delayed.run.id, candidates: [remember("split", "按份数分摊", "以后默认按份数分摊")])
        #expect(try store.memories().first?.deleted == true)
        let failure = try start(store, conversation, "test failure")
        try finish(store, failure)
        for _ in 0..<3 { try store.failMemoryExtraction(runId: failure.run.id, error: "test") }
        #expect(try store.nextMemoryExtraction() == nil)
    }
}
