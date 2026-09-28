import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

struct MemoryStoreTests {
    private func start(_ store: LedgerStore, _ conversation: Conversation, _ text: String, key: String = "config") throws -> (PreparedAgentRun, ContextRequest) {
        let run = try store.beginAgentRun(conversationId: conversation.id, text: text)
        let request = try store.prepareContext(run, configurationKey: key, systemPrompt: "rules",
            middleware: [ContextMiddleware(id: "memory") { try store.memoryContributions($0) }])
        return (run, request)
    }
    private func finish(_ store: LedgerStore, _ run: PreparedAgentRun) throws {
        try store.checkpointAgentMessage(conversationId: run.run.conversationId, runId: run.run.id, id: run.run.id.description + ":final",
            payload: #"{"role":"assistant","content":[{"type":"text","text":"done"}],"stopReason":"stop","api":"openai-completions","provider":"openai","model":"test","timestamp":1}"#)
        try store.finishAgentRun(conversationId: run.run.conversationId, runId: run.run.id, status: .complete)
    }
    private func remember(_ key: String = "split", _ text: String = "默认均摊", _ evidence: String = "以后默认均摊") -> MemoryCandidate {
        MemoryCandidate(key: key, text: text, evidence: evidence)
    }

    @Test func extractionIsAtomicGroundedAndIdempotent() throws {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let (run, _) = try start(store, conversation, "以后默认均摊")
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

    @Test func ownMemoryWaitsUntilNewSessionAndDoesNotTouchVisibleHistory() throws {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let (run, first) = try start(store, conversation, "以后默认均摊")
        try finish(store, run)
        try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember()])
        let (second, continued) = try start(store, conversation, "下一笔")
        #expect(continued.sessionId == first.sessionId)
        #expect(!continued.snapshot.entries.contains { $0.id.hasPrefix("context:") })
        try finish(store, second)
        let (_, rotated) = try start(store, conversation, "新会话", key: "new-config")
        #expect(rotated.snapshot.entries.first?.id.hasPrefix("context:") == true)
        #expect(rotated.snapshot.entries.first?.message.text.contains("默认均摊") == true)
        let count = try store.writer.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM message WHERE role='user'") }
        #expect(count == 3)
    }

    @Test func scopesAndActorIsolation() throws {
        let store = try LedgerStore.inMemory()
        let (a, _) = try store.createLedger(name: "A", currency: "USD", myName: "me")
        let (b, _) = try store.createLedger(name: "B", currency: "USD", myName: "me")
        let ca = try store.openConversation(ledgerId: a.id)
        let (run, _) = try start(store, ca, "以后默认均摊")
        try finish(store, run)
        try store.completeMemoryExtraction(runId: run.run.id, candidates: [remember()])
        #expect(try store.memories().isEmpty)
        #expect(try store.memories(ledgerId: b.id).isEmpty)
        #expect(try store.memories(ledgerId: a.id).count == 1)
        let other = try LedgerStore(writer: store.writer, actorId: EntityID())
        #expect(try other.memories(allLedgers: true).isEmpty)
        #expect(throws: AgentStoreError.staleRun) { try other.completeMemoryExtraction(runId: run.run.id, candidates: []) }
    }

    @Test func externalUpdatesAndRetractionsAppendWithoutChangingPrefix() throws {
        let store = try LedgerStore.inMemory()
        let home = try store.openConversation(scope: .home)
        let (source, _) = try start(store, home, "以后默认均摊")
        try finish(store, source)
        try store.completeMemoryExtraction(runId: source.run.id, candidates: [remember()])
        let (ledger, _) = try store.createLedger(name: "A", currency: "USD", myName: "me")
        let conversation = try store.openConversation(ledgerId: ledger.id)
        let (run, first) = try start(store, conversation, "hello")
        #expect(first.snapshot.entries.first?.message.text.contains("默认均摊") == true)
        try finish(store, run)
        let (correction, _) = try start(store, home, "以后默认按份数分摊")
        try finish(store, correction)
        try store.completeMemoryExtraction(runId: correction.run.id, candidates: [remember("split", "按份数分摊", "以后默认按份数分摊")])
        let (nextRun, next) = try start(store, conversation, "continue")
        #expect(Array(next.snapshot.entries.prefix(first.snapshot.entries.count)) == first.snapshot.entries)
        #expect(next.snapshot.entries.contains { $0.id.hasSuffix(":v2") && $0.message.text.contains("按份数") })
        try finish(store, nextRun)
        let memory = try #require(store.memories().first)
        try store.forgetMemory(id: memory.id)
        let (_, removed) = try start(store, conversation, "again")
        #expect(Array(removed.snapshot.entries.prefix(next.snapshot.entries.count)) == next.snapshot.entries)
        #expect(removed.snapshot.entries.contains { $0.message.text.contains("已被撤销") })
        let (_, fresh) = try start(store, home, "fresh", key: "new-config")
        #expect(!fresh.snapshot.entries.contains { $0.id.hasPrefix("context:") })
    }

    @Test func delayedJobsCannotUndoDeletionAndFailuresAreBounded() throws {
        let store = try LedgerStore.inMemory()
        let conversation = try store.openConversation(scope: .home)
        let (first, _) = try start(store, conversation, "以后默认均摊")
        try finish(store, first)
        try store.completeMemoryExtraction(runId: first.run.id, candidates: [remember()])
        let (delayed, _) = try start(store, conversation, "以后默认按份数分摊")
        try finish(store, delayed)
        let memory = try #require(store.memories().first)
        try store.forgetMemory(id: memory.id)
        try store.completeMemoryExtraction(runId: delayed.run.id, candidates: [remember("split", "按份数分摊", "以后默认按份数分摊")])
        #expect(try store.memories().first?.deleted == true)
        let (failure, _) = try start(store, conversation, "test failure")
        try finish(store, failure)
        for _ in 0..<3 { try store.failMemoryExtraction(runId: failure.run.id, error: "test") }
        #expect(try store.nextMemoryExtraction() == nil)
    }
}
