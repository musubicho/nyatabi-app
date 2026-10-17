import Foundation
import LedgerDomain
import LedgerPersistence
@testable import LedgerSync
import Synchronization
import Testing

private let ledger = EntityID(rawValue: 77)
private let myDevice = EntityID(rawValue: 1)
private let peer = EntityID(rawValue: 2)

private final class Wire: Sendable {
    let sent = Mutex<[SyncOutbound]>([])
    let banners = Mutex<[GroupMessage]>([])
    let uploads = Mutex<[[String]]>([])
    let uploadError = Mutex<Error?>(nil)

    var frames: [SyncOutbound] { sent.withLock { $0 } }
    func clear() { sent.withLock { $0.removeAll() } }
    func types() -> [String] { frames.map(\.type) }
}

private func makeSync(presenceInterval: Duration = .seconds(30), retryDelay: Duration = .seconds(5)) throws -> (GroupSync, Wire, GroupStore) {
    let store = try GroupStore.inMemory()
    let wire = Wire()
    let sync = GroupSync(store: store, deviceId: myDevice, draftDirectory: FileManager.default.temporaryDirectory,
                         timing: GroupTiming(readDelay: .milliseconds(30), reactDelay: .milliseconds(30), ackTimeout: .milliseconds(300),
                                             presenceInterval: presenceInterval, retryDelay: retryDelay),
                         uploader: { _, images, _ in
                             wire.uploads.withLock { $0.append(images.map(\.sha256)) }
                             if let error = wire.uploadError.withLock({ $0 }) { throw error }
                         })
    sync.link.withLock { $0 = { message in wire.sent.withLock { $0.append(message) } } }
    return (sync, wire, store)
}

private func row(_ ordinal: Int64, seq: Int64? = nil, from device: EntityID = peer, body: String = "hi") -> GroupMessage {
    GroupMessage(id: EntityID(rawValue: 500 + ordinal), ledgerId: ledger, ordinal: ordinal, seq: seq ?? ordinal, senderUserId: nil, senderDeviceId: device,
                 senderParticipantId: "p", senderName: "Peer", kind: .text, body: body, mentions: [], replyTo: nil, images: [], reactions: [:],
                 createdAt: Date(timeIntervalSince1970: 1), editedAt: nil, deletedAt: nil)
}

private func online(_ sync: GroupSync, _ wire: Wire) async {
    await sync.handshaking()
    await sync.connected()
    _ = await eventually { await sync.isOnline }
    wire.clear()
}

@Test func storesALiveFrameAndAnnouncesOnlyOtherPeoplesNewMessages() async throws {
    let (sync, wire, store) = try makeSync()
    await sync.onLiveMessage { message in wire.banners.withLock { $0.append(message) } }
    await online(sync, wire)

    try await sync.receive(.group(ledgerId: ledger, prevSeq: 0, messages: [row(1), row(2, from: myDevice)], hasMore: false))
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 2, messages: [row(1, seq: 3, body: "edited")], hasMore: false))

    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).map(\.body) == ["edited", "hi"])
    #expect(wire.banners.withLock { $0.map(\.ordinal) } == [1])
}

@Test func handshakeCatchUpNeverAnnouncesMessages() async throws {
    let (sync, wire, _) = try makeSync()
    await sync.onLiveMessage { message in wire.banners.withLock { $0.append(message) } }
    await sync.handshaking()
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 0, messages: [row(1)], hasMore: false))
    try await sync.receive(.groupReset(ledgerId: ledger, lastSeq: 10, messages: [row(9, seq: 10)], more: true))
    await sync.connected()
    #expect(wire.banners.withLock { $0.isEmpty })
}

@Test func fetchesAGapOnceAndContinuesWhileTheReplyHasMore() async throws {
    let (sync, wire, store) = try makeSync()
    await online(sync, wire)
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 0, messages: [row(1)], hasMore: false))
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 3, messages: [row(4)], hasMore: false))
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 4, messages: [row(5)], hasMore: false))
    #expect(wire.frames.map(\.groupFetchAfter) == [1])

    try await sync.receive(.group(ledgerId: ledger, prevSeq: 1, messages: [row(2), row(3)], hasMore: true))
    #expect(wire.frames.map(\.groupFetchAfter) == [1, 3])
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 3, messages: [row(4), row(5)], hasMore: false))
    #expect(wire.frames.count == 2)
    #expect(try store.state(ledgerId: ledger)?.cursor == 5)
}

