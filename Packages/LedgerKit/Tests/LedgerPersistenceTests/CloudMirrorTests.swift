import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private func cloudMessage(_ id: EntityID, role: MessageRole = .assistant, text: String = "", status: MessageStatus = .complete, kind: MessageKind = .text,
                          proposalState: ProposalState? = nil, expenseId: EntityID? = nil, runId: EntityID? = nil, agentMessageId: String? = nil,
                          at ms: Double) -> CloudMessage {
    CloudMessage(id: id, role: role, text: text, status: status, error: nil, kind: kind, payload: kind == .text ? nil : "{}", proposalState: proposalState,
                 expenseId: expenseId, targetLedgerId: nil, agentRunId: runId, agentMessageId: agentMessageId, createdAt: ms, updatedAt: ms)
}

private func messages(_ store: LedgerStore, _ conversationId: EntityID) throws -> [Message] {
    try store.writer.read { try Message.filter(Column("conversationId") == conversationId.description).order(Column("createdAt")).fetchAll($0) }
}

@Test func cloudConversationsLiveBesideLocalOnes() throws {
    let store = try LedgerStore.inMemory()
    let local = try store.openConversation(scope: .home)
    let cloud = try store.openCloudConversation(scope: .home)
    #expect(cloud.id != local.id && cloud.source == .cloud && local.source == .local)
    #expect(try store.openCloudConversation(scope: .home).id == cloud.id)
    #expect(try store.openConversation(scope: .home).id == local.id)
}

@Test func mirroringTheServerConversationRenamesThePlaceholderWithItsMessages() throws {
    let store = try LedgerStore.inMemory()
    let (ledger, _) = try store.createLedger(name: "京都", currency: "JPY", myName: "me")
    let placeholder = try store.openCloudConversation(scope: .ledger(ledger.id))
    let sent = try store.appendCloudUserMessage(conversationId: placeholder.id, text: "晚饭 1200", images: [AgentImage(mimeType: "image/jpeg", data: Data([1]))])
    let server = CloudConversation(id: EntityID(), scope: .ledger, ledgerId: ledger.id, referenceConversationId: nil, referenceUntil: nil, createdAt: 1, updatedAt: 2)
    let mirrored = try #require(try store.mirrorCloudConversation(server))
    #expect(mirrored.id == server.id)
    #expect(try store.openCloudConversation(scope: .ledger(ledger.id)).id == server.id)
    #expect(try messages(store, server.id).map(\.id) == [sent.id])
    #expect(try store.messageImages(messageId: sent.id).count == 1)
    #expect(try store.mirrorCloudConversation(CloudConversation(id: EntityID(), scope: .ledger, ledgerId: EntityID(), referenceConversationId: nil, referenceUntil: nil, createdAt: 1, updatedAt: 1)) == nil)
}

@Test func mirroredMessagesUpsertByServerIdAndStreamedTextByAgentMessageId() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let user = try store.appendCloudUserMessage(conversationId: chat.id, text: "午饭 120", images: [])
    let run = EntityID()
    try store.startCloudRun(conversationId: chat.id, userMessageId: user.id, runId: run)
    let streamed = try store.streamCloudText(conversationId: chat.id, runId: run, agentMessageId: "\(run):a", text: "已生").id
    #expect(try store.streamCloudText(conversationId: chat.id, runId: run, agentMessageId: "\(run):a", text: "已生成").id == streamed)
    let card = EntityID()
    let page = [
        cloudMessage(user.id, role: .user, text: "午饭 120", runId: run, agentMessageId: user.id.description, at: 1_000),
        cloudMessage(EntityID(), text: "已生成卡片", runId: run, agentMessageId: "\(run):a", at: 2_000),
        cloudMessage(card, kind: .proposal, proposalState: .pending, expenseId: nil, runId: run, at: 3_000),
    ]
    try store.mirrorCloudMessages(conversationId: chat.id, page, activeRunId: run)
    try store.mirrorCloudMessages(conversationId: chat.id, page, activeRunId: run)
    let rows = try messages(store, chat.id)
    #expect(rows.map(\.id) == [user.id, streamed, card])
    #expect(rows[1].text == "已生成卡片" && rows[1].status == .complete && rows[1].agentRunId == run)
    #expect(rows[2].agentRunId == run)
    #expect(try store.streamCloudText(conversationId: chat.id, runId: run, agentMessageId: "\(run):a", text: "已").id == streamed)
    #expect(try messages(store, chat.id)[1].text == "已生成卡片")
    let status = try store.writer.read { try String.fetchOne($0, sql: "SELECT status FROM agentRun WHERE id = ?", arguments: [run.description]) }
    #expect(status == "running")
}

