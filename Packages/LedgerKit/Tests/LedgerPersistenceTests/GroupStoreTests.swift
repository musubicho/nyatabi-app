import Foundation
import LedgerDomain
import LedgerPersistence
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
