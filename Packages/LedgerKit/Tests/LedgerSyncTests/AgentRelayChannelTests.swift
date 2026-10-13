import AgentClient
import CryptoKit
import Foundation
import LedgerAgent
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Testing

private func user(_ content: Any) -> [String: Any] { ["role": "user", "content": content, "timestamp": 1] }
private func assistant(_ text: String) -> [String: Any] { ["role": "assistant", "content": [["type": "text", "text": text]], "timestamp": 2] }

private func body(_ conversation: String, _ messages: [[String: Any]], kind: String = "turn", system: String = "system") throws -> Data {
    let prompt: [String: Any] = ["role": "system", "content": system, "toolsAdded": [["name": "t", "description": "d", "parameters": [String: Any]()]], "timestamp": 0]
    return try JSONSerialization.data(withJSONObject: [
        "runId": "1", "conversationId": conversation, "turnId": "2", "timeZone": "UTC", "kind": kind, "maxTokens": 128,
        "context": ["messages": [prompt] + messages],
    ])
}

private func text(_ response: ModelRelayResponse) async throws -> String {
    var data = Data()
    for try await chunk in response.chunks { data.append(chunk) }
    return String(decoding: data, as: UTF8.self)
}

private func messages(_ frame: [String: Any]) -> [[String: Any]] {
    ((frame["request"] as! [String: Any])["context"] as! [String: Any])["messages"] as! [[String: Any]]
}

private struct Agent {
    let relay: FakeRelay
    let device: SyncDevice
    let channel: AgentRelayChannel
    let conversation = EntityID().description

    init(firstFrameTimeout: Duration = .seconds(15)) async throws {
        relay = FakeRelay()
        let store = try LedgerStore.inMemory()
        relay.bind(store.actorId, to: "alice")
        let device = try await SyncDevice(relay, store: store)
        _ = await eventually { await device.engine.connection == .online }
        self.device = device
        channel = AgentRelayChannel(engine: device.engine, client: device.client, firstFrameTimeout: firstFrameTimeout)
    }

    func ask(_ messages: [[String: Any]], kind: String = "turn", system: String = "system") async throws -> String {
        let response = try await channel.open(try body(conversation, messages, kind: kind, system: system))
        #expect(response.status == 200)
        return try await text(response)
    }
}

struct AgentRelayChannelTests {
    @Test func sendsTheWholeContextFirstThenOnlyWhatWasAppended() async throws {
        let agent = try await Agent()
        let first = try await agent.ask([user("A")])
        #expect(first.hasPrefix("data: {") && first.contains(#""type":"done""#))
        _ = try await agent.ask([user("A"), assistant("a"), user("B")])
        let frames = agent.relay.sentAgentFrames
        #expect(frames.count == 2)
        #expect(frames[0]["base"] == nil && messages(frames[0]).count == 2)
        let base = try #require(frames[1]["base"] as? [String: Any])
        #expect(base["count"] as? Int == 2)
        #expect(base["digest"] as? String == frames[0]["head"] as? String)
        #expect(messages(frames[1]).map { $0["role"] as? String } == ["assistant", "user"])
        let context = { (frame: [String: Any]) in ((frame["request"] as! [String: Any])["context"] as! [String: Any]).keys.sorted() }
        #expect(context(frames[0]) == ["messages"])
        #expect(context(frames[1]) == ["messages"])
        #expect(frames[1]["head"] as? String != frames[0]["head"] as? String)
    }

    @Test func aChangedPrefixSendsTheWholeContextAgain() async throws {
        let agent = try await Agent()
        _ = try await agent.ask([user("A")])
        _ = try await agent.ask([user("summary of A"), assistant("a"), user("B")])
        let frames = agent.relay.sentAgentFrames
        #expect(frames[1]["base"] == nil && messages(frames[1]).count == 4)
    }

