import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

private let runId = EntityID().description

private func collect(_ frames: AsyncStream<ServerFrame>) async -> [String] {
    var seen: [String] = []
    for await frame in frames { seen.append(frame.type == "run.settled" ? "settled" : "\(frame.seq ?? 0):\(frame.event?.text ?? "")") }
    return seen
}

@Test func startsATurnAndStreamsItsEventsInOrder() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start" else { return }
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId, "userMessageId": frame["messageId"]!])
        connection.push(event(runId, 1, ["type": "segment", "messageId": "a", "index": 0, "text": "你"]))
        connection.push(event(runId, 2, ["type": "segment", "messageId": "a", "index": 0, "text": "好"]))
        connection.push(settled(runId, 3))
    }
    let socket = server.socket()
    let (started, frames) = try await socket.startRun(["type": "turn.start", "messageId": "7", "text": "hi"], resendable: true)
    #expect(started.runId?.description == runId && started.userMessageId?.description == "7")
    #expect(await collect(frames) == ["1:你", "2:好", "settled"])
}

@Test func resubscribesFromTheLastSeqAfterADropWithoutRepeatingEvents() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        switch frame["type"] as? String {
        case "turn.start":
            connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
            connection.push(event(runId, 1, ["type": "segment", "messageId": "a", "index": 0, "text": "一"]))
            connection.push(event(runId, 2, ["type": "segment", "messageId": "a", "index": 0, "text": "二"]))
        case "run.subscribe":
            #expect(frame["after"] as? Int == 2)
            connection.push(event(runId, 2, ["type": "segment", "messageId": "a", "index": 0, "text": "二"]))
            connection.push(event(runId, 3, ["type": "segment", "messageId": "a", "index": 0, "text": "三"]))
            connection.push(settled(runId, 4))
        default: break
        }
    }
    let socket = server.socket()
    let (_, frames) = try await socket.startRun(["type": "turn.start", "text": "hi"], resendable: true)
    let collected = Task { await collect(frames) }
    try await waitUntil { server.connections.first?.sent.count == 1 }
    try await Task.sleep(for: .milliseconds(50))
    server.connections[0].drop()
    #expect(await collected.value == ["1:一", "2:二", "3:三", "settled"])
    #expect(server.connections.count == 2)
}

@Test func resendsATurnStartThatNeverGotAnAnswer() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        guard frame["type"] as? String == "turn.start" else { return }
        if server.connections.count == 1 { return connection.drop() }
        connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
        connection.push(settled(runId, 1))
    }
    let socket = server.socket()
    let (started, frames) = try await socket.startRun(["type": "turn.start", "messageId": "9", "text": "hi"], resendable: true)
    #expect(started.runId?.description == runId)
    #expect(await collect(frames) == ["settled"])
    #expect(server.connections.map { $0.sent.first?["messageId"] as? String } == ["9", "9"])
}

@Test func pendingLocationReplaysAtTheSameSeqAndTheReplyReturnsToTheRun() async throws {
    let server = FakeAgentServer()
    let actor = EntityID()
    server.script = { frame, connection in
        switch frame["type"] as? String {
        case "turn.start":
            connection.push(["type": "turn.started", "requestId": frame["requestId"]!, "runId": runId])
            connection.push(event(runId, 1, ["type": "location_request", "toolCallId": "gps", "actorId": actor.description, "expiresAt": Date().timeIntervalSince1970 * 1000 + 45000]))
        case "run.subscribe":
            #expect(frame["after"] as? Int == 1)
            connection.push(event(runId, 1, ["type": "location_request", "toolCallId": "gps", "actorId": actor.description, "expiresAt": Date().timeIntervalSince1970 * 1000 + 45000]))
        case "location.result":
            #expect(frame["runId"] as? String == runId && frame["actorId"] as? String == actor.description)
            #expect((frame["location"] as? [String: Any])?["status"] as? String == "denied")
            connection.push(settled(runId, 2))
        default: break
        }
    }
    let socket = server.socket()
    let (_, frames) = try await socket.startRun(["type": "turn.start", "text": "附近吃什么"], resendable: true)
    var requests = 0
    for await frame in frames {
        if frame.event?.type == "location_request" {
            requests += 1
            if requests == 1 { server.connections[0].drop() }
            else { await socket.respondLocation(runId: EntityID(runId)!, toolCallId: "gps", actorId: actor, location: .init(status: .denied)) }
        }
    }
    #expect(requests == 2)
}

@Test func serverErrorsAndRefusedSocketsFailTheRequest() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        connection.push(["type": "error", "requestId": frame["requestId"]!, "code": "quotaExceeded", "message": "used up", "plan": "free", "resetsAt": 1_792_000_000_000])
    }
    let socket = server.socket()
    await #expect(throws: AgentSocketError.server(code: "quotaExceeded", message: "used up", plan: "free", resetsAt: 1_792_000_000_000)) {
        _ = try await socket.startRun(["type": "turn.start", "text": "hi"], resendable: true)
    }
    server.refuse = AgentSocketError.closed(4403)
    let refused = server.socket()
    await #expect(throws: AgentSocketError.closed(4403)) {
        _ = try await refused.startRun(["type": "turn.start", "text": "hi"], resendable: true)
    }
}

@Test func aSocketThatDropsBeforeAnyFrameNeverReportsConnected() async throws {
    let server = FakeAgentServer()
    server.dropOnConnect = true
    let socket = server.socket()
    let states = await socket.connectionStates()
    let pending = Task { try await socket.startRun(["type": "turn.start", "text": "hi"], resendable: true) }
    let seen = Task { var all: [Bool] = []; for await state in states { all.append(state) }; return all }
    try await Task.sleep(for: .milliseconds(1_500))
    seen.cancel()
    pending.cancel()
    #expect(!(await seen.value).contains(true))
}

@Test func cloudRPCResendsTheSameCommandAfterALostAcknowledgment() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        guard frame["type"] as? String == "run.rpc" else { return }
        if server.connections.count == 1 { return connection.drop() }
        connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId, "value": ["checkpointSeq": 4]])
    }
    let socket = server.socket()
    let result = try await socket.rpc(runId: runId, actorId: "1", operation: "commit", epoch: 1, seq: 4, input: Data("{}".utf8))
    #expect((try JSONSerialization.jsonObject(with: result) as? [String: Int])?["checkpointSeq"] == 4)
    let sent = server.connections.compactMap { $0.sent.first }
    #expect(sent.count == 2)
    #expect(sent[0]["requestId"] as? String == sent[1]["requestId"] as? String)
    #expect(sent[0]["seq"] as? Int == 4 && sent[1]["seq"] as? Int == 4)
}

@Test func cancellingACloudRPCUnblocksItsCaller() async throws {
    let server = FakeAgentServer()
    server.script = { _, _ in }
    let socket = server.socket()
    let pending = Task { try await socket.rpc(runId: runId, actorId: "1", operation: "renew", epoch: 1) }
    try await waitUntil { server.connections.first?.sent.count == 1 }
    pending.cancel()
    await #expect(throws: (any Error).self) { _ = try await pending.value }
}
