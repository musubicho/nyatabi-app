import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private func enabled(capacity: Int = 1000) -> SyncInspector {
    let inspector = SyncInspector(capacity: capacity)
    inspector.isEnabled = true
    return inspector
}

struct SyncInspectorTests {
    @Test func keepsOnlyTheLatestEntries() throws {
        let inspector = enabled(capacity: 5)
        for seq in 1...8 { _ = try inspector.encode(.chatAck(seq: Int64(seq))) }
        let entries = inspector.entries()
        #expect(entries.map(\.summary) == (4...8).map { "seq \($0)" })
        #expect(inspector.state.withLock { $0.counts.sent } == 8)
    }

    @Test func capturesNothingWhileDisabledOrPaused() throws {
        let inspector = SyncInspector()
        _ = try inspector.encode(.chatAck(seq: 1))
        _ = try inspector.decode(#"{"type":"ready"}"#)
        #expect(inspector.entries().isEmpty)
        inspector.isEnabled = true
        inspector.isPaused = true
        _ = try inspector.encode(.chatAck(seq: 2))
        #expect(inspector.entries().isEmpty)
        inspector.isPaused = false
        _ = try inspector.encode(.chatAck(seq: 3))
        #expect(inspector.entries().count == 1)
        inspector.isEnabled = false
        #expect(inspector.entries().isEmpty)
    }

    @Test func pairsAPushWithItsAck() throws {
        let inspector = enabled()
        let ledgerId = EntityID()
        let action = SyncAction(id: "a1", ledgerId: ledgerId, entity: .participant, entityId: EntityID(), payload: "{}", actorId: EntityID(), serverSeq: nil)
        _ = try inspector.encode(.push(msgId: "m1", restore: false, actions: [action]))
        _ = try inspector.decode(#"{"type":"ack","msgId":"other","accepted":[]}"#)
        _ = try inspector.decode(#"{"type":"ack","msgId":"m1","accepted":[{"id":"a1","seq":7}]}"#)
        let entries = inspector.entries()
        let push = try #require(entries.first { $0.type == "push" })
        let ack = try #require(entries.last)
        #expect(push.reply == ack.id)
        #expect(ack.request == push.id)
        #expect(ack.milliseconds != nil)
        #expect(ack.summary == "msg m1 · 1 accepted · seq 7")
        #expect(entries[1].request == nil)
    }

    @Test func foldsAnAgentStreamIntoOneEntry() throws {
        let inspector = enabled()
        _ = try inspector.encode(.agentModel(streamId: "s1", delta: true, messages: 2, text: #"{"type":"agent.model","streamId":"s1"}"#))
        _ = try inspector.decode(#"{"type":"agent.event","streamId":"s1","event":{"type":"start"}}"#)
        _ = try inspector.decode(#"{"type":"agent.event","streamId":"s1","event":{"type":"text_delta","delta":"hi"}}"#)
        _ = try inspector.decode(#"{"type":"ping"}"#)
        _ = try inspector.decode(#"{"type":"agent.event","streamId":"s1","event":{"type":"done"}}"#)
        let entries = inspector.entries()
        #expect(entries.map(\.type) == ["agent.model", "agent.stream", "ping"])
        #expect(entries[0].summary == "delta · 2 messages")
        #expect(entries[1].summary.hasPrefix("s1 · 3 frames · done"))
    }

    @Test func recordsFramesThatFailToDecodeAsErrors() throws {
        let inspector = enabled()
        #expect(throws: (any Error).self) { try inspector.decode(#"{"type":"ack"}"#) }
        #expect(throws: (any Error).self) { try inspector.decode("not json") }
        let entries = inspector.entries()
        #expect(entries.map(\.type) == ["ack", "invalid"])
        #expect(entries.allSatisfy { $0.isError && $0.kind == .received })
        #expect(entries.last?.text == "not json")
    }

    @Test func truncatesLongFrames() throws {
        let inspector = enabled()
        let text = #"{"type":"future","pad":""# + String(repeating: "x", count: 70_000) + #""}"#
        #expect(try inspector.decode(text) == nil)
        let entry = try #require(inspector.entries().first)
        let stored = try #require(entry.text)
        #expect(entry.size == text.utf8.count)
        #expect(stored.hasPrefix(String(text.prefix(SyncInspector.textLimit))))
        #expect(stored.hasSuffix("[truncated \(text.utf8.count - SyncInspector.textLimit) bytes]"))
        #expect(entry.summary == "ignored")
    }

    @MainActor @Test func attributesEntriesToTheScreenOnTopWhenPublished() throws {
        let inspector = enabled()
        inspector.configure(screen: { "Ledger" }, ledgerName: { _ in "Osaka" })
        _ = try inspector.encode(.fetch(ledgerId: EntityID(), after: 3, limit: nil))
        inspector.publish()
        #expect(inspector.feed.entries.map(\.screen) == ["Ledger"])
        #expect(inspector.feed.entries.first?.summary == "Osaka · after 3")
        #expect(inspector.feed.counts.sent == 1)
    }
}
