@testable import Nyatabi
import XCTest

@MainActor
final class SettingsChangeTests: XCTestCase {
    private struct Catalog: Decodable {
        struct Setting: Decodable {
            let id: String
            let risk: String
            let pro: Bool?
            let proValues: [String]?
        }
        let settings: [Setting]
    }

    private func catalog() throws -> Catalog {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Packages/Harness/src/app/catalog.json")
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    // The assistant proposes exactly the settings marked change; the user changes the others on their screen.
    func testTheAppWritesExactlyTheSettingsTheAssistantMayChange() throws {
        let changeable = Set(try catalog().settings.filter { $0.risk == "change" }.map(\.id))
        XCTAssertEqual(Set(SettingsWriter.writers.keys), changeable)
    }

    func testProRulesMatchTheCatalog() throws {
        let settings = try catalog().settings.filter { $0.risk == "change" }
        let pro = Set(settings.filter { $0.pro == true || $0.proValues != nil }.map(\.id))
        XCTAssertEqual(SettingsWriter.proToTurnOn.union(SettingsWriter.proValues.keys), pro)
        for setting in settings {
            if let values = setting.proValues { XCTAssertEqual(SettingsWriter.proValues[setting.id], Set(values), setting.id) }
        }
        XCTAssertTrue(SettingsWriter.needsPro("weatherReminders.enabled", "true"))
        XCTAssertFalse(SettingsWriter.needsPro("weatherReminders.enabled", "false"))
        XCTAssertTrue(SettingsWriter.needsPro("footprint.everyday", "saver"))
        XCTAssertFalse(SettingsWriter.needsPro("footprint.everyday", "off"))
        XCTAssertFalse(SettingsWriter.needsPro("ledger.trackDetail", "follow"))
        XCTAssertFalse(SettingsWriter.needsPro("widget.showAmounts.lock", "true"))
    }

    func testCardsNameOnlySettingsTheAppWrites() throws {
        let change = try SettingsChange.decode(#"{"changes":[{"id":"ledger.settlementCurrency","value":"jpy"},{"id":"widget.showAmounts.lock","value":"false"}]}"#)
        XCTAssertEqual(change.items.map(\.value), ["JPY", "false"])
        XCTAssertThrowsError(try SettingsChange.decode(#"{"changes":[{"id":"account.cloudSync","value":"false"}]}"#))
        XCTAssertThrowsError(try SettingsChange.decode(#"{"changes":[]}"#))
    }

    private enum Failure: Error { case relay }

    // All or nothing: a later write that fails puts the earlier ones back.
    func testAFailedWritePutsTheEarlierOnesBack() async throws {
        var values = ["a": "1", "b": "1", "c": "1"]
        let items = [SettingsChange.Item(id: "a", value: "2"), .init(id: "b", value: "2"), .init(id: "c", value: "2")]
        do {
            try await SettingsChange.apply(items, read: { values[$0] }, write: { id, value in
                if id == "c", value == "2" { throw Failure.relay }
                values[id] = value
            })
            XCTFail("expected the failure")
        } catch Failure.relay {}
        XCTAssertEqual(values, ["a": "1", "b": "1", "c": "1"])
    }

    // A write that returns but does not take (iCloud said no) counts as failed, and is undone with the rest.
    func testAWriteThatDoesNotTakeFailsTheCard() async throws {
        var values = ["a": "1", "b": "off"]
        let items = [SettingsChange.Item(id: "a", value: "2"), .init(id: "b", value: "on")]
        do {
            try await SettingsChange.apply(items, read: { values[$0] }, write: { id, value in if id == "a" { values[id] = value } })
            XCTFail("expected the failure")
        } catch SettingsChangeError.notApplied(let id) {
            XCTAssertEqual(id, "b")
        }
        XCTAssertEqual(values, ["a": "1", "b": "off"])
    }

    func testAllWritesThatTakeApply() async throws {
        var values = ["a": "1", "b": "1"]
        try await SettingsChange.apply([.init(id: "a", value: "2"), .init(id: "b", value: "3")], read: { values[$0] }, write: { values[$0] = $1 })
        XCTAssertEqual(values, ["a": "2", "b": "3"])
    }
}
