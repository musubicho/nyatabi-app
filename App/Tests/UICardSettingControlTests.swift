import Foundation
import LedgerPersistence
@testable import Nyatabi
import Testing

// A card draws each bound setting with a control that offers only values its writer takes.
@MainActor @Test func everyWritableSettingGetsAControlThatOffersValuesItsWriterTakes() throws {
    let context = SettingsWriter.Context(ledgerId: nil, store: try LedgerStore.inMemory(), presenter: nil)
    let text: Set<String> = ["profile.displayName", "ledger.name", "ledger.settlementCurrency", "ledger.timeZone"]
    for id in SettingsWriter.writers.keys {
        switch UICardSettingControl.control(for: id) {
        case .toggle:
            for value in ["true", "false"] where !id.hasPrefix("ledger.") {
                #expect(throws: Never.self, "\(id) is a switch, but its writer refuses \(value)") { try SettingsWriter.check(id, value, context) }
            }
        case .choice(let values) where !id.hasPrefix("ledger.") && id != "lobehub.model":
            for value in values { #expect(throws: Never.self, "\(id) offers \(value), which its writer refuses") { try SettingsWriter.check(id, value, context) } }
        case .choice: break
        case .text: #expect(text.contains(id), "\(id) falls back to a text field; give it a control")
        case .dates: #expect(id == "ledger.dates")
        }
    }
    #expect(UICardSettingControl.control(for: "footprint.tripDefault") == .choice(["saver", "fine"]))
}
