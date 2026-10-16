import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let page = SharedSource(kind: .link, title: "Booking confirmation · NH 920", url: "https://booking.example-air.com/confirm/8KQ2TX",
                                excerpt: "Departure 18 Oct 18:30 Tokyo Haneda to Osaka Itami. Booking 8KQ2TX.", hint: .booking)

private func modelBlocks(_ run: PreparedAgentRun) throws -> [[String: Any]] {
    let json = try #require(run.inputJSON)
    let input = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    return try #require((input["message"] as? [String: Any])?["content"] as? [[String: Any]])
}

@Test func sharedPageIsSavedOnTheMessageAndReachesTheModelAsReference() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let sent = try store.beginAgentRun(conversationId: home.id, text: "Take a look at this", sources: [page])
    let message = try #require(try store.writer.read { try Message.fetchOne($0, key: sent.run.userMessageId) })
    #expect(message.sources == [page])
    #expect(message.places.isEmpty)
    let blocks = try modelBlocks(sent)
    #expect(blocks.first?["text"] as? String == "Take a look at this")
    let reference = try #require(blocks.last?["text"] as? String)
    #expect(reference.hasPrefix("<attachment>\n") && reference.hasSuffix("\n</attachment>"))
    #expect(reference.contains("Shared page: Booking confirmation · NH 920 (https://booking.example-air.com/confirm/8KQ2TX)"))
    #expect(reference.contains("Likely a booking confirmation"))
    #expect(reference.contains("Booking 8KQ2TX."))
}

@Test func sharedDocumentNamesTheFileWithoutAURL() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let document = SharedSource(kind: .document, title: "E-ticket_NH920.pdf", url: nil, excerpt: "NH 920 HND 18:30 ITM 19:40", hint: nil)
    let sent = try store.beginAgentRun(conversationId: home.id, text: "", sources: [document])
    let reference = try #require(try modelBlocks(sent).last?["text"] as? String)
    #expect(reference.contains("Shared document: E-ticket_NH920.pdf"))
    #expect(!reference.contains("Likely"))
    #expect(reference.contains("NH 920 HND 18:30 ITM 19:40"))
}

@Test func sourceOnlyTurnsKeepTheirSourceOnRetry() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    let first = try store.beginAgentRun(conversationId: home.id, text: "", sources: [page])
    try store.finishAgentRun(conversationId: home.id, runId: first.run.id, status: .aborted)
    let retry = try store.restartTurn(conversationId: home.id, userMessageId: first.run.userMessageId, text: nil)
    #expect(retry.inputJSON?.contains("Booking 8KQ2TX.") == true)
}

@Test func oversizedOrTooManySourcesNeverCreateAMessage() throws {
    let store = try LedgerStore.inMemory()
    let home = try store.openConversation(scope: .home)
    var long = page
    long.excerpt = String(repeating: "x", count: SharedSource.excerptLimit + 1)
    var untitled = page
    untitled.title = " "
    for sources in [[long], [untitled], [page, page]] {
        #expect(throws: AgentStoreError.invalidMessage(.attachments)) { try store.beginAgentRun(conversationId: home.id, text: "look", sources: sources) }
    }
    #expect(try store.writer.read { try Message.fetchCount($0) } == 0)
}

@Test func sharedSourcesTravelThroughChatSync() throws {
    let source = try LedgerStore.inMemory(), target = try LedgerStore.inMemory()
    let home = try source.openConversation(scope: .home)
    let sent = try source.beginAgentRun(conversationId: home.id, text: "", sources: [page])
    try source.markChatTurn(messageId: sent.run.userMessageId)
    try source.finishAgentRun(conversationId: home.id, runId: sent.run.id, status: .aborted)
    let upload = try #require(try source.chatUploads().first)
    try target.receiveChat([ChatIncoming(seq: 1, conversation: upload.conversation, turnId: upload.turnId, deviceId: source.actorId, payload: upload.payload)])
    #expect(try target.applyChatInbox() == 1)
    let restored = try #require(try target.writer.read { try Message.fetchOne($0, key: sent.run.userMessageId) })
    #expect(restored.sources == [page])
}
