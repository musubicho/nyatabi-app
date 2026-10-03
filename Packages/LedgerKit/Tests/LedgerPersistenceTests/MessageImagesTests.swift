import Foundation
import LedgerDomain
@testable import LedgerPersistence
import Testing

func cloudPhotoMessage(id: EntityID, imageId: EntityID, bytes: Data) throws -> CloudMessage {
    let json = """
        {"id":"\(id)","role":"user","text":"","status":"complete","kind":"text","agentMessageId":"\(id)","createdAt":1790000000000,"updatedAt":1790000000000,
         "images":[{"id":"\(imageId)","mimeType":"image/jpeg","byteCount":\(bytes.count),"sha256":"\(MessageImageFile.sha256(bytes))"}]}
        """
    return try JSONDecoder().decode(CloudMessage.self, from: Data(json.utf8))
}

@Test func aMirroredPhotoWaitsForItsBytesAndOnlyAcceptsTheMatchingOnes() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openCloudConversation(scope: .home)
    let messageId = EntityID(), imageId = EntityID()
    let bytes = Data([4, 5, 6])
    try store.mirrorCloudMessages(conversationId: conversation.id, [cloudPhotoMessage(id: messageId, imageId: imageId, bytes: bytes)], activeRunId: nil)
    #expect(try store.messagePhotos(messageId: messageId).map(\.data) == [nil])
    #expect(throws: AgentStoreError.invalidMessage) { try store.saveDownloadedImage(id: imageId, data: Data([0, 0, 0])) }
    try store.saveDownloadedImage(id: imageId, data: bytes)
    #expect(try store.messagePhotos(messageId: messageId).map(\.data) == [bytes])
}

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
    let cloud = try store.openCloudConversation(scope: .home)
    let sent = try store.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))])
    let id = try #require(try store.messagePhotos(messageId: sent.id).first?.id)
    let file = store.attachmentDirectory.appendingPathComponent(id.description)
    try Data([9, 9, 9]).write(to: file)
    #expect(try store.messagePhotos(messageId: sent.id).map(\.data) == [nil])
    #expect(!FileManager.default.fileExists(atPath: file.path))
}

@Test func aPhotoDeletedOnAnotherDeviceShowsAsDeletedAfterTheNextMirror() throws {
    let store = try LedgerStore.inMemory()
    let conversation = try store.openCloudConversation(scope: .home)
    let messageId = EntityID(), imageId = EntityID()
    let message = try cloudPhotoMessage(id: messageId, imageId: imageId, bytes: Data([1]))
    try store.mirrorCloudMessages(conversationId: conversation.id, [message], activeRunId: nil)
    var emptied = message
    emptied.images = []
    try store.mirrorCloudMessages(conversationId: conversation.id, [emptied], activeRunId: nil)
    #expect(try store.messagePhotos(messageId: messageId).map(\.removed) == [true])
}

@Test func aSandboxStoreInItsOwnFolderKeepsTheRealStoresPhotos() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(EntityID().description)
    defer { try? FileManager.default.removeItem(at: dir) }
    let real = try LedgerStore.onDisk(at: dir.appendingPathComponent("ledger.sqlite"), actorId: EntityID())
    let cloud = try real.openCloudConversation(scope: .home)
    let sent = try real.appendCloudUserMessage(conversationId: cloud.id, text: "", images: [AgentImage(mimeType: "image/jpeg", data: Data([1, 2, 3]))])
    let id = try #require(try real.messagePhotos(messageId: sent.id).first?.id)
    let file = real.attachmentDirectory.appendingPathComponent(id.description)
    let sandbox = try LedgerStore.onDisk(at: dir.appendingPathComponent("Sandbox/sandbox.sqlite"), actorId: EntityID())
    #expect(sandbox.attachmentDirectory != real.attachmentDirectory)
    #expect(FileManager.default.fileExists(atPath: file.path))
}