@Test func queuesDraftsOfflineAndSendsThemInOrderOnceConnected() async throws {
    let (sync, wire, store) = try makeSync()
    let first = try await sync.send(ledgerId: ledger, body: "one", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    let second = try await sync.send(ledgerId: ledger, body: "two", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    #expect(wire.frames.isEmpty)

    await sync.handshaking()
    await sync.connected()
    _ = await eventually { wire.frames.count == 2 }
    #expect(wire.frames.map(\.groupSendBody) == ["one", "two"])
    #expect(try store.drafts().map(\.state) == [.sending, .sending])

    try await sync.receive(.groupAck(msgId: GroupSync.sendMsgId(first), id: first, seq: 1, ordinal: 1))
    #expect(try store.drafts().map(\.id) == [second])
}

@Test func resendsAnUnackedDraftWithTheSameIdAfterAReconnect() async throws {
    let (sync, wire, store) = try makeSync()
    await online(sync, wire)
    let id = try await sync.send(ledgerId: ledger, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    _ = await eventually { wire.frames.count == 1 }
    await sync.disconnected()
    await sync.handshaking()
    await sync.connected()
    _ = await eventually { wire.frames.count == 2 }
    #expect(wire.frames.map(\.groupSendId) == [id, id])
    #expect(try store.drafts().count == 1)
}

@Test func marksADraftFailedWhenTheServerRefusesItOrTheUploadIsOverQuota() async throws {
    let (sync, wire, store) = try makeSync()
    await online(sync, wire)
    let refused = try await sync.send(ledgerId: ledger, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    _ = await eventually { wire.frames.count == 1 }
    await sync.failed(msgId: GroupSync.sendMsgId(refused), code: "NOT_MEMBER")
    #expect(try store.drafts().first.map { ($0.state, $0.error) }! == (.failed, "NOT_MEMBER"))

    wire.uploadError.withLock { $0 = RelayError.rejected(413, "STORAGE_FULL") }
    let photo = GroupDraftImage(sha256: String(repeating: "a", count: 64), thumb: "t", thumbhash: "h", width: 2, height: 1, file: "a.jpg", thumbFile: "t.jpg")
    let full = try await sync.send(ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [photo], participantId: "p", senderName: "Me")
    _ = await eventually { (try? store.drafts().first { $0.id == full }?.state) == .failed }
    #expect(try store.drafts().first { $0.id == full }?.error == "STORAGE_FULL")
    #expect(wire.uploads.withLock { $0 } == [[photo.sha256]])
    #expect(wire.frames.count == 1)

    wire.uploadError.withLock { $0 = nil }
    try await sync.retry(full)
    _ = await eventually { wire.frames.count == 2 }
    #expect(wire.frames.last?.groupSendId == full)
}

@Test func onlineOperationsNeedAConnectionAndResolveOnTheirAck() async throws {
    let (sync, wire, _) = try makeSync()
    await #expect(throws: RelayError.offline) { try await sync.edit(ledgerId: ledger, id: row(1).id, body: "x", mentions: []) }
    #expect(!sync.isConnected)

    await online(sync, wire)
    #expect(sync.isConnected)
    async let edit: Void = sync.edit(ledgerId: ledger, id: row(1).id, body: "x", mentions: [])
    _ = await eventually { wire.frames.count == 1 }
    let msgId = try #require(wire.frames.first?.msgId)
    try await sync.receive(.groupAck(msgId: msgId, id: row(1).id, seq: 2, ordinal: 1))
    try await edit

    let recall = Task { try await sync.recall(ledgerId: ledger, id: row(1).id) }
    _ = await eventually { wire.frames.count == 2 }
    await sync.failed(msgId: wire.frames.last!.msgId!, code: "FORBIDDEN")
    await #expect(throws: GroupSyncError.rejected("FORBIDDEN")) { try await recall.value }

    let late = Task { try await sync.recall(ledgerId: ledger, id: row(1).id) }
    _ = await eventually { wire.frames.count == 3 }
    await sync.disconnected()
    await #expect(throws: RelayError.offline) { try await late.value }
}

@Test func coalescesQuickReactionTogglesIntoTheFinalState() async throws {
    let (sync, wire, store) = try makeSync()
    await online(sync, wire)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [row(1)])
    async let on: Void = sync.react(ledgerId: ledger, id: row(1).id, emoji: "👍", on: true, participantId: "p")
    async let off: Void = sync.react(ledgerId: ledger, id: row(1).id, emoji: "👍", on: false, participantId: "p")
    _ = try await (on, off)
    #expect(wire.frames.isEmpty)

    async let again: Void = sync.react(ledgerId: ledger, id: row(1).id, emoji: "👍", on: true, participantId: "p")
    _ = await eventually { wire.frames.count == 1 }
    try await sync.receive(.groupAck(msgId: wire.frames[0].msgId!, id: row(1).id, seq: 2, ordinal: 1))
    try await again
    #expect(wire.types() == ["group.react"])
}

@Test func sendsTheLatestReadPositionOnceAfterABurstOfReads() async throws {
    let (sync, wire, store) = try makeSync()
    await online(sync, wire)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [row(1), row(2), row(3)])
    await sync.markRead(ledgerId: ledger, ordinal: 1)
    await sync.markRead(ledgerId: ledger, ordinal: 3)
    await sync.markRead(ledgerId: ledger, ordinal: 2)
    _ = await eventually { !wire.frames.isEmpty }
    try await Task.sleep(for: .milliseconds(80))
    #expect(wire.frames.map(\.groupReadOrdinal) == [3])
    #expect(try store.state(ledgerId: ledger)?.readOrdinal == 3)
}

@Test func keepsALocalReadPositionTheServerHasNotSeenAndSendsItAgain() async throws {
    let (sync, wire, store) = try makeSync()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [row(1), row(2), row(3)])
    try store.markRead(ledgerId: ledger, ordinal: 3)
    await sync.handshaking()
    try await sync.receive(.groupMember(GroupMemberUpdate(ledgerId: ledger, readOrdinal: 1, mutedUntil: nil, unread: 2, asOfOrdinal: 3)))
    await sync.connected()
    _ = await eventually { wire.frames.contains { $0.type == "group.read" } }
    #expect(try store.state(ledgerId: ledger)?.readOrdinal == 3)
    #expect(try store.unread(ledgerId: ledger, me: GroupIdentity(deviceId: myDevice, userId: nil)) == 0)
    #expect(wire.frames.compactMap(\.groupReadOrdinal) == [3])
}

@Test func reportsHelloCursorsFromTheCache() async throws {
    let (sync, _, store) = try makeSync()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [row(1), row(2)])
    try store.markRead(ledgerId: ledger, ordinal: 1)
    let mute = Date(timeIntervalSince1970: 4_000_000_000)
    try store.setMuted(ledgerId: ledger, until: mute)
    let cursor = sync.cursor(for: ledger)
    #expect(cursor == GroupCursor(cursor: 2, read: 1, mutedUntil: mute))
    #expect(sync.cursor(for: EntityID(rawValue: 5)) == GroupCursor(cursor: 0, read: 0, mutedUntil: nil))
}

