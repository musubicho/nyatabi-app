import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

private let ledger = EntityID(rawValue: 42)
private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: "me")
private let peerDevice = EntityID(rawValue: 2)

private func message(_ ordinal: Int64, seq: Int64? = nil, body: String = "hi", from device: EntityID = peerDevice, user: String? = "peer", recalled: Bool = false) -> GroupMessage {
    GroupMessage(id: EntityID(rawValue: 1000 + ordinal), ledgerId: ledger, ordinal: ordinal, seq: seq ?? ordinal, senderUserId: user, senderDeviceId: device,
                 senderParticipantId: "p", senderName: "Peer", kind: .text, body: body, mentions: [], replyTo: nil, images: [], reactions: [:],
                 createdAt: Date(timeIntervalSince1970: Double(ordinal)), editedAt: nil, deletedAt: recalled ? Date() : nil)
}

@Test func appliesAFrameThatContinuesTheCursorAndReportsOnlyNewRows() throws {
    let store = try GroupStore.inMemory()
    #expect(try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1), message(2)]) == .applied(inserted: [message(1), message(2)]))
    #expect(try store.state(ledgerId: ledger)?.cursor == 2)

    let edited = message(1, seq: 3, body: "edited")
    #expect(try store.apply(ledgerId: ledger, prevSeq: 2, messages: [edited]) == .applied(inserted: []))
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).map(\.body) == ["edited", "hi"])
    #expect(try store.state(ledgerId: ledger)?.cursor == 3)
}

@Test func reportsAGapWithoutApplyingWhenAFrameStartsPastTheCursor() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1)])
    #expect(try store.apply(ledgerId: ledger, prevSeq: 2, messages: [message(3)]) == .gap)
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).count == 1)
    #expect(try store.state(ledgerId: ledger)?.cursor == 1)
}

@Test func outOfOrderAndOverlappingFramesConvergeWithoutRegressingNewerRows() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1)])
    #expect(try store.apply(ledgerId: ledger, prevSeq: 2, messages: [message(1, seq: 3, body: "v3")]) == .gap)
    _ = try store.apply(ledgerId: ledger, prevSeq: 1, messages: [message(2)])
    _ = try store.apply(ledgerId: ledger, prevSeq: 1, messages: [message(2), message(1, seq: 3, body: "v3")])
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1, seq: 1, body: "old")])
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).map(\.body) == ["v3", "hi"])
    #expect(try store.state(ledgerId: ledger)?.cursor == 3)
}

@Test func resetReplacesTheCacheAndPagesFillHistoryWithoutMovingTheCursor() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1)])
    try store.reset(ledgerId: ledger, lastSeq: 900, messages: [message(300, seq: 899), message(299, seq: 700)], more: true)
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).map(\.ordinal) == [299, 300])
    #expect(try store.state(ledgerId: ledger).map { ($0.cursor, $0.historyComplete) }! == (900, false))

    try store.page(ledgerId: ledger, messages: [message(298, seq: 600)], more: false)
    #expect(try store.messages(ledgerId: ledger, before: 299, limit: 10).map(\.ordinal) == [298])
    #expect(try store.state(ledgerId: ledger).map { ($0.cursor, $0.historyComplete) }! == (900, true))
}

@Test func countsUnreadFromTheServerBaseAndNewerMessagesThatAreNotMine() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: (1...4).map { message($0) })
    try store.member(GroupMemberUpdate(ledgerId: ledger, readOrdinal: 1, mutedUntil: nil, unread: 3, asOfOrdinal: 4))
    _ = try store.apply(ledgerId: ledger, prevSeq: 4, messages: [message(5), message(6, from: me.deviceId, user: "me"), message(7, recalled: true), message(8, from: EntityID(rawValue: 9), user: "me")])
    #expect(try store.unread(ledgerId: ledger, me: me) == 4)

    _ = try store.apply(ledgerId: ledger, prevSeq: 8, messages: [message(2, seq: 9, body: "edited")])
    #expect(try store.unread(ledgerId: ledger, me: me) == 4)

    #expect(try store.markRead(ledgerId: ledger, ordinal: 8))
    #expect(try store.unread(ledgerId: ledger, me: me) == 0)
    #expect(try !store.markRead(ledgerId: ledger, ordinal: 3))
}

