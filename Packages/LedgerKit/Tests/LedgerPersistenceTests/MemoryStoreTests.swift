import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> Data { try JSONSerialization.data(withJSONObject: value) }

private func input(_ text: String, sentAt: Double, participants: [[String: String]] = [], subjects: [[String: Any]] = [["participantId": NSNull(), "fact": true, "retract": false]]) -> [String: Any] {
    ["text": text, "assistantText": "", "sentAt": sentAt, "participants": participants, "subjects": subjects]
}

private func add(_ text: String, evidence: String, feature: String = "diet.allergy", subject: String? = nil, ledgerId: String? = nil,
                 lifetime: String = "long", source: String = "stated", expiresAt: Double? = nil) -> [String: Any] {
    ["op": "add", "subjectParticipantId": subject ?? NSNull(), "ledgerId": ledgerId ?? NSNull(), "feature": feature, "lifetime": lifetime,
     "source": source, "expiresAt": expiresAt ?? NSNull(), "text": text, "evidence": evidence]
}

private final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
}

struct MemoryStoreTests {
    private let clock = Clock()
    private var ms: Double { clock.now.timeIntervalSince1970 * 1000 }

    private func makeStore() throws -> LedgerStore {
        let clock = clock
        return try LedgerStore.inMemory(clock: { clock.now })
    }

    private func learn(_ store: LedgerStore, _ runId: String, ledgerId: String? = nil, text: String, ops: [[String: Any]],
                       participants: [[String: String]] = []) throws {
        try store.queueMemoryJob(runId: runId, ledgerId: ledgerId, input: json(input(text, sentAt: ms, participants: participants)))
        clock.now += 1
        try store.completeMemoryJob(runId: runId, ops: ops)
    }

    @Test func opsAddUpdateAndDeleteAsNewVersions() throws {
        let store = try makeStore()
        try learn(store, "1", text: "I'm allergic to peanuts", ops: [add("Allergic to peanuts", evidence: "allergic to peanuts")])
        let added = try #require(try store.memories(ledgerId: nil).first)
        #expect(added.version == 1 && added.observations == 1 && added.text == "Allergic to peanuts" && added.mine && !added.deleted)

        // A duplicate add is dropped, a reinforce counts another mention.
        try learn(store, "2", text: "Remember: allergic to peanuts", ops: [add("Allergic to peanuts", evidence: "allergic to peanuts"),
                                                                           ["op": "reinforce", "id": added.id, "evidence": "allergic to peanuts"]])
        try learn(store, "3", text: "Actually it's tree nuts, not peanuts", ops: [["op": "update", "id": added.id, "text": "Allergic to tree nuts",
                                                                                 "evidence": "it's tree nuts", "source": NSNull()]])
        let updated = try #require(try store.memories(ledgerId: nil).first)
        #expect(try store.memories(ledgerId: nil).count == 1)
        #expect(updated.id == added.id && updated.version == 3 && updated.text == "Allergic to tree nuts" && updated.observations == 2)
        #expect(Set(try store.memorySources(id: added.id).map(\.evidence)) == ["allergic to peanuts", "it's tree nuts"])

        try learn(store, "4", text: "I'm no longer allergic", ops: [["op": "delete", "id": added.id, "evidence": "no longer allergic"]])
        let deleted = try #require(try store.memories(ledgerId: nil).first)
        #expect(deleted.version == 4 && deleted.deleted && deleted.text == "Allergic to tree nuts")
        #expect(try store.memoryList().isEmpty)
    }

    @Test func invalidOpsRejectTheWholeJob() throws {
        let store = try makeStore()
        try store.queueMemoryJob(runId: "1", ledgerId: nil, input: json(input("I'm vegan", sentAt: ms)))
        #expect(throws: (any Error).self) { try store.completeMemoryJob(runId: "1", ops: [add("Vegan", evidence: "a paraphrase", feature: "diet.restriction")]) }
        #expect(throws: (any Error).self) { try store.completeMemoryJob(runId: "1", ops: [add("Vegan", evidence: "vegan", feature: "diet.restriction", source: "inferred")]) }
        #expect(throws: (any Error).self) { try store.completeMemoryJob(runId: "1", ops: [add("Vegan", evidence: "vegan", feature: "made.up")]) }
        #expect(throws: (any Error).self) { try store.completeMemoryJob(runId: "unknown", ops: []) }
        #expect(try store.memories(ledgerId: nil).isEmpty)
        #expect(try store.nextMemoryJob()?["runId"] as? String == "1")
    }

