@testable import Nyatabi
import XCTest

// The assistant learns the app from Packages/Harness/src/app/catalog.json; the app reads and opens what it names.
@MainActor
final class SettingsRegistryTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Entry: Decodable { let id: String }
        let screens: [Entry]
        let settings: [Entry]
    }

    private func catalog() throws -> Catalog {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Packages/Harness/src/app/catalog.json")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    func testRegistryReadsExactlyTheCatalogSettings() throws {
        let ids = Set(try catalog().settings.map(\.id))
        XCTAssertEqual(SettingsRegistry.ids.subtracting(ids).sorted(), [], "read by the app but missing from catalog.json")
        XCTAssertEqual(ids.subtracting(SettingsRegistry.ids).sorted(), [], "in catalog.json but the app does not read it")
        XCTAssertTrue(Set(SettingsRegistry.global.keys).isDisjoint(with: SettingsRegistry.stored.keys))
    }

    func testAppOpensExactlyTheCatalogScreens() throws {
        XCTAssertEqual(Set(SettingsScreen.allCases.map(\.rawValue)), Set(try catalog().screens.map(\.id)))
    }
}