@Test func keepsDraftsInOrderUntilSentAndDropsThemWithTheLedger() throws {
    let store = try GroupStore.inMemory()
    let first = GroupDraft(id: EntityID(rawValue: 1), ledgerId: ledger, body: "one", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me", createdAt: Date(timeIntervalSince1970: 1))
    let second = GroupDraft(id: EntityID(rawValue: 2), ledgerId: ledger, body: "two", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me", createdAt: Date(timeIntervalSince1970: 2))
    try store.enqueue(second)
    try store.enqueue(first)
    try store.setDraft(first.id, state: .failed, error: "NOT_MEMBER")
    #expect(try store.drafts().map(\.body) == ["one", "two"])
    #expect(try store.drafts().first?.error == "NOT_MEMBER")

    try store.removeDraft(second.id)
    #expect(try store.drafts().map(\.body) == ["one"])
    try store.forget(ledgerId: ledger)
    #expect(try store.drafts().isEmpty)
}

@Test func wipeEmptiesEverything() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1)])
    try store.wipe()
    #expect(try store.states().isEmpty)
    #expect(try store.messages(ledgerId: ledger, before: nil, limit: 10).isEmpty)
}

@Test func aRowThatArrivesForAQueuedDraftRetiresTheDraftInTheSameWrite() throws {
    let store = try GroupStore.inMemory()
    func draft(_ ordinal: Int64) -> GroupDraft {
        GroupDraft(id: message(ordinal).id, ledgerId: ledger, body: "mine", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me",
                   createdAt: Date(timeIntervalSince1970: Double(ordinal)))
    }
    for ordinal in Int64(1)...3 { try store.enqueue(draft(ordinal)) }

    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [message(1)])
    #expect(try store.drafts().map(\.id) == [message(2).id, message(3).id])
    try store.reset(ledgerId: ledger, lastSeq: 2, messages: [message(2)], more: true)
    #expect(try store.drafts().map(\.id) == [message(3).id])
    try store.page(ledgerId: ledger, messages: [message(3)], more: false)
    #expect(try store.drafts().isEmpty)
}

private func located(_ ordinal: Int64, kind: GroupMessage.Kind, location: GroupLocation?, recalled: Bool = false) -> GroupMessage {
    var result = message(ordinal, recalled: recalled)
    result.kind = kind
    result.location = location
    return result
}

private let now = Date(timeIntervalSince1970: 1_000_000)

private func live(_ ordinal: Int64 = 1, expiresIn: TimeInterval = 600, stopped: Bool = false, recalled: Bool = false) -> GroupMessage {
    located(ordinal, kind: .liveLocation, location: .live(GroupLive(startedAt: now, expiresAt: now.addingTimeInterval(expiresIn), stoppedAt: stopped ? now : nil)), recalled: recalled)
}

@Test func roundTripsBothLocationKindsThroughTheStore() throws {
    let store = try GroupStore.inMemory()
    let point = GroupPoint(lat: 34.6687, lng: 135.5013, accuracy: 12, name: "Dotonbori", address: "Osaka", providerId: "abc", provider: "apple")
    let placed = located(1, kind: .location, location: .point(point))
    let sharing = live(2)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [placed, sharing])
    let stored = try store.messages(ledgerId: ledger, before: nil, limit: 10)
    #expect(stored.map(\.location) == [.point(point), sharing.location])
    #expect(stored.map(\.kind) == [.location, .liveLocation])
}

@Test func aRecalledStaticLocationWithoutPayloadStoresAndRecalledLiveKeepsItsLocation() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [located(1, kind: .location, location: nil, recalled: true), live(2, recalled: true)])
    let stored = try store.messages(ledgerId: ledger, before: nil, limit: 10)
    #expect(stored[0].location == nil && stored[0].isRecalled)
    #expect(stored[1].location != nil && stored[1].isRecalled)
}

@Test func aStopArrivesAsANewerRowAndReplacesTheLiveLocation() throws {
    let store = try GroupStore.inMemory()
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [live(1)])
    var stopped = live(1, stopped: true)
    stopped.seq = 2
    _ = try store.apply(ledgerId: ledger, prevSeq: 1, messages: [stopped])
    let stored = try #require(try store.message(id: stopped.id))
    #expect(!stored.isActiveLive(at: now))
}

