import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func onDiskStore() throws -> (LedgerStore, URL) {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    return (try LedgerStore.onDisk(at: directory.appendingPathComponent("ledger.sqlite"), actorId: EntityID()), directory)
}

@Test func usageSplitsCloudLocalReceiptsAndContextAndClearingCloudPhotosKeepsTheirRows() throws {
    let (store, directory) = try onDiskStore()
    defer { try? FileManager.default.removeItem(at: directory) }
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let local = try store.openConversation(ledgerId: ledger.id)
    _ = try store.beginAgentRun(conversationId: local.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data(count: 10))])
    let cloud = try store.openCloudConversation(scope: .home)
    let sent = try store.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data(count: 20))])
    try store.startCloudRun(conversationId: cloud.id, userMessageId: sent.id, runId: EntityID())
    _ = try store.saveReceipt(ledgerId: ledger.id, original: Data(count: 30), image: Data(count: 5))

    let usage = try store.storageUsage()
    #expect(usage.cloudPhotos == 20 && usage.localPhotos == 10 && usage.receiptOriginals == 30)
    #expect(usage.database > 0)
    #expect(try store.photoGroups(source: .local).flatMap(\.photos).map(\.byteCount) == [10])

    try store.clearCloudPhotoFiles()
    #expect(try store.storageUsage().cloudPhotos == 0)
    #expect(try store.messagePhotos(messageId: sent.id).map(\.data) == [nil])
    #expect(try store.storageUsage().localPhotos == 10)
}

@Test func clearingTheContextCacheSkipsAConversationWithARunningReply() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let idle = try store.openConversation(ledgerId: ledger.id).id
    let first = try store.beginAgentRun(conversationId: idle, text: "a")
    func seal(_ runId: EntityID) throws {
        try store.harnessSealContext(["runId": runId.description, "boundary": "input", "sessionId": EntityID().description,
                                      "newSession": ["configurationKey": "k", "systemPrompt": "p", "coveredSequence": 0, "summary": ""],
                                      "entries": [Any](), "contributions": [Any]()])
    }
    try seal(first.run.id)
    try store.finishAgentRun(conversationId: idle, runId: first.run.id, status: .aborted)
    let busy = try store.openConversation(scope: .home).id
    let running = try store.beginAgentRun(conversationId: busy, text: "b")
    try seal(running.run.id)
    #expect(try store.storageUsage().contextCache > 0)

    try store.clearContextCache()
    let left = try store.writer.read { try EntityID.fetchAll($0, sql: "SELECT conversationId FROM contextSession") }
    #expect(left == [busy])
}

@Test func autoCleanEvictsOnlyCloudPhotosNotOpenedSinceTheCutoff() throws {
    let store = try LedgerStore.inMemory()
    let cloud = try store.openCloudConversation(scope: .home)
    let old = try store.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([1]))])
    let fresh = try store.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([2]))])
    for message in [old, fresh] { try store.startCloudRun(conversationId: cloud.id, userMessageId: message.id, runId: EntityID()) }
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let local = try store.beginAgentRun(conversationId: try store.openConversation(ledgerId: ledger.id).id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([3]))])
    let longAgo = Date().addingTimeInterval(-60 * 86_400)
    for messageId in [old.id, local.run.userMessageId] {
        let id = try #require(try store.messagePhotos(messageId: messageId).first?.id)
        try FileManager.default.setAttributes([.modificationDate: longAgo], ofItemAtPath: store.attachmentDirectory.appendingPathComponent(id.description).path)
    }

    try store.evictCloudPhotoFiles(notOpenedSince: Date().addingTimeInterval(-30 * 86_400))
    #expect(try store.messagePhotos(messageId: old.id).map(\.data) == [nil])
    #expect(try store.messagePhotos(messageId: fresh.id).map(\.data) == [Data([2])])
    #expect(try store.messagePhotos(messageId: local.run.userMessageId).map(\.data) == [Data([3])])
}

@Test func deletingAReceiptOriginalKeepsTheRecordAndTheCopyForTheAI() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let receipt = try store.saveReceipt(ledgerId: ledger.id, original: Data(count: 30), image: Data([9]))
    #expect(try store.receiptOriginals().map(\.byteCount) == [30])

    try store.deleteReceiptOriginals(ids: [receipt.id])
    #expect(try store.receiptOriginals().isEmpty)
    #expect(try store.receiptImage(id: receipt.id, original: false) == Data([9]))
    #expect(try store.writer.read { try Receipt.fetchCount($0) } == 1)
}

@Test func aCloudPhotoTheServerNeverAcceptedIsNeverTreatedAsCache() throws {
    let store = try LedgerStore.inMemory()
    let cloud = try store.openCloudConversation(scope: .home)
    let failed = try store.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data(count: 7))])
    let usage = try store.storageUsage()
    #expect(usage.cloudPhotos == 0 && usage.localPhotos == 7)
    try store.clearCloudPhotoFiles()
    try store.evictCloudPhotoFiles(notOpenedSince: Date().addingTimeInterval(86_400))
    #expect(try store.messagePhotos(messageId: failed.id).map(\.data) == [Data(count: 7)])
    #expect(try store.photoGroups(source: .cloud).isEmpty)
}
