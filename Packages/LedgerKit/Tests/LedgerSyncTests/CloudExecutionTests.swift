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
    try CloudExecution.start(JSONSerialization.data(withJSONObject: config), store: store, relay: client, socket: socket,
                             sync: SyncEngine(store: store, client: client), token: "test",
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

private func operations(_ server: FakeAgentServer) -> [String] {
    server.connections.flatMap(\.sent).compactMap { $0["operation"] as? String }
}

private func reply(_ frame: [String: Any], _ connection: FakeAgentConnection, runId: String, value: [String: Any] = [:]) {
    connection.push(["type": "run.reply", "requestId": frame["requestId"]!, "runId": runId, "value": value])
}

private func fail(_ frame: [String: Any], _ connection: FakeAgentConnection, code: String) {
    connection.push(["type": "error", "requestId": frame["requestId"]!, "code": code, "message": code])
}

@MainActor private func startForeground(_ store: LedgerStore, _ relay: FakeRelay, _ server: FakeAgentServer, runId: String,
                                        timing: CloudExecutionTiming) throws {
    let client = makeClient(relay, actorId: store.actorId)
    let config = try configuration(runId: runId, store: store, conversationId: EntityID().description, phase: "clientRunning", owner: "client")
    try CloudExecution.start(JSONSerialization.data(withJSONObject: config), store: store, relay: client, socket: server.socket(),
                             sync: SyncEngine(store: store, client: client), token: "test",
                             requestLocation: { UserLocationContext(status: .unavailable) }, timing: timing)
}

private let fastTiming = CloudExecutionTiming(renewInterval: .milliseconds(20), leaseBudget: .seconds(30), flushTimeout: .seconds(5), handoffWait: .seconds(8))

@MainActor @Test func aSingleFailedRenewKeepsTheRunOnTheDevice() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    var renewals = 0
    server.script = { frame, connection in
        guard frame["operation"] as? String == "renew" else { return }
        renewals += 1
        if renewals == 1 { fail(frame, connection, code: "internal") } else { reply(frame, connection, runId: runId) }
    }
    try startForeground(store, relay, server, runId: runId, timing: fastTiming)
    try await waitUntil { renewals >= 4 }
    #expect(!operations(server).contains("handoff"))
    CloudExecution.cancelLocal(runId: runId)
}

@MainActor @Test func renewalsFailingPastTheLeaseBudgetHandTheRunToTheServer() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    server.script = { frame, connection in
        if frame["operation"] as? String == "renew" { fail(frame, connection, code: "internal") }
    }
    try startForeground(store, relay, server, runId: runId,
                        timing: CloudExecutionTiming(renewInterval: .milliseconds(20), leaseBudget: .milliseconds(200), flushTimeout: .seconds(5), handoffWait: .seconds(8)))
    try await waitUntil { operations(server).contains("handoff") }
}

@MainActor @Test func yieldingUploadsTheDeclaredActionsBeforeHandingOff() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    let requirements = try store.cloudLedgerRead(method: "activeLedgers", arguments: Data("[]".utf8)).requirements
    var uploadedAtHandoff: Bool?
    server.script = { frame, connection in
        switch frame["operation"] as? String {
        case "renew": reply(frame, connection, runId: runId)
        case "handoff":
            uploadedAtHandoff = try? store.checkUploaded(requirements)
            reply(frame, connection, runId: runId)
        default: break
        }
    }
    try startForeground(store, relay, server, runId: runId, timing: fastTiming)
    try await waitUntil { operations(server).contains("commit") }
    await CloudExecution.enteredBackground()
    #expect(uploadedAtHandoff == true)
}