@Test func dropsDraftsButKeepsMessagesWhenRemovedFromTheTrip() async throws {
    let (sync, _, store) = try makeSync()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [row(1)])
    _ = try await sync.send(ledgerId: ledger, body: "late", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    await sync.removed(ledgerId: ledger)
    #expect(try store.drafts().isEmpty)
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).count == 1)
}

@Test func disconnectingClearsTheConnectedFlagReadFromTheMainThread() async throws {
    let (sync, wire, _) = try makeSync()
    await online(sync, wire)
    await sync.disconnected()
    #expect(!sync.isConnected)
}

@Test(.timeLimit(.minutes(1))) func announcesEachConnectAndDisconnectToEveryWatcherOnce() async throws {
    let (sync, wire, _) = try makeSync()
    var first = sync.connectionChanges().makeAsyncIterator()
    var second = sync.connectionChanges().makeAsyncIterator()
    await online(sync, wire)
    await sync.disconnected()
    await sync.disconnected()
    await online(sync, wire)
    #expect(await first.next() == true)
    #expect(await first.next() == false)
    #expect(await first.next() == true)
    #expect(await second.next() == true)
}

@Test func reportsForegroundOnlyWhileConnected() async throws {
    let (sync, wire, _) = try makeSync()
    await sync.setForeground(true)
    #expect(wire.frames.isEmpty)
    await sync.handshaking()
    await sync.connected()
    _ = await eventually { wire.types().contains("presence") }
    await sync.setForeground(false)
    _ = await eventually { wire.frames.filter { $0.type == "presence" }.count == 2 }
    #expect(wire.frames.compactMap(\.presenceForeground) == [true, false])
}

