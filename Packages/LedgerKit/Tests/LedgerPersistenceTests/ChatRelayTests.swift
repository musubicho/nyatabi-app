import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func json(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
}

private func reply(_ text: String, calls: [(id: String, args: String)] = []) throws -> String {
    var content: [[String: Any]] = text.isEmpty ? [] : [["type": "text", "text": text]]
    content += try calls.map { ["type": "toolCall", "id": $0.id, "name": "propose_expense", "arguments": try JSONSerialization.jsonObject(with: Data($0.args.utf8))] }
    return try json(["role": "assistant", "content": content, "api": "openai-completions", "provider": "openai", "model": "fixture",
                     "stopReason": calls.isEmpty ? "stop" : "toolUse", "timestamp": 1,
                     "usage": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "totalTokens": 0,
                               "cost": ["input": 0, "output": 0, "cacheRead": 0, "cacheWrite": 0, "total": 0]]])
}

private func checkpointInput(_ store: LedgerStore, _ prepared: PreparedAgentRun) throws {
    guard let inputJSON = prepared.inputJSON else { return }
    let input = try JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as! [String: Any]
    try store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: input["id"] as! String,
                                     payload: json(input["message"]!))
}

private func answer(_ store: LedgerStore, _ prepared: PreparedAgentRun, _ text: String) throws {
    try checkpointInput(store, prepared)
    try store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id,
                                     id: prepared.run.id.description + ":1", payload: reply(text))
    try store.finishAgentRun(conversationId: prepared.run.conversationId, runId: prepared.run.id, status: .complete)
}

@discardableResult
private func cloudTurn(_ store: LedgerStore, _ conversation: EntityID, _ text: String, reply: String, images: [AgentImage] = []) throws -> PreparedAgentRun {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: text, images: images)
    try store.markChatTurn(messageId: prepared.run.userMessageId)
    try answer(store, prepared, reply)
    return prepared
}

private let card = #"{"merchant":"Dinner","amount":"12.50","currency":"USD","payer":"me"}"#

@Test func localPhotoDeletionSurvivesRepeatedDeliveryAndDoesNotDeleteAnotherDevicesCopy() throws {
    let phone = try LedgerStore.inMemory(), tablet = try LedgerStore.inMemory()
    let photo = Data("durable original".utf8)
    _ = try cloudTurn(phone, phone.openConversation(scope: .home).id, "photo", reply: "received", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    let upload = try #require(try phone.chatUploads().first)
    let image = try #require(upload.images.first)
    let event = ChatIncoming(seq: 1, conversation: upload.conversation, turnId: upload.turnId, deviceId: phone.actorId, payload: upload.payload)
    try tablet.receiveChat([event])
    #expect(try tablet.saveChatImage(image, data: photo))
    #expect(try tablet.applyChatInbox() == 1)
    try tablet.deleteImages(ids: [image.id])
    try tablet.receiveChat([ChatIncoming(seq: 2, conversation: event.conversation, turnId: event.turnId, deviceId: event.deviceId, payload: event.payload)])
    #expect(try tablet.applyChatInbox() == 1)
    #expect(try tablet.messagePhotos(messageId: upload.turnId).first?.removed == true)
    #expect(try tablet.chatOriginalDownloads().isEmpty)
    #expect(try phone.messageImageData(id: image.id) == photo)
}

private func cardTurn(_ store: LedgerStore, _ conversation: EntityID) throws -> EntityID {
    let prepared = try store.beginAgentRun(conversationId: conversation, text: "Dinner 12.50")
    try store.markChatTurn(messageId: prepared.run.userMessageId)
    try checkpointInput(store, prepared)
    let source = prepared.run.id.description + ":1"
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: source, payload: reply("", calls: [("call-0", card)]))
    let result = try store.commitAgentTool(conversationId: conversation, runId: prepared.run.id, assistantMessageId: source, toolCallId: "call-0",
                                           name: "propose_expense", arguments: card, outcome: .accepted(.proposal, targetLedgerId: nil))
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":2", payload: result.resultJSON)
    try store.checkpointAgentMessage(conversationId: conversation, runId: prepared.run.id, id: prepared.run.id.description + ":3", payload: reply("Recorded?"))
    try store.finishAgentRun(conversationId: conversation, runId: prepared.run.id, status: .complete)
    return try #require(result.proposalId)
}