@Test func aSettledRunDropsLeftoverStreamingTextAndCompletesTheRun() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let user = try store.appendCloudUserMessage(conversationId: chat.id, text: "你好", images: [])
    let run = EntityID()
    try store.startCloudRun(conversationId: chat.id, userMessageId: user.id, runId: run)
    _ = try store.streamCloudText(conversationId: chat.id, runId: run, agentMessageId: "\(run):lost", text: "半句")
    try store.mirrorCloudMessages(conversationId: chat.id, [cloudMessage(user.id, role: .user, text: "你好", runId: run, agentMessageId: user.id.description, at: 1)],
                                  activeRunId: nil)
    #expect(try messages(store, chat.id).map(\.id) == [user.id])
    let status = try store.writer.read { try String.fetchOne($0, sql: "SELECT status FROM agentRun WHERE id = ?", arguments: [run.description]) }
    #expect(status == "complete")
}

@Test func mirroringNeverReopensACardThePhoneAlreadySettled() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let card = EntityID()
    try store.mirrorCloudMessages(conversationId: chat.id, [cloudMessage(card, kind: .proposal, proposalState: .pending, at: 1)], activeRunId: nil)
    try store.dismissProposal(messageId: card)
    try store.mirrorCloudMessages(conversationId: chat.id, [cloudMessage(card, kind: .proposal, proposalState: .pending, expenseId: EntityID(), at: 2)], activeRunId: nil)
    let row = try #require(try messages(store, chat.id).first)
    #expect(row.proposalState == .dismissed && row.expenseId == nil)
}

@Test func relaunchFailsOnlyLocalStreams() throws {
    let queue = try DatabaseQueue()
    let actor = EntityID()
    let store = try LedgerStore(writer: queue, actorId: actor)
    let cloud = try store.openCloudConversation(scope: .home)
    let user = try store.appendCloudUserMessage(conversationId: cloud.id, text: "你好", images: [])
    let run = EntityID()
    try store.startCloudRun(conversationId: cloud.id, userMessageId: user.id, runId: run)
    let streamed = try store.streamCloudText(conversationId: cloud.id, runId: run, agentMessageId: "\(run):a", text: "正在").id
    let reopened = try LedgerStore(writer: queue, actorId: actor)
    let row = try #require(try reopened.writer.read { try Message.fetchOne($0, key: streamed.description) })
    #expect(row.status == .streaming)
    let status = try reopened.writer.read { try String.fetchOne($0, sql: "SELECT status FROM agentRun WHERE id = ?", arguments: [run.description]) }
    #expect(status == "running")
}

@Test func importedMessagesMoveFromTheLocalConversationIntoTheCloudOne() throws {
    let store = try LedgerStore.inMemory()
    let local = try store.openConversation(scope: .home)
    let (user, _) = try store.appendUserTurn(conversationId: local.id, text: "旧消息")
    let cloud = try store.openCloudConversation(scope: .home)
    try store.mirrorCloudMessages(conversationId: cloud.id, [cloudMessage(user.id, role: .user, text: "旧消息", at: 1)], activeRunId: nil)
    #expect(try messages(store, cloud.id).map(\.id) == [user.id])
    #expect(!(try messages(store, local.id).contains { $0.id == user.id }))
}

@Test func aMovedImportedRowDropsItsLocalRun() throws {
    let store = try LedgerStore.inMemory()
    let local = try store.openConversation(scope: .home)
    let prepared = try store.beginAgentRun(conversationId: local.id, text: "旧消息")
    try store.finishAgentRun(conversationId: local.id, runId: prepared.run.id, status: .failed, error: "boom")
    let failure = try #require(try messages(store, local.id).first { $0.status == .failed })
    #expect(failure.agentRunId == prepared.run.id)
    let cloud = try store.openCloudConversation(scope: .home)
    var moved = cloudMessage(failure.id, text: "", status: .failed, agentMessageId: failure.agentMessageId, at: 2)
    moved.error = "boom"
    try store.mirrorCloudMessages(conversationId: cloud.id, [moved], activeRunId: nil)
    #expect(try messages(store, cloud.id).first?.agentRunId == nil)
}