@Test func repeatsForegroundPresenceUntilTheAppLeavesTheForeground() async throws {
    let (sync, wire, _) = try makeSync(presenceInterval: .milliseconds(40))
    await online(sync, wire)
    await sync.setForeground(true)
    #expect(await eventually { wire.frames.filter { $0.presenceForeground == true }.count >= 3 })
    await sync.setForeground(false)
    try await Task.sleep(for: .milliseconds(30))
    let settled = wire.frames.count
    try await Task.sleep(for: .milliseconds(150))
    #expect(wire.frames.count == settled)
    #expect(wire.frames.last?.presenceForeground == false)
}

@Test func encodesGroupFramesAndDecodesServerRows() throws {
    let draft = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "hi", mentions: ["p2"], replyTo: nil,
                           images: [GroupDraftImage(sha256: "ab", thumb: "cd", thumbhash: "HBkS", width: 3, height: 4, file: "f", thumbFile: "g")], participantId: "p", senderName: "Me", createdAt: Date())
    let sent = try JSONSerialization.jsonObject(with: Data(try SyncOutbound.groupSend(msgId: "m", draft: draft, context: .current).encoded().utf8)) as! [String: Any]
    #expect(sent["type"] as? String == "group.send")
    let message = sent["message"] as! [String: Any]
    #expect(message["kind"] as? String == "image")
    #expect((message["images"] as! [[String: Any]]).first?.keys.sorted() == ["height", "sha256", "thumb", "thumbhash", "width"])

    let hello = try JSONSerialization.jsonObject(with: Data(try SyncOutbound.hello(ledgers: [SyncLedgerCursor(id: ledger, cursor: 1, generation: nil,
        group: GroupCursor(cursor: 4, read: 2, mutedUntil: Date(timeIntervalSince1970: 0)))], chatCursor: 0).encoded().utf8)) as! [String: Any]
    let item = (hello["ledgers"] as! [[String: Any]])[0]
    #expect(item["groupCursor"] as? Int == 4 && item["groupRead"] as? Int == 2 && item["groupMutedUntil"] as? String == "1970-01-01T00:00:00.000Z")

    let text = #"{"type":"group","ledgerId":"77","prevSeq":3,"hasMore":false,"messages":[{"id":"501","ordinal":1,"seq":4,"senderUserId":null,"senderDeviceId":"2","senderParticipantId":"p","senderName":"Peer","kind":"text","body":"hi","mentions":[],"replyTo":null,"images":[{"sha256":"ab","thumb":"cd","thumbhash":"HBkS","width":1,"height":2,"deleted":true}],"reactions":{"👍":["p"]},"createdAt":1000,"editedAt":null,"deletedAt":2000}]}"#
    guard case let .group(ledgerId, prevSeq, messages, hasMore)? = try SyncInbound.decode(text) else { Issue.record("not a group frame"); return }
    #expect(ledgerId == ledger && prevSeq == 3 && !hasMore)
    #expect(messages.first?.images.first?.isDeleted == true)
    #expect(messages.first?.images.first.map { [$0.thumb, $0.thumbhash] } == ["cd", "HBkS"])
    #expect(messages.first?.reactions == ["👍": ["p"]])
    #expect(messages.first?.deletedAt == Date(timeIntervalSince1970: 2))

    let member = #"{"type":"group.member","ledgerId":"77","readOrdinal":2,"mutedUntil":"2099-01-01T00:00:00.000Z","unread":1,"asOfOrdinal":3}"#
    guard case let .groupMember(update)? = try SyncInbound.decode(member) else { Issue.record("not a member frame"); return }
    #expect(update.mutedUntil != nil && update.unread == 1)
}

