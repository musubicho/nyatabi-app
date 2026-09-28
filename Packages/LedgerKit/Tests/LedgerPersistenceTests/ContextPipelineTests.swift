import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

struct ContextPipelineTests {
    private func start(_ store: LedgerStore) throws -> PreparedAgentRun {
        let (ledger, _) = try store.createLedger(name: "Pipeline", currency: "USD", myName: "me")
        return try store.beginAgentRun(conversationId: store.openConversation(ledgerId: ledger.id).id, text: "hello")
    }
    private func contribution(_ id: String, _ text: String, _ slot: ContextPlacement = .sessionStart) -> ContextContribution {
        ContextContribution(id: id, kind: .sessionContext, placement: slot, content: [.text(text)], source: "test")
    }
    private func assemble(_ store: LedgerStore, _ run: PreparedAgentRun, _ middleware: [ContextMiddleware], key: String = "config") throws -> ContextRequest {
        try store.prepareContext(run, configurationKey: key, systemPrompt: "fixed rules", middleware: middleware)
    }
    private func finish(_ store: LedgerStore, _ run: PreparedAgentRun) throws {
        try store.checkpointAgentMessage(conversationId: run.run.conversationId, runId: run.run.id,
            id: run.run.id.description + ":final",
            payload: #"{"role":"assistant","content":[{"type":"text","text":"done"}],"stopReason":"stop","api":"openai-completions","provider":"openai","model":"test","timestamp":1}"#)
        try store.finishAgentRun(conversationId: run.run.conversationId, runId: run.run.id, status: .complete)
    }

    @Test func stablePrefixSlotsAndHiddenMessages() throws {
        let store = try LedgerStore.inMemory()
        let first = try start(store)
        let initial = try assemble(store, first, [ContextMiddleware(id: "context") { _ in [contribution("initial", "members A")] }])
        try finish(store, first)
        let next = try store.beginAgentRun(conversationId: first.run.conversationId, text: "second")
        let result = try assemble(store, next, [ContextMiddleware(id: "context") { _ in [
            contribution("after", "visual description", .afterCurrentUserMessage),
            contribution("before", "members B", .beforeCurrentUserMessage),
        ] }])
        #expect(result.sessionId == initial.sessionId)
        #expect(Array(result.snapshot.entries.prefix(initial.snapshot.entries.count)) == initial.snapshot.entries)
        #expect(result.snapshot.entries.suffix(3).map(\.message.text).map { $0.components(separatedBy: "\n").last! } == ["members B", "second", "visual description"])
        let visible = try store.writer.read { try Message.fetchAll($0) }
        #expect(visible.filter { $0.role == .user }.map(\.text).sorted() == ["hello", "second"])
    }

    @Test func preparedRequestSurvivesRestartAndRecoveryWithoutRerunningMiddleware() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("ledger.sqlite")
        let store = try LedgerStore.onDisk(at: path, actorId: EntityID())
        let run = try start(store)
        let initial = try assemble(store, run, [ContextMiddleware(id: "context") { _ in [contribution("initial", "original")] }])
        let duplicate = try assemble(store, run, [ContextMiddleware(id: "must-not-run") { _ in throw AgentStoreError.invalidMessage }])
        #expect(duplicate.snapshot.entries == initial.snapshot.entries)
        try store.finishAgentRun(conversationId: run.run.conversationId, runId: run.run.id, status: .failed)
        let reopened = try LedgerStore.onDisk(at: path, actorId: EntityID())
        let resumed = try #require(try reopened.resumeAgentRun(runId: run.run.id))
        let recovered = try assemble(reopened, resumed, [ContextMiddleware(id: "must-not-run") { _ in throw AgentStoreError.invalidMessage }])
        #expect(recovered.sessionId == initial.sessionId)
        #expect(recovered.snapshot.entries == initial.snapshot.entries)
        #expect(throws: AgentStoreError.identityConflict) { try assemble(reopened, resumed, [], key: "another-model") }
    }