@Test func streamingIntoAFinishedMessageReportsItAsFinished() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let first = try store.streamCloudText(conversationId: chat.id, runId: nil, agentMessageId: "r:a", text: "半")
    #expect(first.isStreaming)
    try store.mirrorCloudMessages(conversationId: chat.id, [cloudMessage(EntityID(), text: "完整", agentMessageId: "r:a", at: 1)], activeRunId: nil)
    let replay = try store.streamCloudText(conversationId: chat.id, runId: nil, agentMessageId: "r:a", text: "半")
    #expect(replay.id == first.id && !replay.isStreaming)
}

@Test func aFailedCloudTurnCanBeRetriedWithTheSameMessage() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let user = try store.appendCloudUserMessage(conversationId: chat.id, text: "晚饭", images: [AgentImage(mimeType: "image/jpeg", data: Data([7]))])
    let failure = try store.failCloudTurn(conversationId: chat.id, error: "网络不可用")
    let target = try #require(try store.takeCloudRetry(failed: failure))
    #expect(target.user.id == user.id && target.images.map(\.data) == [Data([7])] && target.receiptId == nil)
    #expect(try messages(store, chat.id).map(\.id) == [user.id])
}

@Test func importBatchesCarryLocalHistoryWithPhotosReplacedByText() throws {
    let store = try LedgerStore.inMemory()
    _ = try store.openConversation(scope: .home)
    let (ledger, _) = try store.createLedger(name: "京都", currency: "JPY", myName: "me")
    let chat = try store.openConversation(scope: .ledger(ledger.id))
    let prepared = try store.beginAgentRun(conversationId: chat.id, text: "看这张", images: [AgentImage(mimeType: "image/jpeg", data: Data([1]))])
    try store.finishAgentRun(conversationId: chat.id, runId: prepared.run.id, status: .failed, error: "boom")
    _ = try store.openCloudConversation(scope: .home)
    let batches = try store.cloudImportConversations()
    #expect(batches.count == 1)
    let batch = try #require(batches.first)
    #expect(batch.conversation.id == chat.id && batch.conversation.scope == .ledger && batch.conversation.ledgerId == ledger.id)
    #expect(batch.messages.map(\.text).contains("看这张"))
    #expect(batch.transcript.count == 1)
    #expect(batch.transcript[0].payload.contains("已在当时处理") && !batch.transcript[0].payload.contains("imageId"))
    let json = String(decoding: try JSONEncoder().encode(batch), as: UTF8.self)
    #expect(json.contains("\"createdAt\":") && !json.contains("\"agentRunId\""))
}

@Test func importMemoriesAreTheLatestLiveVersions() throws {
    let store = try LedgerStore.inMemory()
    try store.writer.write { db in
        try db.execute(sql: "INSERT INTO agentMemory VALUES ('a/user/split', 1, ?, NULL, 'split', '均摊', '以后均摊', 0, NULL, NULL, ?, ?)",
                       arguments: [store.actorId.description, Date(), Date()])
        try db.execute(sql: "INSERT INTO agentMemory VALUES ('a/user/old', 1, ?, NULL, 'old', '旧', '旧', 0, NULL, NULL, ?, ?)",
                       arguments: [store.actorId.description, Date(), Date()])
    }
    try store.forgetMemory(id: "a/user/old")
    #expect(try store.cloudImportMemories().map(\.key) == ["split"])
}

@Test func aCompactionRowLinksItsRunToThatRunsUserMessage() throws {
    let store = try LedgerStore.inMemory()
    let chat = try store.openCloudConversation(scope: .home)
    let (first, second) = (EntityID(), EntityID())
    let (firstUser, secondUser) = (EntityID(), EntityID())
    try store.mirrorCloudMessages(conversationId: chat.id, [
        cloudMessage(firstUser, role: .user, text: "你好", runId: first, at: 500),
        cloudMessage(EntityID(), text: "好", runId: first, agentMessageId: "\(first):1", at: 600),
        cloudMessage(EntityID(), kind: .compaction, runId: second, at: 999),
        cloudMessage(secondUser, role: .user, text: "继续", runId: second, at: 1000),
    ], activeRunId: nil)
    let linked = try store.writer.read { try String.fetchOne($0, sql: "SELECT userMessageId FROM agentRun WHERE id = ?", arguments: [second.description]) }
    #expect(linked == secondUser.description)
}
