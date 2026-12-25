import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func conversation(_ store: LedgerStore) throws -> EntityID {
    let (ledger, _) = try store.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    return try store.openConversation(ledgerId: ledger.id).id
}

private let receipt = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x01]))
private let ramen = AgentImage(mimeType: "image/jpeg", data: Data([0xFF, 0xD8, 0xFF, 0x02]))

private func runCount(_ store: LedgerStore) throws -> Int {
    try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM agentRun") ?? 0 }
}

private func imageBlocks(_ prepared: PreparedAgentRun) throws -> [[String: Any]] {
    let input = try JSONSerialization.jsonObject(with: Data((prepared.inputJSON ?? "").utf8)) as? [String: Any]
    let blocks = (input?["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
    return blocks.filter { $0["type"] as? String == "image" }
}

@Test func aPhotoMessageWaitsForItsUploadsBeforeATurnStarts() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "晚上那家拉面的小票", images: [receipt])
    #expect(try runCount(store) == 0)
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.pending])
    let pending = try store.photoUploads(messageId: message)
    #expect(pending.map(\.sha256) == [MessageImageFile.sha256(receipt.data)])
    #expect(try store.photoUploadData(imageId: pending[0].id) == receipt.data)
    #expect(throws: AgentStoreError.invalidMessage(.photosNotUploaded)) { try store.startUploadedTurn(conversationId: chat, userMessageId: message) }

    try store.markPhotoUploaded(imageId: pending[0].id)
    #expect(try store.photoUploads(messageId: message).isEmpty)
    let prepared = try store.startUploadedTurn(conversationId: chat, userMessageId: message)
    #expect(prepared.run.userMessageId == message)
    #expect(try imageBlocks(prepared).map { $0["data"] as? String } == [receipt.data.base64EncodedString()])
}

@Test func aMessageHeldForTheConsentCheckStartsItsTurnOnceAllowed() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let text = try store.beginHeldMessage(conversationId: chat, text: "午饭 1200", images: [])
    #expect(try runCount(store) == 0)
    #expect(try !store.hasTurn(messageId: text))
    #expect(try store.startUploadedTurn(conversationId: chat, userMessageId: text).run.userMessageId == text)
    #expect(try store.hasTurn(messageId: text))

    let chat2 = try conversation(store)
    let photo = try store.beginHeldMessage(conversationId: chat2, text: "", images: [ramen])
    #expect(try store.messagePhotos(messageId: photo).map(\.upload) == [.uploaded])
    #expect(try imageBlocks(store.startUploadedTurn(conversationId: chat2, userMessageId: photo)).count == 1)
}

@Test func photosHeldForADeclinedConsentCheckReadAsFailed() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "", images: [receipt, ramen])
    try store.failPendingPhotos(messageId: message)
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.failed(nil), .failed(nil)])
}

@Test func aFailedPhotoKeepsItsReasonAndCanBeTriedAgain() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "", images: [receipt])
    let id = try #require(try store.photoUploads(messageId: message).first?.id)
    try store.markPhotoFailed(imageId: id, reason: "offline")
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.failed("offline")])
    try store.markPhotosPending(messageId: message)
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.pending])
}

@Test func sendingWithoutTheFailedPhotoSendsTheRest() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "两张", images: [receipt, ramen])
    let photos = try store.photoUploads(messageId: message)
    try store.markPhotoUploaded(imageId: photos[0].id)
    try store.markPhotoFailed(imageId: photos[1].id, reason: nil)
    try store.dropFailedPhotos(messageId: message)
    #expect(try store.messagePhotos(messageId: message).map(\.removed) == [false, true])
    let prepared = try store.startUploadedTurn(conversationId: chat, userMessageId: message)
    #expect(try imageBlocks(prepared).map { $0["data"] as? String } == [receipt.data.base64EncodedString()])
}

@Test func uploadsCutOffByAQuitShowAsFailed() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "", images: [receipt])
    try store.failInterruptedUploads()
    #expect(try store.messagePhotos(messageId: message).map(\.upload) == [.failed(nil)])
}

@Test func anUnsentPhotoMessageCanBeDeletedWithItsFiles() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "删掉", images: [receipt])
    let id = try #require(try store.photoUploads(messageId: message).first?.id)
    try store.deleteUnsentMessage(messageId: message)
    #expect(try store.writer.read { try Message.fetchOne($0, key: message.description) } == nil)
    #expect(try store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage") } == 0)
    #expect(!FileManager.default.fileExists(atPath: store.attachmentDirectory.appendingPathComponent(id.description).path))
}

@Test func aSentMessageIsNotDeletedAsUnsent() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let sent = try store.beginAgentRun(conversationId: chat, text: "", images: [receipt]).run.userMessageId
    #expect(try store.messagePhotos(messageId: sent).map(\.upload) == [.uploaded])
    #expect(throws: AgentStoreError.invalidMessage(.messageAlreadySent)) { try store.deleteUnsentMessage(messageId: sent) }
}

@Test func retryingAMessageLeavesOutThePhotoItWasSentWithout() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "两张", images: [receipt, ramen])
    let photos = try store.photoUploads(messageId: message)
    try store.markPhotoUploaded(imageId: photos[0].id)
    try store.markPhotoFailed(imageId: photos[1].id, reason: nil)
    try store.dropFailedPhotos(messageId: message)
    let first = try store.startUploadedTurn(conversationId: chat, userMessageId: message)
    try store.finishAgentRun(conversationId: chat, runId: first.run.id, status: .failed, error: "HTTP 500")
    let again = try store.restartTurn(conversationId: chat, userMessageId: message, text: nil)
    #expect(try imageBlocks(again).map { $0["data"] as? String } == [receipt.data.base64EncodedString()])
    #expect(!(again.inputJSON ?? "").contains("already handled"))
}

@Test func aMessageWhosePhotosHaveNotUploadedCannotBeRetried() throws {
    let store = try LedgerStore.inMemory()
    let chat = try conversation(store)
    let message = try store.beginPhotoMessage(conversationId: chat, text: "这张", images: [receipt])
    let id = try #require(try store.photoUploads(messageId: message).first?.id)
    try store.markPhotoFailed(imageId: id, reason: "offline")
    #expect(throws: AgentStoreError.invalidMessage(.photosNotUploaded)) { try store.restartTurn(conversationId: chat, userMessageId: message, text: nil) }
    #expect(try runCount(store) == 0)
}