    @Test func visibleMemoriesForALedgerAndExpiry() throws {
        let store = try makeStore()
        let (a, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
        let (b, _) = try store.createLedger(name: "Osaka", currency: "JPY", myName: "Alice")
        let bob = EntityID().description
        let people = [["id": bob, "name": "Bob"]]
        try learn(store, "1", text: "I'm vegan", ops: [add("Vegan", evidence: "vegan", feature: "diet.restriction")])
        try learn(store, "2", ledgerId: a.id.description, text: "On this trip I want a ryokan; Bob is allergic to shrimp", ops: [
            add("Wants a ryokan this trip", evidence: "I want a ryokan", feature: "travel.lodging", ledgerId: a.id.description, lifetime: "trip"),
            add("Allergic to shrimp", evidence: "Bob is allergic to shrimp", subject: bob, ledgerId: a.id.description),
        ], participants: people)
        try learn(store, "3", ledgerId: b.id.description, text: "Bob is allergic to crab", ops: [
            add("Allergic to crab", evidence: "Bob is allergic to crab", subject: bob, ledgerId: b.id.description),
        ], participants: people)
        try learn(store, "4", text: "My knee hurts this week", ops: [
            add("Sore knee", evidence: "My knee hurts", feature: "profile.health", lifetime: "recent", expiresAt: ms + 7 * 86_400_000),
        ])

        #expect(Set(try store.memories(ledgerId: nil).map(\.text)) == ["Vegan", "Sore knee"])
        #expect(Set(try store.memories(ledgerId: a.id.description).map(\.text)) == ["Vegan", "Sore knee", "Wants a ryokan this trip", "Allergic to shrimp"])
        #expect(Set(try store.memories(ledgerId: b.id.description).map(\.text)) == ["Vegan", "Sore knee", "Allergic to crab"])
        #expect(try store.memoryList().count == 5)
        clock.now += 8 * 86_400
        #expect(!(try store.memoryList().map(\.text)).contains("Sore knee"))
        #expect(try store.memories(ledgerId: nil).contains { $0.text == "Sore knee" })
    }

    @Test func jobQueueOrderAndCompleteFailSkip() throws {
        let store = try makeStore()
        try store.queueMemoryJob(runId: "b", ledgerId: nil, input: json(input("first", sentAt: ms)))
        clock.now += 1
        try store.queueMemoryJob(runId: "a", ledgerId: nil, input: json(input("second", sentAt: ms)))
        try store.queueMemoryJob(runId: "b", ledgerId: nil, input: json(input("again", sentAt: ms)))
        #expect(try store.writer.read(LedgerStore.pendingMemoryJobCount) == 2)
        let first = try #require(try store.nextMemoryJob())
        #expect(first["runId"] as? String == "b" && first["text"] as? String == "first" && first["ledgerId"] is NSNull)

        for _ in 0..<3 {
            #expect(try store.nextMemoryJob()?["runId"] as? String == "b")
            try store.failMemoryJob(runId: "b", error: "jev 500")
        }
        #expect(try store.nextMemoryJob()?["runId"] as? String == "a")
        try store.skipMemoryJob(runId: "a")
        #expect(try store.nextMemoryJob() == nil)
        #expect(try store.writer.read(LedgerStore.pendingMemoryJobCount) == 0)

        try store.queueMemoryJobs(json([["runId": "g", "ledgerId": NSNull()].merging(input("group", sentAt: ms)) { $1 }]))
        try store.completeMemoryJob(runId: "g", ops: [])
        try store.completeMemoryJob(runId: "g", ops: [])
        #expect(try store.nextMemoryJob() == nil)
    }

    @Test func editsWriteVersionsAndNoticesReachTheChat() throws {
        let store = try makeStore()
        let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
        let conversation = try store.openConversation(ledgerId: ledger.id).id
        let run = try store.beginAgentRun(conversationId: conversation, text: "I like spicy food").run
        try store.queueMemoryJob(runId: run.id.description, ledgerId: ledger.id.description, input: json(input("I like spicy food", sentAt: ms)))
        try store.completeMemoryJob(runId: run.id.description, ops: [add("Likes spicy food", evidence: "spicy food", feature: "diet.taste", source: "inferred")])
        try store.deliverMemoryNotices()
        try store.deliverMemoryNotices()
        let notices = try store.writer.read { try Message.filter(Column("kind") == MessageKind.memoryWritten.rawValue).fetchAll($0) }
        #expect(notices.count == 1 && notices.first?.agentRunId == run.id && notices.first?.payload?.contains("Likes spicy food") == true)

        let id = try #require(try store.memoryList().first).id
        try store.confirmMemory(id: id)
        try store.rewriteMemory(id: id, text: "  Loves very spicy food ")
        #expect(throws: MemoryEditError.invalid) { try store.rewriteMemory(id: id, text: " ") }
        try store.forgetMemory(id: id)
        #expect(throws: MemoryEditError.notFound) { try store.forgetMemory(id: id) }
        try store.restoreMemory(id: id)
        let memory = try #require(try store.memoryList().first)
        #expect(memory.version == 5 && memory.source == "stated" && memory.text == "Loves very spicy food" && !memory.deleted)
        #expect(try store.memorySources(id: id).map(\.evidence) == ["spicy food"])
    }

    @Test func importKeepsTheHigherVersion() throws {
        let store = try makeStore()
        try learn(store, "1", text: "I'm vegan", ops: [add("Vegan", evidence: "vegan", feature: "diet.restriction")])
        let local = try #require(try store.memories(ledgerId: nil).first)
        let exported: [String: Any] = ["memories": [
            ["id": local.id, "version": 1, "text": "Old", "feature": "diet.restriction", "lifetime": "long", "source": "stated", "observations": 1,
             "deleted": false, "expiresAt": NSNull(), "ledgerId": NSNull(), "subjectParticipantId": NSNull(), "sourceLedgerId": NSNull(),
             "sourceMessageId": NSNull(), "evidence": "", "createdAt": 1, "recordedAt": 1, "writerName": NSNull(), "mine": true, "sources": []],
            ["id": "cloud-1", "version": 3, "text": "Halal", "feature": "diet.restriction", "lifetime": "long", "source": "stated", "observations": 2,
             "deleted": false, "expiresAt": NSNull(), "ledgerId": NSNull(), "subjectParticipantId": NSNull(), "sourceLedgerId": NSNull(),
             "sourceMessageId": "9", "evidence": "I eat halal", "createdAt": 5, "recordedAt": 2, "writerName": "Alice", "mine": true,
             "sources": [["evidence": "I eat halal", "sourceMessageId": "9", "at": 2, "scope": "home", "ledgerId": NSNull()]]],
        ]]
        try store.importMemories(json(exported))
        try store.importMemories(json(exported))
        let byId = Dictionary(uniqueKeysWithValues: try store.memories(ledgerId: nil).map { ($0.id, $0) })
        #expect(byId[local.id]?.text == "Vegan")
        #expect(byId["cloud-1"]?.version == 3 && byId["cloud-1"]?.recordedAt == 2 && byId["cloud-1"]?.text == "Halal")
        #expect(try store.memorySources(id: "cloud-1").map(\.evidence) == ["I eat halal"])
    }

    @Test func memoryTablesAreBackedUp() throws {
        let store = try makeStore()
        try learn(store, "1", text: "I'm vegan", ops: [add("Vegan", evidence: "vegan", feature: "diet.restriction")])
        var tables: Set<String> = []
        try store.writer.read { db in try BackupRows.forEachSegment(db) { if !$0.rows.isEmpty { tables.insert($0.table) } } }
        #expect(tables.isSuperset(of: ["memory", "memoryJob", "memorySource"]))
    }

    @Test func runMemoryJobsCommitsAMemory() async throws {
        let store = try makeStore()
        try store.queueMemoryJob(runId: "1", ledgerId: nil, input: json(input("I'm allergic to peanuts", sentAt: ms)))
        let jev = { (answers: [String: Any]) in String(decoding: try! json(["answers": answers]), as: UTF8.self) }
        let server = try ScriptedModelServer(replies: [
            jev(["s0_diet_allergy": ["type": "noul", "noul": 0.95]]),
            jev(["s0_diet_allergy__source": ["type": "choice", "choice": "stated", "confidence": 0.9],
                 "s0_diet_allergy__lifetime": ["type": "choice", "choice": "long", "confidence": 0.9]]),
            ScriptedModelServer.say(#"{"ops":[{"op":"add","subject":"self","feature":"diet.allergy","text":"Allergic to peanuts","evidence":"allergic to peanuts"}]}"#),
        ])
        let base = URL(string: "http://127.0.0.1:\(server.port)")!
        let session = try HarnessSession(model: AgentModel(id: "fixture", api: .openAI, baseURL: base.appending(path: "v1")), apiKey: "test-key",
                                         ports: { target, method, arguments in try store.harnessCall(target: target, method: method, arguments: arguments) })
        let result = try await session.runMemoryJobs(jevBaseURL: base, environment: HarnessEnvironment(actorId: store.actorId.description))
        await session.close()
        #expect(result == .complete, "\(result)")
        #expect(server.bodies.first?.contains("User said: I'm allergic to peanuts") == true)
        #expect(try store.memories(ledgerId: nil).map(\.text) == ["Allergic to peanuts"])
        #expect(try store.nextMemoryJob() == nil)
    }
}