private final class Relay {
    var seq: Int64 = 0

    func events(from store: LedgerStore) throws -> [ChatIncoming] {
        try store.chatUploads().map { upload in
            seq += 1
            try store.chatUploaded(turnId: upload.turnId, version: upload.version)
            return ChatIncoming(seq: seq, conversation: upload.conversation, turnId: upload.turnId, deviceId: store.actorId, payload: upload.payload)
        }
    }

    @discardableResult
    func deliver(from source: LedgerStore, to target: LedgerStore, now: Date = Date()) throws -> Int {
        try target.receiveChat(events(from: source))
        return try target.applyChatInbox(now: now)
    }
}

private func messages(_ store: LedgerStore, _ conversation: EntityID) throws -> [Message] {
    try store.writer.read { try Message.filter(Column("conversationId") == conversation.description).order(Column("createdAt"), Column("id")).fetchAll($0) }
}

private func transcriptIds(_ store: LedgerStore, _ conversation: EntityID) throws -> [String] {
    try store.agentTranscript(conversationId: conversation).map(\.id)
}

@Test func cloudTurnIsUploadedOnceItFinishes() throws {
    let phone = try LedgerStore.inMemory()
    let home = try phone.openConversation(scope: .home).id
    let prepared = try phone.beginAgentRun(conversationId: home, text: "hi")
    try phone.markChatTurn(messageId: prepared.run.userMessageId)
    #expect(try phone.chatUploads().isEmpty)
    try answer(phone, prepared, "hello")
    let uploads = try phone.chatUploads()
    #expect(uploads.map(\.turnId) == [prepared.run.userMessageId])
    #expect(uploads.map(\.conversation) == ["home"])
}

@Test func turnsThatNeverWentThroughCloudStayOnTheDevice() throws {
    let phone = try LedgerStore.inMemory()
    let home = try phone.openConversation(scope: .home).id
    try answer(phone, try phone.beginAgentRun(conversationId: home, text: "hi"), "hello")
    #expect(try phone.chatUploads().isEmpty)
}

