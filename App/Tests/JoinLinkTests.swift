import XCTest
@testable import Nyatabi

final class JoinLinkTests: XCTestCase {
    func testReadsTheTokenFromBothLinkForms() throws {
        XCTAssertEqual(JoinLink.token(from: try XCTUnwrap(URL(string: "nyatabi://join?token=abc_DEF-1"))), "abc_DEF-1")
        XCTAssertEqual(JoinLink.token(from: try XCTUnwrap(URL(string: "https://api.nyatabi.app/join/abc_DEF-1"))), "abc_DEF-1")
    }

    func testIgnoresOtherLinks() throws {
        for text in ["https://evil.example/join/abc", "https://api.nyatabi.app/join", "https://api.nyatabi.app/join/abc/extra", "nyatabi://open?token=abc"] {
            XCTAssertNil(JoinLink.token(from: try XCTUnwrap(URL(string: text))), text)
        }
    }

    func testBuildsTheUniversalLink() {
        XCTAssertEqual(JoinLink.url(token: "abc").absoluteString, "https://api.nyatabi.app/join/abc")
    }
}