    @Test func memoryProvenanceDeduplicationAndConflict() throws {
        let store = try LedgerStore.inMemory()
        let run = try start(store)
        let externalSession = EntityID()
        let provider = ContextMiddleware(id: "memory") { context in
            [
                ContextContribution(id: "self", kind: .memory, placement: .beforeCurrentUserMessage, content: [.text("already known")], source: "extractor", sourceSessionId: context.sessionId),
                ContextContribution(id: "external-v1", kind: .memory, placement: .beforeCurrentUserMessage, content: [.text("external")], source: "another-session", sourceSessionId: externalSession),
            ]
        }
        let first = try assemble(store, run, [provider])
        #expect(!first.snapshot.entries.contains { $0.message.text.contains("already known") })
        #expect(first.snapshot.entries.filter { $0.message.text.contains("external") }.count == 1)
        try finish(store, run)
        let next = try store.beginAgentRun(conversationId: run.run.conversationId, text: "continue")
        #expect(throws: AgentStoreError.identityConflict) {
            try assemble(store, next, [ContextMiddleware(id: "memory") { _ in [
                ContextContribution(id: "external-v1", kind: .memory, placement: .beforeCurrentUserMessage,
                    content: [.text("changed without version bump")], source: "another-session", sourceSessionId: externalSession)
            ] }])
        }
        #expect(throws: AgentStoreError.invalidMessage) {
            try assemble(store, next, [ContextMiddleware(id: "late") { _ in [contribution("x", "late initial")] }])
        }
        let result = try assemble(store, next, [provider])
        #expect(Array(result.snapshot.entries.prefix(first.snapshot.entries.count)) == first.snapshot.entries)
    }

    @Test func imagePrefixIsPreservedAcrossRunsAndConfigurationRotation() throws {
        let store = try LedgerStore.inMemory()
        let first = try start(store)
        try finish(store, first)
        let image = try store.beginAgentRun(conversationId: first.run.conversationId, text: "photo", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))])
        let sent = try assemble(store, image, [])
        try finish(store, image)
        let next = try store.beginAgentRun(conversationId: first.run.conversationId, text: "follow up")
        let extended = try assemble(store, next, [])
        #expect(Array(extended.snapshot.entries.prefix(sent.snapshot.entries.count)) == sent.snapshot.entries)
        #expect(String(decoding: try sent.snapshot.data(), as: UTF8.self).contains("AQID"))
        try finish(store, next)
        let changed = try store.beginAgentRun(conversationId: first.run.conversationId, text: "new model")
        let rotated = try assemble(store, changed, [], key: "new-model")
        #expect(rotated.sessionId != sent.sessionId)
        #expect(rotated.snapshot.entries.contains { $0.id == image.run.userMessageId.description })
    }

    @Test func toolBatchCheckpointAndRecoveryKeepVirtualSuffix() throws {
        let store = try LedgerStore.inMemory()
        let run = try start(store)
        let initial = try assemble(store, run, [])
        let assistantId = run.run.id.description + ":1"
        let payload = #"{"role":"assistant","content":[{"type":"toolCall","id":"call-1","name":"unknown","arguments":{}}],"stopReason":"toolUse","api":"openai-completions","provider":"openai","model":"test","timestamp":1}"#
        try store.checkpointAgentMessage(conversationId: run.run.conversationId, runId: run.run.id, id: assistantId, payload: payload)
        #expect(throws: AgentStoreError.invalidMessage) {
            try store.prepareContext(run, configurationKey: "config", systemPrompt: "fixed rules", afterTools: true, middleware: [])
        }
        try store.checkpointAgentMessage(conversationId: run.run.conversationId, runId: run.run.id, id: run.run.id.description + ":2",
            payload: #"{"role":"toolResult","toolCallId":"call-1","toolName":"unknown","content":[{"type":"text","text":"unknown tool"}],"isError":true,"timestamp":2}"#)
        let next = try store.prepareContext(run, configurationKey: "config", systemPrompt: "fixed rules", afterTools: true,
            middleware: [ContextMiddleware(id: "reminder") { _ in [contribution("next", "do not retry unknown tool", .afterToolResults)] }])
        #expect(Array(next.snapshot.entries.prefix(initial.snapshot.entries.count)) == initial.snapshot.entries)
        #expect(next.snapshot.entries.suffix(3).map(\.message.role) == [.assistant, .toolResult, .user])
        try store.finishAgentRun(conversationId: run.run.conversationId, runId: run.run.id, status: .failed)
        let resumed = try #require(try store.resumeAgentRun(runId: run.run.id))
        let recovered = try assemble(store, resumed, [])
        #expect(recovered.snapshot.entries == next.snapshot.entries)
    }
    @Test func compactionKeepsRecentTurnsAndHistoryAndSurvivesRotationAndRecovery() throws {
        let store = try LedgerStore.inMemory()
        let first = try start(store)
        _ = try assemble(store, first, [])
        try finish(store, first)
        var runs = [first]
        for _ in 0..<5 {
            let run = try store.beginAgentRun(conversationId: first.run.conversationId, text: String(repeating: "history ", count: 800))
            _ = try assemble(store, run, [])
            try finish(store, run)
            runs.append(run)
        }
        let next = try store.beginAgentRun(conversationId: first.run.conversationId, text: "continue")
        #expect(try store.contextCompactionPlan(next) == nil) // Warm prefix stays intact.
        let plan = try #require(try store.contextCompactionPlan(next, now: Date().addingTimeInterval(1900)))
        #expect(plan.input.contains(first.run.userMessageId.description))
        #expect(!plan.input.contains(runs.last!.run.userMessageId.description))
        let before = try store.agentTranscript(conversationId: first.run.conversationId).count
        let compacted = try store.prepareContext(next, configurationKey: "config", systemPrompt: "fixed rules",
            compaction: ContextCompaction(plan: plan, summary: "Remember the original goal."), middleware: [])
        #expect(compacted.sessionId != plan.sessionId)
        #expect(!compacted.snapshot.entries.contains { $0.id == first.run.userMessageId.description })
        #expect(compacted.snapshot.entries.contains { $0.id == runs.last!.run.userMessageId.description })
        #expect(compacted.snapshot.entries.first?.message.text.contains("Remember the original goal.") == true)
        #expect(try store.agentTranscript(conversationId: first.run.conversationId).count == before)
        #expect(try store.writer.read { try Message.filter(Column("role") == "user").fetchCount($0) } == 7)
        try store.finishAgentRun(conversationId: next.run.conversationId, runId: next.run.id, status: .failed)
        let resumed = try #require(try store.resumeAgentRun(runId: next.run.id))
        #expect(try store.contextCompactionPlan(resumed, now: Date().addingTimeInterval(4000)) == nil)
        let recovered = try assemble(store, resumed, [])
        #expect(recovered.snapshot.entries == compacted.snapshot.entries)
        try finish(store, resumed)
        let changed = try store.beginAgentRun(conversationId: first.run.conversationId, text: "new config")
        let rotated = try assemble(store, changed, [], key: "changed")
        #expect(rotated.snapshot.entries.first?.message.text.contains("Remember the original goal.") == true)
        #expect(!rotated.snapshot.entries.contains { $0.id == first.run.userMessageId.description })
    }

    @Test func hardLimitCompactsAndUnsentFailureCanRetryWithoutCuttingTools() throws {
        let store = try LedgerStore.inMemory()
        let first = try start(store)
        _ = try assemble(store, first, [])
        try finish(store, first)
        for _ in 0..<4 {
            let run = try store.beginAgentRun(conversationId: first.run.conversationId, text: String(repeating: "x", count: 30_000))
            _ = try assemble(store, run, [])
            try finish(store, run)
        }
        let next = try store.beginAgentRun(conversationId: first.run.conversationId, text: "next")
        let plan = try #require(try store.contextCompactionPlan(next))
        #expect(throws: AgentStoreError.staleRun) {
            try store.prepareContext(next, configurationKey: "config", systemPrompt: "fixed rules",
                compaction: ContextCompaction(plan: plan, summary: " "), middleware: [])
        }
        try store.finishAgentRun(conversationId: next.run.conversationId, runId: next.run.id, status: .failed)
        let retry = try #require(try store.resumeAgentRun(runId: next.run.id))
        let retryPlan = try #require(try store.contextCompactionPlan(retry))
        #expect(retryPlan.coveredSequence == plan.coveredSequence)
        #expect(throws: AgentStoreError.staleRun) {
            try store.prepareContext(retry, configurationKey: "config", systemPrompt: "fixed rules",
                compaction: ContextCompaction(plan: plan, summary: "stale"), middleware: [])
        }
        _ = try store.prepareContext(retry, configurationKey: "config", systemPrompt: "fixed rules",
            compaction: ContextCompaction(plan: retryPlan, summary: "completed history"), middleware: [])
        try store.checkpointAgentMessage(conversationId: retry.run.conversationId, runId: retry.run.id, id: retry.run.id.description + ":1",
            payload: #"{"role":"assistant","content":[{"type":"toolCall","id":"call-compact","name":"unknown","arguments":{}}],"stopReason":"toolUse","api":"openai-completions","provider":"openai","model":"test","timestamp":1}"#)
        #expect(try store.contextCompactionPlan(retry) == nil)
    }

}
