import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

@Test func aDeletedPhotoLeavesAPlaceholderAndAStandInForTheModel() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "Trip", currency: "JPY", myName: "me")
    let conversation = try store.openConversation(ledgerId: ledger.id).id
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "看", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2]))])
    let imageId = try #require(try store.messagePhotos(messageId: prepared.run.userMessageId).first?.id)
    try store.deleteImages(ids: [imageId])
    #expect(try store.messagePhotos(messageId: prepared.run.userMessageId).map(\.removed) == [true])
    #expect(!FileManager.default.fileExists(atPath: store.attachmentDirectory.appendingPathComponent(imageId.description).path))
    let messages = try store.harnessMessages(conversationId: conversation.description, ids: [prepared.run.userMessageId.description])
    let content = try #require((messages.first?["message"] as? [String: Any])?["content"] as? [[String: Any]])
    #expect(content.first?["text"] as? String == "(A photo the user sent, already handled at the time)")
}

@Test func aCorruptPhotoFileIsDroppedSoItCanLoadAgain() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openConversation(scope: .home)
    let sent = try store.beginAgentRun(conversationId: chat.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))]).run.userMessageId
    let id = try #require(try store.messagePhotos(messageId: sent).first?.id)
    let file = store.attachmentDirectory.appendingPathComponent(id.description)
    try Data([9, 9, 9]).write(to: file)
    #expect(try store.messagePhotos(messageId: sent).map(\.data) == [nil])
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test func aSandboxStoreInItsOwnFolderKeepsTheRealStoresPhotos() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: dir) }
    let real = try LedgerStore.onDisk(at: dir.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
    let chat = try real.openConversation(scope: .home)
    let sent = try real.beginAgentRun(conversationId: chat.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))]).run.userMessageId
    let id = try #require(try real.messagePhotos(messageId: sent).first?.id)
    let file = real.attachmentDirectory.appendingPathComponent(id.description)
    let sandbox = try LedgerStore.onDisk(at: dir.appendingPathComponent("Sandbox/sandbox.sqlite"), actorId: EntityID())
    #expect(sandbox.attachmentDirectory != real.attachmentDirectory)
    #expect(FileManager.default.fileExists(atPath: file.path))
}