@Test func uploadedTurnIsOfferedAgainOnlyAfterItChanges() throws {
    let phone = try LedgerStore.inMemory()
    let home = try phone.openConversation(scope: .home).id
    let prepared = try cloudTurn(phone, home, "hi", reply: "hello")
    let upload = try #require(try phone.chatUploads().first)
    try phone.chatUploaded(turnId: upload.turnId, version: upload.version)
    #expect(try phone.chatUploads().isEmpty)
    try phone.insertMemoryNotice(conversationId: home, runId: prepared.run.id, kind: .memoryWritten, items: Data(#"[{"text":"likes ramen"}]"#.utf8))
    #expect(try phone.chatUploads().map(\.turnId) == [upload.turnId])
}

@Test func turnChangedWhileUploadingStaysPending() throws {
    let phone = try LedgerStore.inMemory()
    let home = try phone.openConversation(scope: .home).id
    let prepared = try cloudTurn(phone, home, "hi", reply: "hello")
    let upload = try #require(try phone.chatUploads().first)
    try phone.insertMemoryNotice(conversationId: home, runId: prepared.run.id, kind: .memoryWritten, items: Data(#"[{"text":"likes ramen"}]"#.utf8))
    try phone.chatUploaded(turnId: upload.turnId, version: upload.version)
    #expect(try phone.chatUploads().map(\.turnId) == [upload.turnId])
}

@Test func appliedTurnShowsOnTheOtherDeviceWithoutEchoing() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let phoneHome = try phone.openConversation(scope: .home).id
    let prepared = try cloudTurn(phone, phoneHome, "hi", reply: "hello")
    #expect(try relay.deliver(from: phone, to: tablet) == 1)
    let tabletHome = try tablet.openConversation(scope: .home).id
    #expect(tabletHome != phoneHome)
    #expect(try messages(tablet, tabletHome).map(\.text) == ["hi", "hello"])
    #expect(try transcriptIds(tablet, tabletHome) == transcriptIds(phone, phoneHome))
    #expect(try tablet.agentTranscript(conversationId: tabletHome).map(\.sequence) == [1, 2])
    #expect(try tablet.writer.read { try AgentRunRecord.fetchOne($0, key: prepared.run.id.description) }?.conversationId == tabletHome)
    #expect(try tablet.chatUploads().isEmpty)
}

@Test func ownEventsAreIgnored() throws {
    let phone = try LedgerStore.inMemory()
    let home = try phone.openConversation(scope: .home).id
    try cloudTurn(phone, home, "hi", reply: "hello")
    let events = try Relay().events(from: phone)
    try phone.receiveChat(events)
    #expect(try phone.applyChatInbox() == 0)
    #expect(try messages(phone, home).count == 2)
}

@Test func editedTurnReplacesTheOldReplyOnTheOtherDevice() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let home = try phone.openConversation(scope: .home).id
    let first = try cloudTurn(phone, home, "hi", reply: "hello")
    try relay.deliver(from: phone, to: tablet)
    let restarted = try phone.restartTurn(conversationId: home, userMessageId: first.run.userMessageId, text: "hey")
    try answer(phone, restarted, "hey there")
    #expect(try relay.deliver(from: phone, to: tablet) == 1)
    let tabletHome = try tablet.openConversation(scope: .home).id
    #expect(try messages(tablet, tabletHome).map(\.text) == ["hey", "hey there"])
    #expect(try transcriptIds(tablet, tabletHome) == transcriptIds(phone, home))
    #expect(try tablet.writer.read { try AgentRunRecord.fetchCount($0) } == 1)
}

@Test func changingAnOlderTurnKeepsItsPlaceInTheTranscript() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let home = try phone.openConversation(scope: .home).id
    let first = try cloudTurn(phone, home, "one", reply: "1")
    try cloudTurn(phone, home, "two", reply: "2")
    try relay.deliver(from: phone, to: tablet)
    let tabletHome = try tablet.openConversation(scope: .home).id
    let before = try tablet.agentTranscript(conversationId: tabletHome).map { "\($0.sequence):\($0.id)" }
    try phone.insertMemoryNotice(conversationId: home, runId: first.run.id, kind: .memoryWritten, items: Data(#"[{"text":"counts"}]"#.utf8))
    #expect(try relay.deliver(from: phone, to: tablet) == 1)
    #expect(try tablet.agentTranscript(conversationId: tabletHome).map { "\($0.sequence):\($0.id)" } == before)
    #expect(try messages(tablet, tabletHome).contains { $0.kind == .memoryWritten && $0.agentRunId == first.run.id })
}

@Test func ledgerChatWaitsForItsLedger() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let (ledger, _) = try phone.createLedger(name: "Kyoto", currency: "JPY", myName: "me")
    try cloudTurn(phone, try phone.openConversation(ledgerId: ledger.id).id, "hi", reply: "hello")
    #expect(try relay.deliver(from: phone, to: tablet) == 0)
    try tablet.applyRemote(delivered(actions(phone)))
    #expect(try tablet.applyChatInbox() == 1)
    #expect(try messages(tablet, tablet.openConversation(ledgerId: ledger.id).id).map(\.text) == ["hi", "hello"])
}

@Test func photoWaitsForItsFile() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let photo = Data("jpeg bytes".utf8)
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "this", reply: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    #expect(try relay.deliver(from: phone, to: tablet) == 0)
    let image = try #require(try tablet.chatDownloads().first)
    #expect(image.sha256 == MessageImageFile.sha256(photo))
    #expect(try !tablet.saveChatImage(image, data: Data("wrong".utf8)))
    #expect(try tablet.saveChatImage(image, data: photo))
    #expect(try tablet.applyChatInbox() == 1)
    #expect(try tablet.chatDownloads().isEmpty)
    #expect(try tablet.writer.read { try MessageImageFile.read($0, tablet.attachmentDirectory, id: image.id.description) } == photo)
}

@Test func photoGoneFromTheRelayShowsAsUnavailable() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "this", reply: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: Data("jpeg".utf8))])
    try relay.deliver(from: phone, to: tablet)
    let image = try #require(try tablet.chatDownloads().first)
    #expect(try tablet.applyChatInbox(unavailable: [image.id]) == 1)
    let removedAt = try tablet.writer.read { try Date.fetchOne($0, sql: "SELECT removedAt FROM messageImage WHERE id = ?", arguments: [image.id.description]) }
    #expect(removedAt != nil)
}

