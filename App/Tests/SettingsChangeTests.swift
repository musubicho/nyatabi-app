import LedgerPersistence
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

    // A value the card cannot take fails before anything is written: a later invalid time zone must not leave the dates changed.
    func testAnInvalidItemStopsTheCardBeforeAnyWrite() async throws {
        var writes: [String] = []
        let items = [SettingsChange.Item(id: "ledger.dates", value: "2027-01-03..2027-01-08"), .init(id: "ledger.timeZone", value: "Asia/Tokio")]
        do {
            try await SettingsChange.apply(items, check: { id, value in if id == "ledger.timeZone", value == "Asia/Tokio" { throw SettingsChangeError.invalid(id) } },
                                           read: { _ in nil }, write: { id, _ in writes.append(id) })
            XCTFail("expected the failure")
        } catch SettingsChangeError.invalid(let id) {
            XCTAssertEqual(id, "ledger.timeZone")
        }
        XCTAssertEqual(writes, [])
    }

    func testTheWriterChecksRejectValuesTheScreensWouldNot() throws {
        let context = SettingsWriter.Context(ledgerId: nil, store: try LedgerStore.inMemory(), presenter: nil)
        for (id, value) in [("widget.showAmounts.lock", "maybe"), ("liveActivity.reminderMinutes", "20"), ("footprint.everyday", "max"),
                            ("tripView.default", "calendar"), ("footprint.simplifyAfter", "weekly")] {
            XCTAssertThrowsError(try SettingsWriter.check(id, value, context), id)
        }
        XCTAssertNoThrow(try SettingsWriter.check("liveActivity.reminderMinutes", "30", context))
        XCTAssertNoThrow(try SettingsWriter.check("footprint.everyday", "off", context))
        // Ledger settings need the chat's ledger.
        XCTAssertThrowsError(try SettingsWriter.check("ledger.name", "Kyoto", context))
    }

    // The card stores the model's own arguments; the app reads them the way the assistant's check did.
    func testCardsReadValuesTheWayTheAssistantCheckedThem() throws {
        let change = try SettingsChange.decode(#"{"changes":[{"id":"ledger.name","value":" Tokyo "},{"id":"widget.showAmounts.lock","value":true},{"id":"liveActivity.reminderMinutes","value":30},{"id":"ledger.settlementCurrency","value":" jpy"}]}"#)
        XCTAssertEqual(change.items.map(\.value), ["Tokyo", "true", "30", "JPY"])
    }

    func testAllWritesThatTakeApply() async throws {
        var values = ["a": "1", "b": "1"]
        try await SettingsChange.apply([.init(id: "a", value: "2"), .init(id: "b", value: "3")], read: { values[$0] }, write: { values[$0] = $1 })
        XCTAssertEqual(values, ["a": "2", "b": "3"])
    }
}
