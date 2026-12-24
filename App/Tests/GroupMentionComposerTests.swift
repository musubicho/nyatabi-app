import XCTest
@testable import Nyatabi

@MainActor
final class GroupMentionComposerTests: XCTestCase {
    func testChoosingAMentionKeepsTheFormattingBeforeIt() {
        let composer = ChatComposerView()
        composer.setMarkdown("**Day 1**\n\n- snacks with @Ko")
        XCTAssertTrue(composer.completeMention("Kobayashi"))
        XCTAssertEqual(composer.markdown, "**Day 1**\n\n- snacks with @Kobayashi")
        XCTAssertTrue(composer.text.hasSuffix("@Kobayashi "))
    }

    func testCompletingWithoutAnAtSignChangesNothing() {
        let composer = ChatComposerView()
        composer.setMarkdown("**plain**")
        XCTAssertFalse(composer.completeMention("Kobayashi"))
        XCTAssertEqual(composer.markdown, "**plain**")
    }

    func testQueryIsReadFromTheShownText() {
        let composer = ChatComposerView()
        composer.setMarkdown("**see** @Ko")
        XCTAssertEqual(GroupChatViewController.mentionQuery(in: composer.text), "Ko")
    }
}
