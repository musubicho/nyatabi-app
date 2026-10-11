import LedgerDomain
import LedgerPersistence
import XCTest
@testable import Nyatabi

@MainActor
final class GroupMediaTests: XCTestCase {
    private let ledger = EntityID(rawValue: 77)
    private let me = GroupIdentity(deviceId: EntityID(rawValue: 1), userId: nil)

    private func photo(_ sha: String, deleted: Bool = false) -> GroupImage {
        GroupImage(sha256: sha, thumb: "t\(sha)", thumbhash: "HBkSHYSIeHiPiHh8eJd4eTN0EEQG", width: 4, height: 3, deleted: deleted ? true : nil)
    }

    private func message(_ id: Int64, _ images: [GroupImage], body: String = "", recalled: Bool = false) -> GroupMessage {
        GroupMessage(id: EntityID(rawValue: id), ledgerId: ledger, ordinal: id, seq: id, senderUserId: nil, senderDeviceId: EntityID(rawValue: 2),
                     senderParticipantId: "p2", senderName: "百合", kind: .image, body: body, mentions: [], replyTo: nil, images: images, reactions: [:],
                     createdAt: Date(timeIntervalSince1970: 1_791_700_000), editedAt: nil, deletedAt: recalled ? Date() : nil)
    }

    func testItemsCoverEveryVisiblePhotoInTheChatInOrder() {
        let draft = GroupDraft(id: EntityID(rawValue: 9), ledgerId: ledger, body: "", mentions: [], replyTo: nil,
                               images: [GroupDraftImage(sha256: "e", thumb: "te", thumbhash: "h", width: 4, height: 3, file: "e.jpg", thumbFile: "te.jpg")],
                               participantId: "p1", senderName: "innei", createdAt: Date())
        let entries = GroupMedia.entries(messages: [message(101, [photo("a"), photo("b", deleted: true)], body: "到了"), message(102, [photo("c")]),
                                                message(103, [photo("d")], recalled: true)],
                                     drafts: [draft], people: GroupPeople(), me: me, trip: "Kyoto", directory: FileManager.default.temporaryDirectory)
        let items = entries.map(\.item)
        XCTAssertEqual(items.map(\.id), [GroupMedia.id(EntityID(rawValue: 101), 0), GroupMedia.id(EntityID(rawValue: 102), 0), GroupMedia.id(EntityID(rawValue: 9), 0)])
        XCTAssertEqual(GroupMedia.position(of: EntityID(rawValue: 102), picture: 0, in: entries), 1)
        XCTAssertEqual(entries.map(\.mine), [false, false, true])
        XCTAssertEqual(items.first?.caption, "到了")
        XCTAssertEqual(items.first?.header?.title, "百合")
        XCTAssertTrue(items.first?.header?.subtitle?.contains("Kyoto") == true)
        XCTAssertEqual(items.last?.header?.title, "innei")
    }

    func testABubbleTileShowsTheThumbHashBeforeTheThumbnailArrives() {
        XCTAssertNotNil(GroupPictureView.placeholder(for: .remote(photo("a"))))
        XCTAssertNil(GroupPictureView.placeholder(for: .remote(photo("a", deleted: true))))
    }
}