@Test func acceptedCardWaitsForItsExpenseThenAppliesWithoutIt() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let (ledger, _) = try phone.createLedger(name: "Kyoto", currency: "USD", myName: "me")
    try tablet.applyRemote(delivered(actions(phone)))
    let conversation = try phone.openConversation(ledgerId: ledger.id).id
    let proposal = try cardTurn(phone, conversation)
    try phone.acceptProposal(messageId: proposal, ledgerId: ledger.id)
    let now = Date()
    #expect(try relay.deliver(from: phone, to: tablet, now: now) == 0)
    #expect(try tablet.applyChatInbox(now: now.addingTimeInterval(11 * 60)) == 1)
    let applied = try #require(try tablet.writer.read { try Message.fetchOne($0, key: proposal.description) })
    #expect(applied.proposalState == .accepted)
    #expect(applied.expenseId == nil)
}

@Test func acceptedCardKeepsItsExpenseOnceTheLedgerSynced() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let (ledger, _) = try phone.createLedger(name: "Kyoto", currency: "USD", myName: "me")
    let conversation = try phone.openConversation(ledgerId: ledger.id).id
    let proposal = try cardTurn(phone, conversation)
    let expense = try phone.acceptProposal(messageId: proposal, ledgerId: ledger.id)
    try tablet.applyRemote(delivered(actions(phone)))
    #expect(try relay.deliver(from: phone, to: tablet) == 1)
    #expect(try tablet.writer.read { try Message.fetchOne($0, key: proposal.description) }?.expenseId == expense.id)
}

@Test func remoteTurnLandsBeforeALocalTurnThatIsStarting() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "earlier", reply: "earlier reply")
    let tabletHome = try tablet.openConversation(scope: .home).id
    let local = try tablet.beginAgentRun(conversationId: tabletHome, text: "now")
    try tablet.markChatTurn(messageId: local.run.userMessageId)
    try checkpointInput(tablet, local)
    #expect(try relay.deliver(from: phone, to: tablet) == 1)
    let texts = try tablet.agentTranscript(conversationId: tabletHome).map { AgentJSON.text(try AgentJSON.object($0.payload)) }
    #expect(texts == ["earlier", "earlier reply", "now"])
}

@Test func rowsOutsideTheTurnAndUnknownColumnsAreRejected() throws {
    let tablet = try LedgerStore.inMemory()
    let turn = EntityID(), run = EntityID(), stranger = EntityID()
    let at = "2026-10-07 10:00:00.000"
    func event(_ seq: Int64, _ rows: [String: Any]) throws -> ChatIncoming {
        ChatIncoming(seq: seq, conversation: "home", turnId: turn, deviceId: EntityID(), payload: Data(try json(["rows": rows]).utf8))
    }
    let user: [String: Any] = ["id": turn.description, "role": "user", "text": "hi", "status": "complete", "createdAt": at, "updatedAt": at,
                               "kind": "text", "agentRunId": run.description, "evil": "x"]
    let agentRun: [String: Any] = ["id": run.description, "userMessageId": turn.description, "status": "complete", "createdAt": at, "updatedAt": at]
    let foreign: [String: Any] = ["id": stranger.description, "role": "assistant", "text": "", "status": "complete", "createdAt": at, "updatedAt": at,
                                  "kind": "text", "agentRunId": EntityID().description]
    try tablet.receiveChat([try event(1, ["message": [user, foreign], "agentRun": [agentRun]]), try event(2, ["message": [user], "agentRun": [agentRun]])])
    #expect(try tablet.applyChatInbox() == 1)
    #expect(try tablet.writer.read { try Message.fetchOne($0, key: stranger.description) } == nil)
    #expect(try tablet.writer.read { try Message.fetchOne($0, key: turn.description) }?.text == "hi")
    #expect(try tablet.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM chatInbox") } == 0)
}

