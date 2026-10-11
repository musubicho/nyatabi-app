import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
@testable import LedgerSync
import Testing

private struct Device {
    let store: LedgerStore
    let sync: ChatSync
    let node: SyncDevice

    init(_ relay: FakeRelay, user: String = "alice") async throws {
        store = try LedgerStore.inMemory()
        let client = makeClient(relay, actorId: store.actorId)
        sync = ChatSync(store: store, client: client)
        relay.bind(store.actorId, to: user)
        node = try await SyncDevice(relay, store: store, client: client, chat: sync)
        _ = await eventually { await node.engine.connection == .online }
    }

    func texts(is expected: [String]) async throws -> Bool {
        await eventually { (try? texts()) == expected }
    }

    var home: EntityID { get throws { try store.openConversation(scope: .home).id } }

    func texts() throws -> [String] {
        let home = try home
        return try store.writer.read { (db: Database) in try Message.filter(Column("conversationId") == home.description).order(Column("createdAt"), Column("id")).fetchAll(db) }.map(\.text)
    }
}

private func reply(_ text: String) -> String {
    #"{"api":"openai-completions","content":[{"text":"\#(text)","type":"text"}],"model":"fixture","provider":"openai","role":"assistant","stopReason":"stop","timestamp":1,"usage":{"cacheRead":0,"cacheWrite":0,"cost":{"cacheRead":0,"cacheWrite":0,"input":0,"output":0,"total":0},"input":0,"output":0,"totalTokens":0}}"#
}

private func turn(_ device: Device, _ text: String, answer: String, images: [AgentImage] = []) async throws {
    let prepared = try device.store.beginAgentRun(conversationId: try device.home, text: text, images: images)
    let key = try #require(try device.store.chatConversationKey(conversationId: prepared.run.conversationId))
    try await device.sync.prepareTurn(conversation: key, turnId: prepared.run.userMessageId)
    let input = try JSONSerialization.jsonObject(with: Data(try #require(prepared.inputJSON).utf8)) as! [String: Any]
    try device.store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: input["id"] as! String,
                                            payload: String(decoding: try JSONSerialization.data(withJSONObject: input["message"]!), as: UTF8.self))
    try device.store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: reply(answer))
    try device.store.finishAgentRun(conversationId: prepared.run.conversationId, runId: prepared.run.id, status: .complete)
}

@Test func turnTravelsToTheOtherDeviceOfTheAccount() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    #expect(try await tablet.texts(is: ["hi", "hello"]))
    #expect(await eventually { relay.withState { $0.chatCursors[tablet.store.actorId.description] } == 1 })
    try await phone.sync.sync()
    #expect(relay.withState { $0.chatEvents.count } == 1)
}

@Test func photoTravelsWithItsTurn() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    let photo = Data("jpeg bytes".utf8)
    try await turn(phone, "this", answer: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    try await phone.sync.sync()
    try await phone.sync.sync()
    #expect(relay.withState { $0.requests.filter { $0.hasPrefix("PUT /api/chat/blobs/") }.count } == 1)
    #expect(try await tablet.texts(is: ["this", "a receipt"]))
    #expect(await eventually { (try? await tablet.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage") }) == 1 })
    let images = try await tablet.store.writer.read { try String.fetchAll($0, sql: "SELECT CAST(id AS TEXT) FROM messageImage") }
    #expect(try await tablet.store.writer.read { try MessageImageFile.read($0, tablet.store.attachmentDirectory, id: images[0]) } == photo)
}

@Test func photoMissingFromTheRelayShowsUnavailable() async throws {
    let relay = FakeRelay()
    let phone = try await Device(relay)
    try await turn(phone, "this", answer: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: Data("jpeg".utf8))])
    try await phone.sync.sync()
    relay.withState { $0.chatBlobs.removeAll() }
    let tablet = try await Device(relay)
    #expect(try await tablet.texts(is: ["this", "a receipt"]))
    #expect(await eventually { (try? await tablet.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage WHERE removedAt IS NOT NULL") }) == 1 })
}