private extension SyncOutbound {
    var groupFetchAfter: Int64? { if case let .groupFetch(_, after) = self { after } else { nil } }
    var groupSendBody: String? { if case let .groupSend(_, draft, _) = self { draft.body } else { nil } }
    var groupSendId: EntityID? { if case let .groupSend(_, draft, _) = self { draft.id } else { nil } }
    var groupReadOrdinal: Int64? { if case let .groupRead(_, ordinal) = self { ordinal } else { nil } }
    var presenceForeground: Bool? { if case let .presence(foreground) = self { foreground } else { nil } }
    var msgId: String? {
        switch self {
        case let .groupSend(msgId, _, _), let .groupEdit(msgId, _, _, _, _), let .groupRecall(msgId, _, _), let .groupLiveStop(msgId, _, _), let .groupReact(msgId, _, _, _, _, _): msgId
        default: nil
        }
    }
}

@Test func aRowThatLandsBeforeItsAckDeletesTheDraftPhoto() async throws {
    let (sync, wire, store) = try makeSync()
    let file = "draft-\(UUID().uuidString).jpg"
    let thumbFile = "thumb-\(UUID().uuidString).jpg"
    let url = FileManager.default.temporaryDirectory.appending(path: file)
    let thumbURL = FileManager.default.temporaryDirectory.appending(path: thumbFile)
    try Data([1]).write(to: url)
    try Data([2]).write(to: thumbURL)
    let id = try await sync.send(ledgerId: ledger, body: "", mentions: [], replyTo: nil,
                                 images: [GroupDraftImage(sha256: "s", thumb: "t", thumbhash: "h", width: 1, height: 1, file: file, thumbFile: thumbFile)],
                                 participantId: "p", senderName: "Me")
    var committed = row(1, from: myDevice)
    committed.id = id
    await online(sync, wire)
    try await sync.receive(.group(ledgerId: ledger, prevSeq: 0, messages: [committed], hasMore: false))
    #expect(try store.drafts().isEmpty)
    #expect(!FileManager.default.fileExists(atPath: url.path))
    #expect(!FileManager.default.fileExists(atPath: thumbURL.path))
}

@Test func refusesAMessageLongerThanTheServerAcceptsBeforeQueueingIt() async throws {
    let (sync, wire, store) = try makeSync()
    let long = String(repeating: "旅", count: GroupSync.bodyLimit + 1)
    await #expect(throws: GroupSyncError.tooLong) {
        try await sync.send(ledgerId: ledger, body: long, mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me")
    }
    #expect(try store.drafts().isEmpty)
    await online(sync, wire)
    await #expect(throws: GroupSyncError.tooLong) { try await sync.edit(ledgerId: ledger, id: row(1).id, body: long, mentions: []) }
    #expect(wire.frames.isEmpty)
}

@Test func retriesAQueuedPhotoAfterATransientUploadFailureWithoutANewSend() async throws {
    let (sync, wire, store) = try makeSync(retryDelay: .milliseconds(40))
    await online(sync, wire)
    wire.uploadError.withLock { $0 = RelayError.server(503) }
    try await sync.send(ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [GroupDraftImage(sha256: "s", thumb: "t", thumbhash: "h", width: 1, height: 1, file: "s.jpg", thumbFile: "t.jpg")],
                        participantId: "p", senderName: "Me")
    _ = await eventually { wire.uploads.withLock { $0.count } >= 1 }
    wire.uploadError.withLock { $0 = nil }

    #expect(await eventually { wire.types().contains("group.send") })
    #expect(try store.drafts().first?.state == .sending)
}