@Test func receivingAdvancesTheCursorPastOwnEvents() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "hi", reply: "hello")
    let events = try relay.events(from: phone)
    #expect(try phone.chatCursor() == 0)
    try phone.receiveChat(events)
    try tablet.receiveChat(events)
    #expect(try phone.chatCursor() == 1)
    #expect(try tablet.chatCursor() == 1)
    try tablet.receiveChat([])
    #expect(try tablet.chatCursor() == 1)
}

@Test func historyHoldsEverySyncedTurnOldestFirst() throws {
    let (phone, tablet) = (try LedgerStore.inMemory(), try LedgerStore.inMemory())
    let home = try phone.openConversation(scope: .home).id
    #expect(try !phone.hasChatHistory())
    try answer(phone, try phone.beginAgentRun(conversationId: home, text: "local"), "kept on device")
    let first = try cloudTurn(phone, home, "cloud", reply: "synced")
    let second = try cloudTurn(phone, home, "again", reply: "synced too")
    _ = try phone.beginAgentRun(conversationId: home, text: "still running")
    #expect(try phone.hasChatHistory())
    let page = try phone.chatHistoryUploads(after: nil, limit: 1)
    #expect(page.map(\.turnId) == [first.run.userMessageId])
    let rest = try phone.chatHistoryUploads(after: page.last?.turnId, limit: 10)
    #expect(rest.map(\.turnId) == [second.run.userMessageId])
    try tablet.receiveChat((page + rest).enumerated().map { index, upload in
        ChatIncoming(seq: Int64(index + 1), conversation: upload.conversation, turnId: upload.turnId, deviceId: phone.actorId, payload: upload.payload)
    })
    #expect(try tablet.applyChatInbox() == 2)
    #expect(try messages(tablet, tablet.openConversation(scope: .home).id).map(\.text) == ["cloud", "synced", "again", "synced too"])
}

@Test func olderTurnsArrivingLateTakeTheirPlaceInTheTranscript() throws {
    let (phone, tablet) = (try LedgerStore.inMemory(), try LedgerStore.inMemory())
    let home = try phone.openConversation(scope: .home).id
    try cloudTurn(phone, home, "older", reply: "1")
    try cloudTurn(phone, home, "newer", reply: "2")
    let uploads = try phone.chatUploads()
    try tablet.receiveChat([ChatIncoming(seq: 1, conversation: "home", turnId: uploads[1].turnId, deviceId: phone.actorId, payload: uploads[1].payload)])
    try tablet.applyChatInbox()
    try tablet.receiveChat([ChatIncoming(seq: 2, conversation: "home", turnId: uploads[0].turnId, deviceId: phone.actorId, payload: uploads[0].payload)])
    try tablet.applyChatInbox()
    let texts = try tablet.agentTranscript(conversationId: tablet.openConversation(scope: .home).id).map { AgentJSON.text(try AgentJSON.object($0.payload)) }
    #expect(texts == ["older", "1", "newer", "2"])
}

@Test func anEventThatCannotBeAppliedDoesNotBlockTheNextOne() throws {
    let (phone, tablet) = (try LedgerStore.inMemory(), try LedgerStore.inMemory())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "hi", reply: "hello")
    let upload = try #require(try phone.chatUploads().first)
    var payload = try JSONSerialization.jsonObject(with: upload.payload) as! [String: Any]
    var rows = payload["rows"] as! [String: Any]
    var runs = rows["agentRun"] as! [[String: Any]]
    runs[0]["status"] = "exploded"
    rows["agentRun"] = runs
    payload["rows"] = rows
    try tablet.receiveChat([
        ChatIncoming(seq: 1, conversation: "home", turnId: upload.turnId, deviceId: phone.actorId, payload: try JSONSerialization.data(withJSONObject: payload)),
        ChatIncoming(seq: 2, conversation: "home", turnId: upload.turnId, deviceId: phone.actorId, payload: upload.payload),
    ])
    #expect(try tablet.applyChatInbox() == 1)
    #expect(try tablet.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM chatInbox") } == 0)
}

@Test func signingOutForgetsTheAccountsChatSync() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "hi", reply: "hello")
    try relay.deliver(from: phone, to: tablet)
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "pending", reply: "not uploaded")
    try phone.resetChatSync()
    #expect(try phone.chatCursor() == 0)
    #expect(try phone.chatUploads().isEmpty)
}

