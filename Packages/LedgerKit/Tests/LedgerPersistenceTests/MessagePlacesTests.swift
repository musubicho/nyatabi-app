import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let attachedPlaces = [Candidate(name: "Tokyo Station", address: "Tokyo, Japan", latitude: 35.6812, longitude: 139.7671, providerId: "station"),
                              Candidate(name: "Ueno Park", latitude: 35.7148, longitude: 139.7730)]

@Test func attachedPlacesAreSavedSeparatelyFromTextAndReachTheModel() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let sent = try store.beginAgentRun(conversationId: home.id, text: "Compare these places", places: attachedPlaces)
    let message = try #require(try store.writer.read { try Message.fetchOne($0, key: sent.run.userMessageId) })
    #expect(message.text == "Compare these places")
    #expect(message.places == attachedPlaces)
    let inputJSON = try #require(sent.inputJSON)
    let input = try #require(try JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any])
    let blocks = try #require((input["message"] as? [String: Any])?["content"] as? [[String: Any]])
    #expect(blocks.first?["text"] as? String == message.text)
    let reference = try #require(blocks.last?["text"] as? String)
    #expect(reference.contains("35.6812"))
    #expect(reference.contains("139.773"))
    #expect(reference.contains("not their current location"))
    #expect(reference.contains("order does not imply a route"))
}

@Test func placeOnlyTurnsSurviveRetryAndCanBeEditedWithoutLosingTheirPlaces() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let first = try store.beginAgentRun(conversationId: home.id, text: "", places: attachedPlaces)
    try store.finishAgentRun(conversationId: home.id, runId: first.run.id, status: .aborted)
    let retry = try store.restartTurn(conversationId: home.id, userMessageId: first.run.userMessageId, text: nil)
    #expect(retry.inputJSON?.contains("Tokyo Station") == true)
    try store.finishAgentRun(conversationId: home.id, runId: retry.run.id, status: .aborted)
    let edited = try store.restartTurn(conversationId: home.id, userMessageId: first.run.userMessageId, text: "Only the park", places: [attachedPlaces[1]])
    let user = try #require(try store.writer.read { try Message.fetchOne($0, key: first.run.userMessageId) })
    #expect(user.places == [attachedPlaces[1]])
    #expect(edited.inputJSON?.contains("Tokyo Station") == false)
    #expect(edited.inputJSON?.contains("Ueno Park") == true)
    try store.finishAgentRun(conversationId: home.id, runId: edited.run.id, status: .aborted)
    #expect(throws: AgentStoreError.invalidMessage(.emptyRestart)) {
        try store.restartTurn(conversationId: home.id, userMessageId: user.id, text: "", places: [])
    }
    #expect(try store.writer.read { try Message.fetchOne($0, key: user.id)?.places } == [attachedPlaces[1]])
}

@Test func invalidPlaceCoordinatesNeverCreateAMessageOrRun() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    for candidate in [Candidate(name: "bad", latitude: .nan, longitude: 10), Candidate(name: "bad", latitude: 91, longitude: 10),
                      Candidate(name: "bad", latitude: 10, longitude: -181), Candidate(name: " ", latitude: 10, longitude: 10)] {
        #expect(throws: AgentStoreError.invalidMessage(.attachments)) { try store.beginAgentRun(conversationId: home.id, text: "", places: [candidate]) }
    }
    #expect(try store.writer.read { try Message.fetchCount($0) } == 0)
    #expect(try store.agentTranscript(conversationId: home.id).isEmpty)
}

@Test func locationAttachmentsTravelThroughChatSyncWithoutMapNetworkRequests() throws {
    let source = try LedgerStore.inMemory(), target = try LedgerStore.inMemory()
    let home = try source.openConversation(scope: .home)
    let sent = try source.beginAgentRun(conversationId: home.id, text: "", places: attachedPlaces)
    try source.markChatTurn(messageId: sent.run.userMessageId)
    try source.finishAgentRun(conversationId: home.id, runId: sent.run.id, status: .aborted)
    let upload = try #require(try source.chatUploads().first)
    #expect(upload.images.isEmpty)
    try target.receiveChat([ChatIncoming(seq: 1, conversation: upload.conversation, turnId: upload.turnId, deviceId: source.actorId, payload: upload.payload)])
    #expect(try target.applyChatInbox() == 1)
    let restored = try #require(try target.writer.read { try Message.fetchOne($0, key: sent.run.userMessageId) })
    #expect(restored.places == attachedPlaces)
    let restoredHome = try target.openConversation(scope: .home)
    #expect(try target.agentTranscript(conversationId: restoredHome.id).first?.payload.contains("Tokyo Station") == true)
    #expect(try target.recentConversations(source: .local, limit: 5).first?.lastMessage.places == attachedPlaces)
}

@Test func messagePlacePayloadSurvivesBackupAndRestore() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = try LedgerStore.onDisk(at: root.appendingPathComponent("source/ledger.sqlite"), actorId: EntityID())
    let home = try store.openConversation(scope: .home)
    let sent = try store.beginAgentRun(conversationId: home.id, text: "", places: attachedPlaces)
    try store.finishAgentRun(conversationId: home.id, runId: sent.run.id, status: .aborted)
    let backup = root.appendingPathComponent("places.nyatabi-backup")
    _ = try store.makeBackup(at: backup, deviceId: UUID(), deviceName: "QA", appVersion: "1", accountId: nil)
    let destination = root.appendingPathComponent("restored")
    _ = try BackupArchive.prepareRestore(from: backup, to: destination, accountId: nil, actorId: store.actorId)
    let restored = try LedgerStore.onDisk(at: destination.appendingPathComponent("ledger.sqlite"), actorId: store.actorId)
    #expect(try restored.writer.read { try Message.fetchOne($0, key: sent.run.userMessageId)?.places } == attachedPlaces)
}
