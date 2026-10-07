import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
@testable import LedgerSync
import Testing

private struct Device {
    let store: LedgerStore
    let sync: ChatSync

    init(_ relay: FakeRelay, user: String = "alice") throws {
        store = try LedgerStore.inMemory()
        sync = ChatSync(store: store, client: makeClient(relay, actorId: store.actorId))
        relay.bind(store.actorId, to: user)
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
    let (phone, tablet) = (try Device(relay), try Device(relay))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    try await tablet.sync.sync()
    #expect(try tablet.texts() == ["hi", "hello"])
    #expect(relay.withState { $0.chatCursors[tablet.store.actorId.description] } == 1)
    try await phone.sync.sync()
    #expect(relay.withState { $0.chatEvents.count } == 1)
}

@Test func photoTravelsWithItsTurn() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
    let photo = Data("jpeg bytes".utf8)
    try await turn(phone, "this", answer: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: photo)])
    try await phone.sync.sync()
    try await phone.sync.sync()
    #expect(relay.withState { $0.requests.filter { $0.hasPrefix("PUT /api/chat/blobs/") }.count } == 1)
    try await tablet.sync.sync()
    let images = try await tablet.store.writer.read { try String.fetchAll($0, sql: "SELECT CAST(id AS TEXT) FROM messageImage") }
    #expect(images.count == 1)
    #expect(try await tablet.store.writer.read { try MessageImageFile.read($0, tablet.store.attachmentDirectory, id: images[0]) } == photo)
}

@Test func photoMissingFromTheRelayShowsUnavailable() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
    try await turn(phone, "this", answer: "a receipt", images: [AgentImage(mimeType: "image/jpeg", data: Data("jpeg".utf8))])
    try await phone.sync.sync()
    relay.withState { $0.chatBlobs.removeAll() }
    try await tablet.sync.sync()
    #expect(try tablet.texts() == ["this", "a receipt"])
    #expect(try await tablet.store.writer.read { try Int.fetchOne($0, sql: "SELECT COUNT(*) FROM messageImage WHERE removedAt IS NOT NULL") } == 1)
}

@Test func startingATurnCatchesUpWithNewerTurnsFirst() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
    try await turn(phone, "first", answer: "one")
    try await phone.sync.sync()
    try await turn(tablet, "second", answer: "two")
    #expect(try tablet.texts() == ["first", "one", "second", "two"])
    try await tablet.sync.sync()
    try await phone.sync.sync()
    #expect(try phone.texts() == ["first", "one", "second", "two"])
}

@Test func startingATurnWhileAnotherDeviceRepliesFails() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
    let running = try phone.store.beginAgentRun(conversationId: try phone.home, text: "hi")
    try await phone.sync.prepareTurn(conversation: "home", turnId: running.run.userMessageId)
    await #expect(throws: ChatSyncError.busy) { try await tablet.sync.prepareTurn(conversation: "home", turnId: EntityID()) }
}

@Test func turnsOfOtherAccountsStayApart() async throws {
    let relay = FakeRelay()
    let (phone, stranger) = (try Device(relay), try Device(relay, user: "bob"))
    try await turn(phone, "hi", answer: "hello")
    try await phone.sync.sync()
    try await stranger.sync.sync()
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
    let (phone, other) = (try Device(relay), try Device(relay))
    try localTurn(phone, "on device", answer: "kept")
    try await turn(phone, "in cloud", answer: "synced")
    try await phone.sync.sync()
    try await other.sync.sync()
    let fresh = try Device(relay)
    let transfer = try await fresh.sync.requestHistory()
    #expect(transfer.deviceId == fresh.store.actorId)
    try await phone.sync.sendHistory(transfer)
    try await fresh.sync.sync()
    #expect(try fresh.texts() == ["in cloud", "synced"])
    try await other.sync.sync()
    #expect(try other.texts() == ["in cloud", "synced"])
}

@Test func onlyTheFirstDeviceSendsTheHistory() async throws {
    let relay = FakeRelay()
    let (phone, tablet, fresh) = (try Device(relay), try Device(relay), try Device(relay))
    try await turn(phone, "a", answer: "b")
    try await phone.sync.sync()
    try await turn(tablet, "c", answer: "d")
    let transfer = try await fresh.sync.requestHistory()
    try await phone.sync.sendHistory(transfer)
    try await tablet.sync.sendHistory(transfer)
    try await fresh.sync.sync()
    #expect(try fresh.texts() == ["a", "b"])
}

@Test func aTurnTheRelayRefusesIsSkippedAndSyncGoesOn() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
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
    let (phone, fresh) = (try Device(relay), try Device(relay))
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
    try await fresh.sync.sync()
    #expect(try fresh.texts() == ["hi", "hello"])
}

private actor Counter {
    var value = 0
    func bump() { value += 1 }
}

@Test func parsesTransferEvents() {
    var parser = SyncEventParser()
    let device = EntityID()
    #expect(parser.feed("event: transfer") == nil)
    #expect(parser.feed(#"data: {"id":"t1","deviceId":"\#(device.description)"}"#) == .transfer(ChatTransfer(id: "t1", deviceId: device)))
}

@Test func parsesChatEvents() {
    var parser = SyncEventParser()
    #expect(parser.feed("event: chat") == nil)
    #expect(parser.feed(#"data: {"seq":4}"#) == .chat(seq: 4))
}

@Test func overlappingSyncsAllFinishAndLeaveTheActorFree() async throws {
    let relay = FakeRelay()
    let (phone, tablet) = (try Device(relay), try Device(relay))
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