@Test func deviceCanReplyAfterReceivingTurns() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "hi", reply: "hello")
    try relay.deliver(from: phone, to: tablet)
    let home = try tablet.openConversation(scope: .home).id
    try cloudTurn(tablet, home, "and you?", reply: "fine")
    #expect(try messages(tablet, home).map(\.text) == ["hi", "hello", "and you?", "fine"])
    #expect(try tablet.agentTranscript(conversationId: home).count == 4)
}

@Test func aPhotoTravelsAsItsThumbnailAndTheOriginalWaitsForTheViewer() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    let photo = testJPEG(width: 1600, height: 1200)
    let prepared = try cloudTurn(phone, try phone.openConversation(scope: .home).id, "this", reply: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    let sent = try #require(try phone.chatUploads().first?.images)
    #expect(sent.map(\.thumbnail).sorted { !$0 && $1 } == [false, true])
    let thumbnail = try #require(sent.first { $0.thumbnail })
    let thumbnailData = try #require(try phone.chatImageData(thumbnail))
    #expect(thumbnailData.count < photo.count)

    #expect(try relay.deliver(from: phone, to: tablet) == 0)
    #expect(try tablet.chatDownloads() == [thumbnail])
    #expect(try tablet.saveChatImage(thumbnail, data: thumbnailData))
    #expect(try tablet.applyChatInbox() == 1)
    let shown = try #require(try tablet.messagePhotos(messageId: prepared.run.userMessageId).first)
    #expect(shown.data == thumbnailData && shown.thumbhash != nil)

    let original = try #require(try tablet.missingOriginal(imageId: thumbnail.id))
    #expect(original.sha256 == MessageImageFile.sha256(photo) && !original.thumbnail)
    #expect(try tablet.saveChatImage(original, data: photo))
    #expect(try tablet.messageImageData(id: thumbnail.id) == photo)
    #expect(try tablet.missingOriginal(imageId: thumbnail.id) == nil)
}

@Test func theModelReadsTheThumbnailWhenTheOriginalIsNotOnThisDevice() throws {
    let (phone, tablet, relay) = (try LedgerStore.inMemory(), try LedgerStore.inMemory(), Relay())
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "this", reply: "ok", images: [AgentImage(mimeType: "image/jpeg", data: testJPEG(width: 1200, height: 900))])
    let thumbnail = try #require(try phone.chatUploads().first?.images.first { $0.thumbnail })
    let thumbnailData = try #require(try phone.chatImageData(thumbnail))
    try relay.deliver(from: phone, to: tablet)
    #expect(try tablet.saveChatImage(thumbnail, data: thumbnailData))
    #expect(try tablet.applyChatInbox() == 1)

    let message: [String: Any] = ["role": "user", "content": [["type": "image", "mimeType": "image/jpeg", "imageId": thumbnail.id.description]]]
    func read() throws -> [String: Any] {
        let directory = tablet.attachmentDirectory
        return try tablet.writer.read { try LedgerStore.modelMessage($0, directory, message, inlineImages: true) }
    }
    #expect(((try read()["content"] as? [[String: Any]])?.first?["data"] as? String) == thumbnailData.base64EncodedString())
    try FileManager.default.removeItem(at: MessageImageFile.thumbnailURL(tablet.attachmentDirectory, thumbnail.id.description))
    #expect(((try read()["content"] as? [[String: Any]])?.first?["type"] as? String) == "text")
}

@Test func sweepingAttachmentsKeepsThumbnailsOfLivePhotos() throws {
    let phone = try LedgerStore.inMemory()
    try cloudTurn(phone, try phone.openConversation(scope: .home).id, "this", reply: "ok", images: [AgentImage(mimeType: "image/jpeg", data: testJPEG(width: 800, height: 600))])
    let thumbnail = try #require(try phone.chatUploads().first?.images.first { $0.thumbnail })
    try phone.sweepImageFiles()
    #expect(FileManager.default.fileExists(atPath: MessageImageFile.thumbnailURL(phone.attachmentDirectory, thumbnail.id.description).path))
    #expect(BackupArchive.allowedPath("Attachments/\(thumbnail.id.description).thumb"))
}