@Test func computesWhetherALiveLocationIsStillActive() {
    #expect(live().isActiveLive(at: now))
    #expect(!live(stopped: true).isActiveLive(at: now))
    #expect(!live(expiresIn: 600).isActiveLive(at: now.addingTimeInterval(600)))
    #expect(!live(expiresIn: 600).isActiveLive(at: now.addingTimeInterval(601)))
    #expect(!live(recalled: true).isActiveLive(at: now))
    #expect(!message(1).isActiveLive(at: now))
    #expect(!located(1, kind: .location, location: .point(GroupPoint(lat: 0, lng: 0))).isActiveLive(at: now))
}

@Test func keepsLocationDraftsWithTheirKindAndPayload() throws {
    let store = try GroupStore.inMemory()
    let point = GroupDraft(id: EntityID(rawValue: 1), ledgerId: ledger, body: "", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me",
                           createdAt: Date(timeIntervalSince1970: 1), kind: .location, location: .point(GroupPoint(lat: 1, lng: 2, name: "Here")))
    let plain = GroupDraft(id: EntityID(rawValue: 2), ledgerId: ledger, body: "hi", mentions: [], replyTo: nil, images: [], participantId: "p", senderName: "Me",
                           createdAt: Date(timeIntervalSince1970: 2))
    try store.enqueue(point)
    try store.enqueue(plain)
    let drafts = try store.drafts()
    #expect(drafts.map(\.kind) == [.location, .text])
    #expect(drafts[0].location == point.location)
    #expect(drafts[1].location == nil)
}

@Test func upgradesAV1DatabaseKeepingItsRowsAndDrafts() throws {
    let queue = try DatabaseQueue()
    try GroupStore.migrator.migrate(queue, upTo: "group-v1")
    try queue.write { db in
        try db.execute(sql: """
            INSERT INTO groupMessage (id, ledgerId, ordinal, seq, senderUserId, senderDeviceId, senderParticipantId, senderName, kind, body, mentions, replyTo,
              images, reactions, createdAt, editedAt, deletedAt) VALUES (1, 42, 1, 1, NULL, 2, 'p', 'Peer', 'text', 'old', '[]', NULL, '[]', '{}', 1000, NULL, NULL);
            INSERT INTO groupDraft (id, ledgerId, body, mentions, replyTo, images, participantId, senderName, createdAt, state, error)
              VALUES (5, 42, 'queued', '[]', NULL, '[]', 'p', 'Me', 1000, 'queued', NULL);
            """)
    }
    let store = try GroupStore(writer: queue)
    let stored = try store.messages(ledgerId: ledger, before: nil, limit: 10)
    #expect(stored.map(\.body) == ["old"] && stored[0].location == nil)
    let drafts = try store.drafts()
    #expect(drafts.map(\.body) == ["queued"] && drafts[0].kind == .text && drafts[0].location == nil)
}

@Test(.timeLimit(.minutes(1))) func observesOnlyLiveLocationsSentFromThisDeviceAndFollowsTheirStop() async throws {
    let store = try GroupStore.inMemory()
    var mine = live(1)
    mine.senderDeviceId = me.deviceId
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [mine, live(2), message(3, from: me.deviceId)])
    var rows = store.liveLocations(sentFrom: me.deviceId).makeAsyncIterator()
    #expect(try await rows.next()?.map(\.id) == [mine.id])
    var stopped = mine
    stopped.seq = 4
    stopped.location = .live(GroupLive(startedAt: now, expiresAt: now.addingTimeInterval(600), stoppedAt: now))
    _ = try store.apply(ledgerId: ledger, prevSeq: 3, messages: [stopped])
    #expect(try await rows.next()?.first?.isActiveLive(at: now) == false)
}

@Test(.timeLimit(.minutes(1))) func observesEveryLiveLocationOfOneLedgerAndDropsARecall() async throws {
    let store = try GroupStore.inMemory()
    var elsewhere = live(4)
    elsewhere.ledgerId = EntityID(rawValue: 43)
    _ = try store.apply(ledgerId: ledger, prevSeq: 0, messages: [live(1), message(2), live(3, recalled: true)])
    _ = try store.apply(ledgerId: elsewhere.ledgerId, prevSeq: 0, messages: [elsewhere])
    var rows = store.liveLocations(ledgerId: ledger).makeAsyncIterator()
    #expect(try await rows.next()?.map(\.id) == [live(1).id])
    var recalled = live(1, recalled: true)
    recalled.seq = 4
    _ = try store.apply(ledgerId: ledger, prevSeq: 3, messages: [recalled])
    #expect(try await rows.next()?.isEmpty == true)
}
