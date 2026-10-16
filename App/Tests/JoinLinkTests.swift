import XCTest
@testable import Nyatabi

final class JoinLinkTests: XCTestCase {
    private let hosts = ["nyatabi.app", "api.nyatabi.app"]

    func testReadsTheTokenFromBothLinkForms() throws {
        XCTAssertEqual(JoinLink.token(from: try XCTUnwrap(URL(string: "nyatabi://join?token=abc_DEF-1"))), "abc_DEF-1")
        for host in hosts {
            XCTAssertEqual(JoinLink.token(from: try XCTUnwrap(URL(string: "https://\(host)/join/abc_DEF-1"))), "abc_DEF-1", host)
        }
    }

    func testIgnoresOtherLinks() throws {
        for host in hosts {
            for text in ["https://\(host)/join", "https://\(host)/join/abc/extra", "https://\(host)/s/abc"] {
                XCTAssertNil(JoinLink.token(from: try XCTUnwrap(URL(string: text))), text)
            }
        }
        for text in ["https://evil.example/join/abc", "https://evil.nyatabi.app/join/abc",
                     "https://api.nyatabi.app.evil.example/join/abc", "nyatabi://open?token=abc"] {
            XCTAssertNil(JoinLink.token(from: try XCTUnwrap(URL(string: text))), text)
        }
    }

    func testBuildsTheUniversalLink() {
        XCTAssertEqual(JoinLink.url(token: "abc").absoluteString, "https://nyatabi.app/join/abc")
        XCTAssertEqual(JoinLink.host, "nyatabi.app")
    }
}