@Test func upgradeRefusalKeepsAQueuedPhotoUntilTheNextConnection() async throws {
    let (sync, wire, store) = try makeSync(retryDelay: .milliseconds(40))
    await online(sync, wire)
    wire.uploadError.withLock { $0 = RelayError.upgradeRequired }
    try await sync.send(ledgerId: ledger, body: "photo", mentions: [], replyTo: nil,
                        images: [GroupDraftImage(sha256: "s", thumb: "t", thumbhash: "h", width: 1, height: 1, file: "s.jpg", thumbFile: "t.jpg")],
                        participantId: "p", senderName: "Me")
    #expect(try await eventually { try store.drafts().first?.state == .queued && wire.uploads.withLock { $0.count } == 1 })
    try await Task.sleep(for: .milliseconds(100))
    #expect(wire.uploads.withLock { $0.count } == 1)
    #expect(!wire.types().contains("group.send"))
    await sync.disconnected()
    wire.uploadError.withLock { $0 = nil }
    await online(sync, wire)
    #expect(await eventually { wire.types().contains("group.send") })
}

private func decodeGroup(_ messages: String) throws -> [GroupMessage] {
    guard case let .group(_, _, rows, _)? = try SyncInbound.decode(#"{"type":"group","ledgerId":"77","prevSeq":0,"messages":[\#(messages)]}"#) else {
        Issue.record("no group frame")
        return []
    }
    return rows
}

private func wireRow(_ id: Int, kind: String, location: String, deletedAt: String = "null") -> String {
    #"{"id":"\#(id)","ordinal":\#(id),"seq":\#(id),"senderUserId":null,"senderDeviceId":"2","senderParticipantId":"p","senderName":"Peer","kind":"\#(kind)","body":"","mentions":[],"replyTo":null,"images":[],"location":\#(location),"reactions":{},"createdAt":1000,"editedAt":null,"deletedAt":\#(deletedAt)}"#
}

