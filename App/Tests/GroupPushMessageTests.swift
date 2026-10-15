import UserNotifications
import XCTest
@testable import Nyatabi

final class GroupPushMessageTests: XCTestCase {
    private func push(sender: [String: Any], body: String, locKey: String? = nil, locArgs: [String] = []) -> UNNotificationContent {
        let content = UNMutableNotificationContent()
        content.body = body
        var alert: [String: Any] = ["title": "Osaka"]
        if let locKey { alert["loc-key"] = locKey; alert["loc-args"] = locArgs }
        content.userInfo = [
            "aps": ["alert": alert, "mutable-content": 1],
            "kind": "groupMessage", "ledgerId": "L1", "ledgerName": "Osaka", "messageId": "M1", "sender": sender,
            "members": [["id": "p-mika", "name": "Mika"], ["id": "p-shiro", "name": "Shiro"]],
        ]
        return content
    }

    private let agent: [String: Any] = ["id": "agent", "name": "Musubi", "avatar": NSNull()]

    func testAnAssistantReplyIsSentByTheLocalizedAssistantWithTheOnigiriAndNoNamePrefix() throws {
        let content = push(sender: agent, body: "Musubi: Hi neko!", locKey: "GROUP_AGENT_MESSAGE", locArgs: ["Hi neko!"])
        let message = try XCTUnwrap(GroupPushMessage(content))
        XCTAssertTrue(message.isAgent)
        XCTAssertEqual(message.sender.name, String(localized: "Musubi"))
        XCTAssertEqual(message.intent.sender?.displayName, String(localized: "Musubi"))
        let onigiri = try XCTUnwrap(UIImage(named: "onigiri-cloud"))
        XCTAssertEqual(message.avatar.pngData(), AvatarArtwork.image(name: message.sender.name, sticker: onigiri).pngData())
        XCTAssertNotEqual(message.avatar.pngData(), AvatarArtwork.image(name: message.sender.name, avatar: nil).pngData())
        XCTAssertEqual(message.content(from: content).body, "Hi neko!")
    }

    func testTheLocalizedBodyKeepsAMessageThatStartsLikeAName() throws {
        let content = push(sender: agent, body: "饭团：饭团：好的", locKey: "GROUP_AGENT_MESSAGE", locArgs: ["饭团：好的"])
        XCTAssertEqual(try XCTUnwrap(GroupPushMessage(content)).content(from: content).body, "饭团：好的")
    }

    func testAnAssistantCardSaysItSentASuggestionWithoutRepeatingTheName() throws {
        let content = push(sender: agent, body: "Musubi sent a suggestion", locKey: "GROUP_AGENT_CARD")
        let message = try XCTUnwrap(GroupPushMessage(content))
        XCTAssertTrue(message.isAgent)
        XCTAssertEqual(message.content(from: content).body, String(localized: "Sent a suggestion"))
    }

    func testMemberPushesKeepTheirNameAvatarAndDropTheNamePrefixInEitherColon() throws {
        let sender: [String: Any] = ["id": "p-neko", "name": "neko", "avatar": "dango"]
        let text = push(sender: sender, body: "neko: Lunch at 12?")
        let message = try XCTUnwrap(GroupPushMessage(text))
        XCTAssertFalse(message.isAgent)
        XCTAssertEqual(message.sender.name, "neko")
        XCTAssertEqual(message.avatar.pngData(), AvatarArtwork.image(name: "neko", avatar: "dango").pngData())
        XCTAssertEqual(message.content(from: text).body, "Lunch at 12?")
        let photo = push(sender: sender, body: "neko：[图片]", locKey: "GROUP_PHOTO", locArgs: ["neko"])
        XCTAssertEqual(try XCTUnwrap(GroupPushMessage(photo)).content(from: photo).body, "[图片]")
    }

    func testAPushWithoutASenderIsNotAGroupMessage() {
        let content = UNMutableNotificationContent()
        content.userInfo = ["kind": "groupMessage", "ledgerId": "L1"]
        XCTAssertNil(GroupPushMessage(content))
    }
}