    @Test func aChangedSystemPromptSendsTheWholeContextAgain() async throws {
        let agent = try await Agent()
        _ = try await agent.ask([user("A")])
        _ = try await agent.ask([user("A"), assistant("a"), user("B")], system: "another system")
        let frames = agent.relay.sentAgentFrames
        #expect(frames[1]["base"] == nil && messages(frames[1]).count == 4)
    }

    @Test func onlyChatTurnsSendDeltas() async throws {
        let agent = try await Agent()
        _ = try await agent.ask([user("A")], kind: "compaction")
        _ = try await agent.ask([user("A"), assistant("a"), user("B")])
        #expect(agent.relay.sentAgentFrames[1]["base"] == nil)
    }

    @Test func aReconnectSendsTheWholeContextAgain() async throws {
        let agent = try await Agent()
        _ = try await agent.ask([user("A")])
        agent.relay.dropSockets()
        #expect(await agent.device.reconnect())
        _ = try await agent.ask([user("A"), assistant("a"), user("B")])
        #expect(agent.relay.sentAgentFrames[1]["base"] == nil)
    }

    @Test func aContextMissResendsTheWholeContextOnce() async throws {
        let agent = try await Agent()
        _ = try await agent.ask([user("A")])
        agent.relay.scriptAgent(FakeRelay.agentError(409, ["error": ["code": "AGENT_CONTEXT_MISS", "message": "Resend context"]]))
        let reply = try await agent.ask([user("A"), assistant("a"), user("B")])
        #expect(reply.contains(#""type":"done""#))
        let frames = agent.relay.sentAgentFrames
        #expect(frames.count == 3)
        #expect(frames[1]["base"] != nil)
        #expect(frames[2]["base"] == nil && messages(frames[2]).count == 4)
    }

    @Test func imagesGoUpAsBlobsAndTravelAsReferences() async throws {
        let agent = try await Agent()
        let photo = Data("jpeg bytes".utf8)
        let sha = SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined()
        let message = user([["type": "text", "text": "这张"], ["type": "image", "mimeType": "image/jpeg", "imageId": "9", "data": photo.base64EncodedString()]])
        _ = try await agent.ask([message])
        #expect(agent.relay.withState { $0.chatBlobs["alice/\(sha)"]?.data } == photo)
        let block = try #require((messages(agent.relay.sentAgentFrames[0])[1]["content"] as? [[String: Any]])?.last)
        #expect(block["sha256"] as? String == sha && block["data"] == nil && block["imageId"] as? String == "9")
        _ = try await agent.ask([message, assistant("a"), user("B")])
        #expect(agent.relay.withState { $0.requests.filter { $0.hasSuffix("blobs/missing") }.count } == 1)
    }

    @Test func aMissingBlobIsUploadedAgainBeforeTheResend() async throws {
        let agent = try await Agent()
        let photo = Data("jpeg bytes".utf8)
        let sha = SHA256.hash(data: photo).map { String(format: "%02x", $0) }.joined()
        let message = user([["type": "image", "mimeType": "image/jpeg", "data": photo.base64EncodedString()]])
        _ = try await agent.ask([message])
        agent.relay.withState { $0.chatBlobs = [:] }
        agent.relay.scriptAgent(FakeRelay.agentError(409, ["error": ["code": "AGENT_BLOB_MISSING", "message": "Upload photo", "details": ["sha256": sha]]]))
        let reply = try await agent.ask([message, assistant("ok"), user("B")])
        #expect(reply.contains(#""type":"done""#))
        #expect(agent.relay.withState { $0.chatBlobs["alice/\(sha)"]?.data } == photo)
        #expect(agent.relay.sentAgentFrames.count == 3)
    }

