import LedgerDomain
@testable import Nyatabi
import XCTest

// The assistant learns the app from Packages/Harness/src/app/catalog.json; the app reads and opens what it names.
@MainActor
final class SettingsRegistryTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Entry: Decodable { let id: String }
        struct Setting: Decodable {
            let id: String
            let values: [String]?

            private enum CodingKeys: String, CodingKey { case id, values }

            init(from decoder: any Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                id = try container.decode(String.self, forKey: .id)
                // Values are strings or numbers in the catalog, or a sentence for open-ended ones (cover ids).
                values = (try? container.decode([String].self, forKey: .values)) ?? (try? container.decode([Int].self, forKey: .values))?.map(String.init)
            }
        }
        let screens: [Entry]
        let settings: [Setting]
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

    // The app sends these raw values in <settings>; app_guide must list every one, or the assistant denies the user's own setting.
    func testCatalogListsEveryValueTheAppCanSend() throws {
        let values = Dictionary(uniqueKeysWithValues: try catalog().settings.map { ($0.id, Set($0.values ?? [])) })
        let sent: [String: [String]] = [
            "ai.source": AISource.allCases.map(\.rawValue),
            "lobehub.model": LobeHub.modelIds,
            "tripView.default": ["automatic"] + TripView.allCases.map(\.rawValue),
            "footprint.tripDefault": TrackPrecision.allCases.map(\.rawValue),
            "footprint.everyday": ["off"] + TrackPrecision.allCases.map(\.rawValue),
            "footprint.simplifyAfter": TrackHistory.allCases.map(\.rawValue),
            "liveActivity.reminderMinutes": TripActivitySettings.reminderChoices.map(String.init),
            "ledger.trackDetail": ["follow"] + TrackPrecision.allCases.map(\.rawValue),
        ]
        for (id, raw) in sent {
            XCTAssertEqual(Set(raw).subtracting(values[id] ?? []).sorted(), [], "\(id) can send values catalog.json does not list")
        }
    }

    // The assistant proposes covers from this list and the store rejects any other, so the two must be the same.
    func testCatalogCoversAreTheAppCovers() throws {
        let covers = try catalog().settings.first { $0.id == "ledger.cover" }?.values
        XCTAssertEqual(covers, LedgerCovers.all)
    }

    func testAppOpensExactlyTheCatalogScreens() throws {
        XCTAssertEqual(Set(SettingsScreen.allCases.map(\.rawValue)), Set(try catalog().screens.map(\.id)))
    }
}
