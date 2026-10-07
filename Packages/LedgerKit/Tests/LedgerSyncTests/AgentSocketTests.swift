import Foundation
import LedgerDomain
@testable import LedgerSync
import Testing

private let form = try! JSONSerialization.data(withJSONObject: ["type": "ledgerForm.start", "text": "去冲绳"])

@Test func aLedgerFormStreamsItsDraftsUntilItSettles() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        guard frame["type"] as? String == "ledgerForm.start", let requestId = frame["requestId"] else { return }
        connection.push(["type": "ledgerForm.event", "requestId": requestId, "event": ["type": "ledger_draft"]])
        connection.push(["type": "ledgerForm.settled", "requestId": requestId, "result": ["status": "complete"]])
    }
    var seen: [String] = []
    for try await frame in try await server.socket().ledgerForm(form) { seen.append(frame.type) }
    #expect(seen == ["ledgerForm.event", "ledgerForm.settled"])
}

@Test func serverErrorsAndRefusedSocketsFailTheForm() async throws {
    let server = FakeAgentServer()
    server.script = { frame, connection in
        connection.push(["type": "error", "requestId": frame["requestId"]!, "code": "quotaExceeded", "message": "used up", "plan": "free", "resetsAt": 1_792_000_000_000])
    }
    await #expect(throws: AgentSocketError.server(code: "quotaExceeded", message: "used up", plan: "free", resetsAt: 1_792_000_000_000)) {
        for try await _ in try await server.socket().ledgerForm(form) {}
    }
    server.refuse = AgentSocketError.closed(4403)
    await #expect(throws: AgentSocketError.closed(4403)) {
        for try await _ in try await server.socket().ledgerForm(form) {}
    }
}

@Test func aDroppedConnectionFailsTheFormInsteadOfReplayingIt() async throws {
    let server = FakeAgentServer()
    server.dropOnConnect = true
    await #expect(throws: AgentSocketError.offline) {
        for try await _ in try await server.socket().ledgerForm(form) {}
    }
}