@Test func aPhotoWhoseThumbnailNeverReachedTheRelayFallsBackToItsOriginal() async throws {
    let relay = FakeRelay()
    let phone = try await Device(relay)
    let photo = testJPEG(width: 1200, height: 900)
    try await turn(phone, "this", answer: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    try await phone.sync.sync()
    let thumbnail = try #require(try await phone.store.writer.read { try String.fetchOne($0, sql: "SELECT thumbnailSha256 FROM messageImage") })
    relay.withState { state in state.chatBlobs = state.chatBlobs.filter { !$0.key.hasSuffix(thumbnail) } }
    let tablet = try await Device(relay)
    #expect(try await tablet.texts(is: ["this", "a receipt"]))
    #expect(await eventually { (try? await tablet.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage") }) == 1 })
    #expect(try await tablet.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage WHERE removedAt IS NOT NULL") } == 0)
    let id = try #require(try await tablet.store.writer.read { try String.fetchOne($0, sql: "SELECT CAST(id AS TEXT) FROM messageImage") })
    #expect(try await tablet.store.writer.read { try MessageImageFile.read($0, tablet.store.attachmentDirectory, id: id) } == photo)
}

@Test func startingATurnCatchesUpWithNewerTurnsFirst() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    try await turn(phone, "first", answer: "one")
    try await phone.sync.sync()
    try await turn(tablet, "second", answer: "two")
    #expect(try await tablet.texts(is: ["first", "one", "second", "two"]))
    try await tablet.sync.sync()
    #expect(try await phone.texts(is: ["first", "one", "second", "two"]))
}

@Test func aStaleClaimFetchesOnceOverTheSocket() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    relay.dropSockets()
    #expect(await eventually { await tablet.node.engine.connection == .disconnected })
    try await turn(phone, "first", answer: "one")
    try await phone.sync.sync()
    let before = relay.withState { $0.clientMessages["chat.fetch"] ?? 0 }
    try await turn(tablet, "second", answer: "two")
    #expect(relay.withState { $0.clientMessages["chat.fetch"] ?? 0 } == before + 1)
    #expect(try await tablet.texts(is: ["first", "one", "second", "two"]))
}

@Test func aLiveFrameAheadOfTheFetchReplyDoesNotEndTheCatchUp() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    relay.withState { $0.suppressChatFanOut = true }
    try await turn(phone, "first", answer: "one")
    try await phone.sync.sync()
    relay.withState { $0.liveChatBeforeFetchReply = true }
    try await tablet.sync.prepareTurn(conversation: "home", turnId: try tablet.store.beginAgentRun(conversationId: try tablet.home, text: "x").run.userMessageId)
    #expect(relay.withState { $0.clientMessages["chat.fetch"] ?? 0 } == 2)
    #expect(try tablet.store.chatCursor() == 2)
    #expect(try await tablet.texts(is: ["first", "one", "x"]))
}

@Test func chatIsAcknowledgedOnlyAfterItIsStored() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    try await tablet.store.writer.write { try $0.execute(sql: "CREATE TRIGGER refuseChat BEFORE INSERT ON chatInbox BEGIN SELECT RAISE(ABORT, 'full'); END") }
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    #expect(await eventually { await tablet.node.engine.connection == .disconnected })
    #expect(relay.withState { $0.clientMessages["chat.ack"] ?? 0 } == 0)
    #expect(try tablet.store.chatCursor() == 0)
}

@Test func startingATurnWhileAnotherDeviceRepliesFails() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    let running = try phone.store.beginAgentRun(conversationId: try phone.home, text: "hi")
    try await phone.sync.prepareTurn(conversation: "home", turnId: running.run.userMessageId)
    await #expect(throws: ChatSyncError.busy) { try await tablet.sync.prepareTurn(conversation: "home", turnId: EntityID()) }
}

@Test func turnsOfOtherAccountsStayApart() async throws {
    let relay = FakeRelay()
    let (phone, stranger) = (try await Device(relay), try await Device(relay, user: "bob"))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    try await Task.sleep(for: .milliseconds(100))
    #expect(try stranger.texts().isEmpty)
}

@Test func deviceOutsideAnAccountRunsTurnsWithoutSyncing() async throws {
    let relay = FakeRelay()
    let store = try LedgerStore.inMemory()
    let sync = ChatSync(store: store, client: makeClient(relay, actorId: store.actorId))
    let prepared = try store.beginAgentRun(conversationId: try store.openConversation(scope: .home).id, text: "hi")
    try await sync.prepareTurn(conversation: "home", turnId: prepared.run.userMessageId)
    try store.finishAgentRun(conversationId: prepared.run.conversationId, runId: prepared.run.id, status: .failed, error: "x")
    #expect(try store.chatUploads().isEmpty)
}

