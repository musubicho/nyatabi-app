import AgentClient
import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
@testable import LedgerSync
import Testing

func executionState(runId: String, actorId: String = "1", phase: String = "waitingForSync", owner: String = "server") -> [String: Any] {
    ["runId": runId, "actorId": actorId, "owner": owner, "phase": phase, "epoch": 2,
     "leaseExpiresAt": Date().timeIntervalSince1970 * 1000 + 45_000,
     "checkpointSeq": 0, "requirementRevision": 0, "missing": []]
}

private func configuration(runId: String, store: LedgerStore, conversationId: String, phase: String, owner: String) throws -> [String: Any] {
    let model = AgentModel(id: "test", api: .anthropic, baseURL: URL(string: "https://model.invalid")!)
    return ["state": executionState(runId: runId, actorId: store.actorId.description, phase: phase, owner: owner),
            "conversationId": conversationId, "recover": false, "memoryEnabled": false,
            "scope": ["kind": "home"],
            "env": try JSONSerialization.jsonObject(with: JSONEncoder().encode(HarnessEnvironment(actorId: store.actorId.description))),
            "model": try JSONSerialization.jsonObject(with: JSONEncoder().encode(model))]
}

@MainActor @Test func unreadableLocalDataFinishesTheRunInsteadOfHandingOffAnEmptyManifest() async throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    try await store.writer.write { try $0.execute(sql: "UPDATE ledger SET name = 'Unlogged change' WHERE id = ?", arguments: [ledger.id]) }
    let relay = FakeRelay(), server = FakeAgentServer()
    let client = makeClient(relay, actorId: store.actorId)
    let socket = server.socket()
    let runId = EntityID().description
    let config = try configuration(runId: runId, store: store, conversationId: EntityID().description, phase: "clientRunning", owner: "client")
    server.script = { frame, connection in
        connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId, "value": [:]])
    }
    try CloudExecution.start(JSONSerialization.data(withJSONObject: config), store: store, relay: client, socket: socket, token: "test",
                             requestLocation: { UserLocationContext(status: .unavailable) })
    try await waitUntil { server.connections.flatMap(\.sent).contains { ["finish", "handoff"].contains($0["operation"] as? String ?? "") } }
    let commands = server.connections.flatMap(\.sent)
    #expect(!commands.contains { $0["operation"] as? String == "handoff" })
    let finish = try #require(commands.first { $0["operation"] as? String == "finish" })
    #expect((finish["input"] as? [String: String])?["status"] == "failed")
    #expect((finish["input"] as? [String: String])?["error"] == "localDataUnavailable")
}

@MainActor @Test(arguments: [false, true]) func aWaitingHomeRunUploadsItsDependenciesAndResumesTheSameRun(hasLedger: Bool) async throws {
    let store = try LedgerStore.inMemory()
    let ledgerId = hasLedger ? try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice").ledger.id : nil
    let relay = FakeRelay(), server = FakeAgentServer()
    let client = makeClient(relay, actorId: store.actorId)
    let socket = server.socket()
    let engine = SyncEngine(store: store, client: client)
    let runId = EntityID().description
    let config = try configuration(runId: runId, store: store, conversationId: EntityID().description, phase: "waitingForSync", owner: "server")
    server.script = { frame, connection in
        let value: [String: Any] = frame["operation"] as? String == "state" ? config : [:]
        connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId, "value": value])
    }
    let requirements = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8)).requirements
    try await CloudExecution.resume(runId: runId, store: store, socket: socket, sync: engine)
    #expect(try store.checkUploaded(requirements))
    if let ledgerId { #expect(try store.syncLedgers().contains { $0.ledgerId == ledgerId && $0.state == .active }) }
    else { #expect(try store.syncLedgers().isEmpty) }
    let commands = server.connections.flatMap(\.sent)
    #expect(commands.compactMap { $0["operation"] as? String } == ["state", "supply", "resume"])
    #expect(commands.allSatisfy { $0["runId"] as? String == runId })
}

@MainActor @Test func concurrentForegroundRecoverySharesFailureInsteadOfReportingFalseSuccess() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let client = makeClient(relay, actorId: store.actorId)
    let socket = server.socket()
    let sync = SyncEngine(store: store, client: client)
    let runId = EntityID().description
    let config = try configuration(runId: runId, store: store, conversationId: EntityID().description, phase: "waitingForSync", owner: "server")
    relay.withState { $0.offline = true }
    var completed = 0
    var failures = 0
    func recover() async {
        do { try await CloudExecution.resume(runId: runId, store: store, socket: socket, sync: sync) }
        catch { failures += 1 }
        completed += 1
    }
    let first = Task { await recover() }
    try await waitUntil { server.connections.first?.sent.isEmpty == false }
    let second = Task { await recover() }
    try await Task.sleep(for: .milliseconds(20))
    #expect(completed == 0)
    let connection = try #require(server.connections.first)
    #expect(connection.sent.count == 1)
    let request = try #require(connection.sent.first)
    connection.push(["type": "run.reply", "requestId": request["requestId"]!, "runId": runId, "value": config])
    await first.value
    await second.value
    #expect(completed == 2 && failures == 2)

    relay.withState { $0.offline = false }
    server.script = { frame, connection in
        connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId,
                         "value": frame["operation"] as? String == "state" ? config : [:]])
    }
    try await CloudExecution.resume(runId: runId, store: store, socket: socket, sync: sync)
    let requirements = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8)).requirements
    #expect(try store.checkUploaded(requirements))
}