    @Test func aRefusalReachesTheCallerAsItsHTTPStatus() async throws {
        let agent = try await Agent()
        agent.relay.scriptAgent(FakeRelay.agentError(402, ["error": ["code": "AI_QUOTA_EXCEEDED", "message": "Quota exhausted", "details": ["plan": "pro", "resetsAt": 1_800_000_000_000]]]))
        let response = try await agent.channel.open(try body(agent.conversation, [user("A")]))
        #expect(response.status == 402)
        let json = try JSONSerialization.jsonObject(with: Data(try await text(response).utf8)) as? [String: Any]
        let error = try JSONDecoder().decode(RelayErrorEnvelope.self, from: JSONSerialization.data(withJSONObject: json ?? [:])).error
        #expect(error.code == "AI_QUOTA_EXCEEDED")
        #expect(error.details?.plan == "pro" && error.details?.resetsAt == 1_800_000_000_000)
    }

    @Test func agentFramesIgnoreASyncCooldown() async throws {
        let agent = try await Agent()
        agent.relay.injectSocketError(code: "RATE_LIMITED", retryAfter: 30)
        _ = await eventually { await agent.device.engine.cooldownUntil != nil }
        let reply = try await agent.ask([user("A")])
        #expect(reply.contains(#""type":"done""#))
    }

    @Test func aDroppedSocketEndsTheStreamWithANetworkError() async throws {
        let agent = try await Agent()
        agent.relay.scriptAgent { _ in [FakeRelay.agentStart] }
        let response = try await agent.channel.open(try body(agent.conversation, [user("A")]))
        var chunks = response.chunks.makeAsyncIterator()
        #expect(try await chunks.next() != nil)
        agent.relay.dropSockets()
        await #expect(throws: URLError.self) { while try await chunks.next() != nil {} }
    }

    @Test func aRelayThatNeverAnswersTimesOutAndDropsTheStream() async throws {
        let agent = try await Agent(firstFrameTimeout: .milliseconds(200))
        agent.relay.scriptAgent { _ in [] }
        await #expect(throws: URLError(.timedOut)) { _ = try await agent.channel.open(try body(agent.conversation, [user("A")])) }
        let streamId = try #require(agent.relay.sentAgentFrames.first?["streamId"] as? String)
        #expect(await eventually { agent.relay.withState { $0.agentCancels } == [streamId] })
    }

    @Test func cancellingTheStreamTellsTheRelay() async throws {
        let agent = try await Agent()
        agent.relay.scriptAgent { _ in [FakeRelay.agentStart] }
        let response = try await agent.channel.open(try body(agent.conversation, [user("A")]))
        let reader = Task { for try await _ in response.chunks {} }
        reader.cancel()
        let streamId = try #require(agent.relay.sentAgentFrames.first?["streamId"] as? String)
        #expect(await eventually { agent.relay.withState { $0.agentCancels } == [streamId] })
    }

    @Test func openingWhileDisconnectedReconnectsWithoutWaitingForTheBackoff() async throws {
        let agent = try await Agent()
        agent.relay.withState { $0.offline = true }
        agent.relay.dropSockets()
        _ = await eventually { await agent.device.engine.connection == .disconnected }
        agent.relay.withState { $0.offline = false }
        let reply = try await agent.ask([user("A")])
        #expect(reply.contains(#""type":"done""#))
    }

    @Test func anUnreadReplyDoesNotHoldBackSyncMessages() async throws {
        let agent = try await Agent()
        let seen = Flag()
        await agent.device.engine.onCompanionLocation { _ in seen.set() }
        let deltas = (0..<200).map { index in ("agent.event", ["event": ["type": "text_delta", "contentIndex": 0, "delta": "\(index)"]] as [String: Any]) }
        agent.relay.scriptAgent { _ in [FakeRelay.agentStart] + deltas }
        let response = try await agent.channel.open(try body(agent.conversation, [user("A")]))
        agent.relay.deliverToSockets("location", ["ledgerId": EntityID().description, "deviceId": EntityID().description])
        #expect(await eventually { seen.value })
        _ = response
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var raised = false
    var value: Bool { lock.withLock { raised } }
    func set() { lock.withLock { raised = true } }
}
