import Foundation
import LedgerDomain
import LedgerPersistence

// settings.change: the writers the settings screens use (SettingsWriter), all checked before any is written. Its undo puts the old
// values back only while every setting still holds what this change wrote.
extension OperationRegistry {
    static let settingsOperations: [String: Operation] = [
        "settings.change": Operation(layer: .data, run: { args, context in
            let items = try settingItems(args)
            let writer = SettingsWriter.Context(ledgerId: context.ledgerId, store: context.store, presenter: context.presenter)
            for item in items {
                guard SettingsWriter.writers[item.id] != nil else {
                    throw OperationError.invalid("\(SettingsLabels.title(item.id)) is only changed on its screen.")
                }
                if SettingsWriter.needsPro(item.id, item.value), !BillingModel.shared.isPro {
                    throw OperationError.invalid("\(SettingsLabels.title(item.id)) needs Nyatabi Pro.")
                }
            }
            // Turning these on can ask for a permission (location, motion, Health, notifications): only with the chat on screen.
            if context.presenter == nil, let asks = items.first(where: { promptsWhenOn.contains($0.id) && !["false", "off"].contains($0.value) }) {
                throw OperationError.invalid("Turning on \(SettingsLabels.title(asks.id)) may ask for a permission. Open the chat and ask again.")
            }
            let old = try items.map { try SettingsWriter.read($0.id, writer) }
            try await SettingsChange.apply(items, check: { try SettingsWriter.check($0, $1, writer) }, read: { try SettingsWriter.read($0, writer) },
                                           write: { id, value in try await SettingsWriter.writers[id]?(value, writer) })
            // A setting that had no value before (a ledger's dates or time zone, an unset model) can't be put back: no undo then.
            let undo: [[String: Any]]? = old.contains(where: { $0 == nil }) ? nil
                : zip(items, old).map { item, from in ["id": item.id, "from": from ?? "", "to": item.value] }
            let titles = items.map { SettingsLabels.title($0.id) }.formatted(.list(type: .and))
            return OperationOutcome(summary: "Changed " + items.map { "\($0.id) to \($0.value)" }.joined(separator: ", "),
                                    line: String(localized: "Changed \(titles)"), result: ["changed": items.map(\.id)], undo: undo.map { ["changes": $0] })
        }, undo: { record, context in
            let writer = SettingsWriter.Context(ledgerId: context.ledgerId, store: context.store, presenter: context.presenter)
            let changes = record["changes"] as? [[String: Any]] ?? []
            for change in changes where try SettingsWriter.read(change["id"] as? String ?? "", writer) != change["to"] as? String {
                throw OperationError.changedSince
            }
            let back = changes.compactMap { change -> SettingsChange.Item? in
                guard let id = change["id"] as? String, let from = change["from"] as? String else { return nil }
                return SettingsChange.Item(id: id, value: from)
            }
            try await SettingsChange.apply(back, read: { try SettingsWriter.read($0, writer) }, write: { id, value in try await SettingsWriter.writers[id]?(value, writer) })
        }),
    ]

    private static let promptsWhenOn: Set<String> = [
        "footprint.everyday", "footprint.autoFine", "footprint.readWorkouts", "liveActivity.liveDistance", "weatherReminders.enabled",
    ]

    private static func settingItems(_ args: [String: Any]) throws -> [SettingsChange.Item] {
        guard let changes = args["changes"] as? [[String: Any]], !changes.isEmpty else { throw OperationError.invalid("No settings to change.") }
        return try changes.map { change in
            guard let id = change["id"] as? String, let value = change["value"] as? String else { throw OperationError.invalid("A setting needs an id and a value.") }
            // As the Apply card reads them: trimmed, and a currency code in capitals.
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return SettingsChange.Item(id: id, value: id == "ledger.settlementCurrency" ? trimmed.uppercased() : trimmed)
        }
    }
}
