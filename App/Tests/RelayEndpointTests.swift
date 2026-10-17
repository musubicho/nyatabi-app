import XCTest
@testable import Nyatabi

final class RelayEndpointTests: XCTestCase {
    func testOverrideWinsOverEveryDefault() {
        let url = RelayEndpoint.resolve(override: "http://192.168.1.2:3009", local: "http://inneismac-studio.local:3000", underTests: true)
        XCTAssertEqual(url.absoluteString, "http://192.168.1.2:3009")
    }

    func testLocalServerIsTheDefaultWhenGiven() {
        let url = RelayEndpoint.resolve(override: nil, local: "http://inneismac-studio.local:3000", underTests: false)
        XCTAssertEqual(url.absoluteString, "http://inneismac-studio.local:3000")
    }

    func testDefaultsToProduction() {
        XCTAssertEqual(RelayEndpoint.resolve(override: nil, local: nil, underTests: false).absoluteString, "https://api.nyatabi.app")
    }

    func testTestsNeverReachProductionByDefault() {
        let url = RelayEndpoint.resolve(override: nil, local: nil, underTests: true)
        XCTAssertNotEqual(url.host, "api.nyatabi.app")
        XCTAssertEqual(url.host, "127.0.0.1")
    }

    func testIgnoresValuesWithoutAHost() {
        XCTAssertEqual(RelayEndpoint.resolve(override: "not a url", local: "", underTests: false).absoluteString, "https://api.nyatabi.app")
    }

    func testAChangedServerNeedsAReset() {
        let production = URL(string: "https://api.nyatabi.app")!
        XCTAssertTrue(RelayEndpoint.changed(from: "http://localhost:3000", to: production))
        XCTAssertFalse(RelayEndpoint.changed(from: "https://api.nyatabi.app/", to: production))
        XCTAssertFalse(RelayEndpoint.changed(from: nil, to: production))
    }
}
