import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Test func cloudReadsCaptureTheActionsOfTheMaterializedLedger() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "Alice")
    let read = try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([ledger.id.description]))
    #expect(read.requirements.count == 1)
    #expect(read.requirements[0].ledgerId == ledger.id.description)
    #expect(!read.requirements[0].actionIds.isEmpty)
    #expect(String(decoding: read.value, as: UTF8.self).contains("Kyoto"))
    #expect(try !store.checkUploaded(read.requirements))
    try store.writer.write { db in
        try db.execute(sql: "UPDATE action SET serverSeq = 1 WHERE ledgerId = ?", arguments: [ledger.id.description])
    }
    #expect(try store.checkUploaded(read.requirements))
    try store.writer.write { db in
        try db.execute(sql: "UPDATE ledger SET name = 'Unlogged change' WHERE id = ?", arguments: [ledger.id.description])
    }
    #expect(throws: (any Error).self) {
        try store.cloudLedgerRead(method: "ledgerFacts", arguments: JSONEncoder().encode([ledger.id.description]))
    }
}

@Test func cloudCommandsAndCancelSurviveReopeningAndRejectIdentityChanges() throws {
    let queue = try DatabaseQueue()
    let actor = EntityID()
    let store = try LedgerStore(writer: queue, actorId: actor)
    let run = EntityID().description
    let payload = Data("{\"kind\":\"test\"}".utf8)
    try store.stageCloudCommand(runId: run, seq: 1, epoch: 1, payload: payload)
    try store.stageCloudCommand(runId: run, seq: 1, epoch: 1, payload: payload)
    try store.setCloudCancelPending(runId: run, pending: true)
    let reopened = try LedgerStore(writer: queue, actorId: actor)
    #expect(try reopened.pendingCloudCommands(runId: run).map(\.payload) == [payload])
    #expect(try reopened.pendingCloudCancels() == [run])
    #expect(throws: AgentStoreError.identityConflict) {
        try reopened.stageCloudCommand(runId: run, seq: 1, epoch: 2, payload: payload)
    }
    try reopened.acknowledgeCloudCommands(runId: run, through: 1)
    try reopened.setCloudCancelPending(runId: run, pending: false)
    #expect(try reopened.pendingCloudCommands(runId: run).isEmpty)
    #expect(try reopened.pendingCloudCancels().isEmpty)
}