@MainActor @Test func aLedgerRevokedMidRunDoesNotStopTheOthersUploadingBeforeHandoff() async throws {
    let store = try LedgerStore.inMemory()
    try await store.writer.write { try $0.execute(sql: "UPDATE billingAccess SET proExpiresAt = ?", arguments: [Date.distantFuture]) }
    let good = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice").ledger.id
    var revoked: [EntityID] = []
    for name in ["Osaka", "Nara", "Kobe", "Kyushu"] {
        let id = try store.createLedger(name: name, currency: "JPY", myName: "Alice").ledger.id
        try await store.writer.write { try SyncLedger(ledgerId: id, cursor: 0, state: .active, sharedAt: Date()).insert($0) }
        revoked.append(id)
    }
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    let requirements = try store.cloudLedgerRead(method: "ledger", arguments: Data("[\"\(good)\"]".utf8)).requirements
    var uploadedAtHandoff: Bool?
    server.script = { frame, connection in
        switch frame["operation"] as? String {
        case "renew": reply(frame, connection, runId: runId)
        case "handoff":
            uploadedAtHandoff = try? store.checkUploaded(requirements)
            reply(frame, connection, runId: runId)
        default: break
        }
    }
    try startForeground(store, relay, server, runId: runId, timing: fastTiming)
    try await waitUntil { operations(server).contains("commit") }
    try await store.writer.write { [revoked] db in
        for id in revoked { try db.execute(sql: "UPDATE syncLedger SET state = 'removed' WHERE ledgerId = ?", arguments: [id]) }
    }
    await CloudExecution.enteredBackground()
    #expect(uploadedAtHandoff == true)
}

@MainActor @Test(arguments: ["quotaExceeded", "staleExecution"]) func aServerRefusalIsNotHandedOff(code: String) async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    server.script = { frame, connection in
        switch frame["operation"] as? String {
        case "commit": fail(frame, connection, code: code)
        case "renew", "finish": reply(frame, connection, runId: runId)
        default: break
        }
    }
    try startForeground(store, relay, server, runId: runId, timing: fastTiming)
    try await waitUntil { operations(server).contains("commit") }
    try await Task.sleep(for: .milliseconds(150))
    #expect(!operations(server).contains("handoff"))
    let finish = server.connections.flatMap(\.sent).first { $0["operation"] as? String == "finish" }
    if code == "staleExecution" { #expect(finish == nil) }
    else { #expect((finish?["input"] as? [String: String])?["status"] == "failed") }
    CloudExecution.cancelLocal(runId: runId)
}

@MainActor @Test(arguments: ["internal", "busy", "dataNotReady"]) func aTransientServerErrorStillHandsOff(code: String) async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    server.script = { frame, connection in
        switch frame["operation"] as? String {
        case "commit": fail(frame, connection, code: code)
        case "renew", "handoff", "finish": reply(frame, connection, runId: runId)
        default: break
        }
    }
    try startForeground(store, relay, server, runId: runId, timing: fastTiming)
    try await waitUntil { operations(server).contains("handoff") }
    #expect(!operations(server).contains("finish"))
}

@MainActor @Test(.timeLimit(.minutes(1))) func backgroundingReturnsWhenTheHandoffIsNeverAnswered() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let runId = EntityID().description
    server.script = { frame, connection in
        if frame["operation"] as? String == "renew" { reply(frame, connection, runId: runId) }
    }
    try startForeground(store, relay, server, runId: runId,
                        timing: CloudExecutionTiming(renewInterval: .milliseconds(20), leaseBudget: .seconds(30), flushTimeout: .milliseconds(100),
                                                     handoffWait: .milliseconds(300)))
    try await waitUntil { operations(server).contains("commit") }
    let started = ContinuousClock.now
    await CloudExecution.enteredBackground()
    #expect(ContinuousClock.now - started < .seconds(2))
    #expect(operations(server).contains("handoff"))
}

@MainActor @Test func recoveryAcceptsAServerThatAlreadyResumedTheRun() async throws {
    let store = try LedgerStore.inMemory()
    _ = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let relay = FakeRelay(), server = FakeAgentServer()
    let client = makeClient(relay, actorId: store.actorId)
    let runId = EntityID().description
    let conversationId = EntityID().description
    let waiting = try configuration(runId: runId, store: store, conversationId: conversationId, phase: "waitingForSync", owner: "server")
    let running = try configuration(runId: runId, store: store, conversationId: conversationId, phase: "serverRunning", owner: "server")
    var states = 0
    server.script = { frame, connection in
        switch frame["operation"] as? String {
        case "state":
            states += 1
            reply(frame, connection, runId: runId, value: states == 1 ? waiting : running)
        case "supply": fail(frame, connection, code: "staleExecution")
        default: reply(frame, connection, runId: runId)
        }
    }
    try await CloudExecution.resume(runId: runId, store: store, socket: server.socket(), sync: SyncEngine(store: store, client: client))
    #expect(states == 2)
    #expect(!operations(server).contains("resume"))
}