private func localTurn(_ device: Device, _ text: String, answer: String) throws {
    let prepared = try device.store.beginAgentRun(conversationId: try device.home, text: text)
    let input = try JSONSerialization.jsonObject(with: Data(try #require(prepared.inputJSON).utf8)) as! [String: Any]
    try device.store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: input["id"] as! String,
                                            payload: String(decoding: try JSONSerialization.data(withJSONObject: input["message"]!), as: UTF8.self))
    try device.store.checkpointAgentMessage(conversationId: prepared.run.conversationId, runId: prepared.run.id, id: prepared.run.id.description + ":1", payload: reply(answer))
    try device.store.finishAgentRun(conversationId: prepared.run.conversationId, runId: prepared.run.id, status: .complete)
}

@Test func historyMovesToANewDeviceOfTheAccount() async throws {
    let relay = FakeRelay()
    let (phone, other) = (try await Device(relay), try await Device(relay))
    try localTurn(phone, "on device", answer: "kept")
    try await turn(phone, "in cloud", answer: "synced")
    try await phone.sync.sync()
    #expect(try await other.texts(is: ["in cloud", "synced"]))
    let fresh = try await Device(relay)
    let transfer = try await fresh.sync.requestHistory()
    #expect(transfer.deviceId == fresh.store.actorId)
    try await phone.sync.sendHistory(transfer)
    #expect(try await fresh.texts(is: ["in cloud", "synced"]))
    #expect(try await other.texts(is: ["in cloud", "synced"]))
}

@Test func onlyTheFirstDeviceSendsTheHistory() async throws {
    let relay = FakeRelay()
    let (phone, tablet, fresh) = (try await Device(relay), try await Device(relay), try await Device(relay))
    try await turn(phone, "a", answer: "b")
    try await phone.sync.sync()
    #expect(try await tablet.texts(is: ["a", "b"]))
    try await turn(tablet, "c", answer: "d")
    let transfer = try await fresh.sync.requestHistory()
    try await phone.sync.sendHistory(transfer)
    try await tablet.sync.sendHistory(transfer)
    #expect(try await fresh.texts(is: ["a", "b", "c", "d"]))
}

@Test func aTurnTheRelayRefusesIsSkippedAndSyncGoesOn() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    try await turn(tablet, "from tablet", answer: "ok")
    try await tablet.sync.sync()
    try await turn(phone, "too big", answer: "refused")
    relay.withState { $0.refuseChatPublish = true }
    try await phone.sync.sync()
    #expect(try phone.store.chatUploads().isEmpty)
    #expect(try phone.texts().contains("from tablet"))
}

@Test func aTransferThatFailedIsOfferedAgain() async throws {
    let relay = FakeRelay()
    let (phone, fresh) = (try await Device(relay), try await Device(relay))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    let transfer = try await fresh.sync.requestHistory()
    let asked = Counter()
    await phone.sync.onTransferRequest { _ in await asked.bump(); return true }
    relay.withState { $0.offline = true }
    await phone.sync.transferRequested(transfer)
    relay.withState { $0.offline = false }
    await phone.sync.transferRequested(transfer)
    #expect(await asked.value == 2)
    #expect(try await fresh.texts(is: ["hi", "hello"]))
}

private actor Counter {
    var value = 0
    func bump() { value += 1 }
}

@Test func overlappingSyncsAllFinishAndLeaveTheActorFree() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try await Device(relay), try await Device(relay))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    let finished = try await withThrowingTaskGroup(of: Bool.self) { group in
        group.addTask {
            try await withThrowingTaskGroup(of: Void.self) { syncs in
                for _ in 0..<6 { syncs.addTask { try await tablet.sync.sync() } }
                try await syncs.waitForAll()
            }
            try await tablet.sync.prepareTurn(conversation: "home", turnId: try tablet.store.beginAgentRun(conversationId: try tablet.home, text: "next").run.userMessageId)
            return true
        }
        group.addTask {
            try await Task.sleep(for: .seconds(10))
            return false
        }
        let first = try await group.next()!
        group.cancelAll()
        return first
    }
    #expect(finished)
    #expect(try tablet.texts().prefix(2) == ["hi", "hello"])
}
