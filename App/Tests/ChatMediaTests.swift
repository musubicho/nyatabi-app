import LedgerDomain
import LedgerPersistence
import UIKit
import XCTest
@testable import Nyatabi

@MainActor
final class ChatMediaTests: XCTestCase {
    func testThePhotosOfTheWholeConversationOpenInOrderWithoutDeletedOnes() {
        let first = EntityID(rawValue: 10), second = EntityID(rawValue: 20)
        let thumbnail = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 3)).image { _ in }
        let turns: [ChatMedia.Turn] = [
            ChatMedia.Turn(messageId: first, sentAt: Date(), photos: [.init(id: EntityID(rawValue: 11), thumbnail: thumbnail, thumbhash: nil, removed: false),
                                                                     .init(id: EntityID(rawValue: 12), thumbnail: nil, thumbhash: nil, removed: true)]),
            ChatMedia.Turn(messageId: second, sentAt: Date(), photos: [.init(id: EntityID(rawValue: 21), thumbnail: nil,
                                                                             thumbhash: "HBkSHYSIeHiPiHh8eJd4eTN0EEQG", removed: false)]),
        ]
        let items = ChatMedia.items(turns, place: "Kyoto") { _ in nil }
        XCTAssertEqual(items.map(\.id), [ChatMedia.id(first, 0), ChatMedia.id(second, 0)])
        XCTAssertEqual(ChatMedia.position(of: second, photo: 0, in: items), 1)
        XCTAssertEqual(items.first?.header?.subtitle?.contains("Kyoto"), true)
        guard case let .image(source)? = items.last?.content else { return XCTFail("not an image") }
        XCTAssertNotNil(source.placeholder)
    }
}