@Test func decodesLocationRowsAndTheRecalledVariants() throws {
    let rows = try decodeGroup([
        wireRow(1, kind: "location", location: #"{"lat":34.5,"lng":135.5,"accuracy":10,"name":"Spot"}"#),
        wireRow(2, kind: "liveLocation", location: #"{"startedAt":"2026-10-15T10:00:00.000Z","expiresAt":"2026-10-15T11:00:00.000Z","stoppedAt":"2026-10-15T10:30:00.000Z"}"#),
        wireRow(3, kind: "location", location: "null", deletedAt: "2000"),
        wireRow(4, kind: "liveLocation", location: #"{"startedAt":"2026-10-15T10:00:00.000Z","expiresAt":"2026-10-15T11:00:00.000Z"}"#, deletedAt: "2000"),
    ].joined(separator: ","))
    #expect(rows[0].location == .point(GroupPoint(lat: 34.5, lng: 135.5, accuracy: 10, name: "Spot")))
    guard case let .live(stopped)? = rows[1].location else { Issue.record("no live"); return }
    #expect(stopped.expiresAt.timeIntervalSince(stopped.startedAt) == 3600 && stopped.stoppedAt != nil)
    #expect(rows[2].location == nil && rows[2].isRecalled)
    #expect(rows[3].location != nil && rows[3].isRecalled)
}

@Test func rejectsLocationRowsWithoutTheirPayload() {
    #expect(throws: (any Error).self) { try decodeGroup(wireRow(1, kind: "location", location: "null")) }
    #expect(throws: (any Error).self) { try decodeGroup(wireRow(1, kind: "liveLocation", location: #"{"lat":1,"lng":2}"#)) }
    #expect(throws: (any Error).self) { try decodeGroup(wireRow(1, kind: "pin", location: "null")) }
}

@Test func encodesLocationDraftsAndTheLiveStopFrame() throws {
    let base = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me",
                          createdAt: Date(timeIntervalSince1970: 1))
    var point = base
    point.kind = .location
    point.location = .point(GroupPoint(lat: 1.5, lng: 2.5, name: "Here"))
    var sharing = base
    sharing.kind = .liveLocation
    sharing.location = .live(GroupLive(startedAt: Date(timeIntervalSince1970: 0), expiresAt: Date(timeIntervalSince1970: 3600)))

    func message(_ draft: GroupDraft) throws -> [String: Any] {
        let frame = try JSONSerialization.jsonObject(with: Data(SyncOutbound.groupSend(msgId: "m", draft: draft, context: .current).encoded().utf8)) as? [String: Any]
        return try #require(frame?["message"] as? [String: Any])
    }
    let pointMessage = try message(point)
    #expect(pointMessage["kind"] as? String == "location")
    let pointFields = try #require(pointMessage["location"] as? [String: Any])
    #expect(pointFields["lat"] as? Double == 1.5 && pointFields["name"] as? String == "Here" && pointFields["address"] == nil)
    let liveMessage = try message(sharing)
    #expect(liveMessage["kind"] as? String == "liveLocation")
    #expect((liveMessage["location"] as? [String: Any])?["expiresAt"] as? String == "1970-01-01T01:00:00.000Z")
    #expect((liveMessage["location"] as? [String: Any])?["startedAt"] == nil)
    #expect(try message(base)["location"] == nil)

    let stop = try JSONSerialization.jsonObject(with: Data(SyncOutbound.groupLiveStop(msgId: "m", ledgerId: ledger, id: EntityID(rawValue: 5)).encoded().utf8)) as? [String: Any]
    #expect(stop?["type"] as? String == "group.live.stop" && stop?["id"] as? String == "5" && stop?["ledgerId"] as? String == "77" && stop?["msgId"] as? String == "m")
}

@Test func liveStopResolvesOnAckAndFailsOnRejectionTimeoutAndOffline() async throws {
    let (sync, wire, _) = try makeSync()
    await #expect(throws: RelayError.offline) { try await sync.liveStop(ledgerId: ledger, id: row(1).id) }
    await online(sync, wire)

    let stop = Task { try await sync.liveStop(ledgerId: ledger, id: row(1).id) }
    _ = await eventually { wire.frames.count == 1 }
    #expect(wire.types() == ["group.live.stop"])
    try await sync.receive(.groupAck(msgId: try #require(wire.frames.last?.msgId), id: row(1).id, seq: 2, ordinal: 1))
    try await stop.value

    let rejected = Task { try await sync.liveStop(ledgerId: ledger, id: row(1).id) }
    _ = await eventually { wire.frames.count == 2 }
    await sync.failed(msgId: try #require(wire.frames.last?.msgId), code: "FORBIDDEN")
    await #expect(throws: GroupSyncError.rejected("FORBIDDEN")) { try await rejected.value }

    await #expect(throws: GroupSyncError.timeout) { try await sync.liveStop(ledgerId: ledger, id: row(1).id) }
}

@Test func sendingALiveLocationNeedsAConnectionAndWaitsForTheAck() async throws {
    let (sync, wire, store) = try makeSync()
    let expires = Date().addingTimeInterval(3600)
    await #expect(throws: RelayError.offline) {
        try await sync.sendLiveLocation(ledgerId: ledger, expiresAt: expires, participantId: "p", senderName: "Me")
    }
    #expect(try store.drafts().isEmpty)

    await online(sync, wire)
    let send = Task { try await sync.sendLiveLocation(ledgerId: ledger, expiresAt: expires, participantId: "p", senderName: "Me") }
    _ = await eventually { wire.frames.count == 1 }
    guard case let .groupSend(msgId, draft, _)? = wire.frames.first else { Issue.record("no send"); return }
    #expect(draft.kind == .liveLocation && draft.location != nil)
    try await sync.receive(.groupAck(msgId: msgId, id: draft.id, seq: 1, ordinal: 1))
    #expect(try await send.value == draft.id)
    #expect(try store.drafts().isEmpty)
}

@Test func aStaticLocationQueuesOfflineAndGoesOutOnceOnline() async throws {
    let (sync, wire, store) = try makeSync()
    let id = try await sync.sendLocation(ledgerId: ledger, point: GroupPoint(lat: 1, lng: 2, name: "Here"), participantId: "p", senderName: "Me")
    let queued = try #require(try store.drafts().first)
    #expect(queued.id == id && queued.kind == .location && queued.state == .queued)
    #expect(wire.frames.isEmpty)

    await sync.handshaking()
    await sync.connected()
    _ = await eventually { wire.frames.contains { $0.groupSendId == id } }
    guard case let .groupSend(_, draft, _)? = wire.frames.first(where: { $0.groupSendId == id }) else { Issue.record("not sent"); return }
    #expect(draft.kind == .location && draft.location == .point(GroupPoint(lat: 1, lng: 2, name: "Here")))
}
