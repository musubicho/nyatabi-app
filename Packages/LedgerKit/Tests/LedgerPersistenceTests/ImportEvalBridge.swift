import Foundation
import GRDB
import LedgerDomain
@testable import LedgerPersistence
import Testing

// The app's side of Packages/Harness/evals/file-import-apply.ts, run only when that eval sets IMPORT_EVAL_STAGE and
// IMPORT_EVAL_DIR (xcodebuild passes TEST_RUNNER_-prefixed variables to the test process).
// parse: every file in <dir>/files is read by TableFile and previewed by MessageFiles, as sending it in chat does, into
// <dir>/parsed/<file>.json. apply: every <dir>/cards/<run>.json (the model's propose_import arguments plus the ledger the
// chat had) is accepted by acceptImport on a fresh store, and the ledger it leaves is written to <dir>/applied/<run>.json.
private let stage = ProcessInfo.processInfo.environment["IMPORT_EVAL_STAGE"]
private let root = ProcessInfo.processInfo.environment["IMPORT_EVAL_DIR"].map { URL(fileURLWithPath: $0) }

private func files(_ folder: String) throws -> [URL] {
    try FileManager.default.contentsOfDirectory(at: root!.appendingPathComponent(folder), includingPropertiesForKeys: nil)
        .filter { !$0.lastPathComponent.hasPrefix(".") }.sorted { $0.lastPathComponent < $1.lastPathComponent }
}

private func write(_ value: Any, _ folder: String, _ name: String) throws {
    let directory = root!.appendingPathComponent(folder)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        .write(to: directory.appendingPathComponent(name))
}

private func minor(_ value: Int64, _ currency: String) -> Double {
    Double(value) / pow(10, Double(Currency.exponent(for: currency)))
}

// The ledger as the app keeps it: each expense with its local time, what each person paid and bears, the plans, and
// the settlement in the comparison currency at the rates the eval gives.
private func snapshot(_ store: LedgerStore, _ ledgerId: EntityID) throws -> [String: Any] {
    try store.writer.read { db in
        let ledger = try #require(try Ledger.fetchOne(db, key: ledgerId.description))
        let names = Dictionary(uniqueKeysWithValues: try Participant.filter(Column("ledgerId") == ledgerId.description).fetchAll(db).map { ($0.id, $0.name) })
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.dateFormat = "yyyy-MM-dd HH:mm"
        let expenses = try Expense.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("occurredAt")).fetchAll(db)
        let rows: [[String: Any]] = try expenses.map { expense in
            local.timeZone = TimeZone(identifier: expense.timeZone) ?? .current
            var paid: [String: Double] = [:], net: [String: Int64] = [:]
            for row in try Row.fetchAll(db, sql: "SELECT participantId, amountMinor FROM expensePayment WHERE expenseId = ?", arguments: [expense.id.description]) {
                paid[names[row["participantId"]] ?? "?", default: 0] += minor(row["amountMinor"], expense.currency)
            }
            for row in try Row.fetchAll(db, sql: """
                SELECT je.participantId, SUM(je.amountMinor) AS amount FROM journalEntry je JOIN journalTx t ON t.id = je.txId
                WHERE t.sourceType = 'expense' AND t.sourceId = ? AND je.currency = ? GROUP BY je.participantId
                """, arguments: [expense.id.description, expense.currency]) {
                net[names[row["participantId"]] ?? "?", default: 0] += row["amount"]
            }
            // What each person bears is what they paid minus what the expense leaves them owed.
            var bears: [String: Double] = [:]
            for name in Set(paid.keys).union(net.keys) {
                let value = (paid[name] ?? 0) - minor(net[name] ?? 0, expense.currency)
                if abs(value) > 0.000_1 { bears[name] = (value * 1e6).rounded() / 1e6 }
            }
            var row: [String: Any] = ["merchant": expense.merchant, "at": local.string(from: expense.occurredAt), "currency": expense.currency,
                                      "paid": paid, "bears": bears, "category": expense.category ?? ""]
            if let note = expense.note { row["note"] = note }
            if let currency = expense.originalCurrency, let original = expense.originalMinor { row["original"] = [currency, minor(original, currency)] }
            return row
        }
        let plans = try Row.fetchAll(db, sql: "SELECT kind, title, startDate, startTime FROM plan WHERE ledgerId = ? AND deletedAt IS NULL ORDER BY startDate, startTime",
                                     arguments: [ledgerId.description]).map { row -> [String: Any] in
            ["kind": row["kind"] as String? ?? "", "title": row["title"] as String? ?? "", "start": [row["startDate"] as String? ?? "", row["startTime"] as String? ?? ""].joined(separator: " ")]
        }
        let settlement = try LedgerStore.fetchSettlement(db, ledgerId: ledgerId)
        return [
            "ledger": ["name": ledger.name, "currency": ledger.defaultCurrency, "settlementCurrency": ledger.settlementCurrency,
                       "startsOn": ledger.startsOn ?? "", "endsOn": ledger.endsOn ?? "", "timeZone": ledger.timeZone ?? ""],
            "people": try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).fetchAll(db).map(\.name),
            "expenses": rows, "plans": plans,
            "settlement": ["currency": settlement.currency, "missingRates": settlement.missingRates,
                           "net": Dictionary(uniqueKeysWithValues: settlement.rows.map { ($0.participantName, minor($0.net.minor, settlement.currency)) })],
        ]
    }
}

@Suite struct ImportEvalBridge {
    @Test(.enabled(if: stage == "parse" && root != nil)) func parseSamples() throws {
        for url in try files("files") {
            let name = url.lastPathComponent
            guard let kind = TableFileKind(filename: name) else { continue }
            let id = EntityID()
            do {
                let stored = try #require(try MessageFiles.validate([AgentFile(name: name, kind: kind, data: try Data(contentsOf: url))]).first)
                try write(["id": id.description, "kind": kind.rawValue, "preview": MessageFiles.preview(id: id, stored),
                           "sheets": stored.document.sheets.map { ["name": $0.name, "rows": $0.rows] }], "parsed", name + ".json")
            } catch {
                try write(["id": id.description, "error": String(describing: error)], "parsed", name + ".json")
            }
        }
    }

    @Test(.enabled(if: stage == "apply" && root != nil)) func applyCards() throws {
        for url in try files("cards") {
            let input = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
            let args = try #require(input["card"] as? [String: Any])
            let store = try LedgerStore.inMemory()
            try store.setBillingAccess(proExpiresAt: .distantFuture)
            var result: [String: Any] = [:]
            do {
                var existing: EntityID?
                if let setup = input["ledger"] as? [String: Any] {
                    existing = try store.createLedger(name: setup["name"] as? String ?? "", currency: setup["currency"] as? String ?? "",
                                                      startsOn: setup["startsOn"] as? String, endsOn: setup["endsOn"] as? String,
                                                      members: setup["members"] as? [String] ?? [], myName: setup["myName"] as? String).ledger.id
                } else {
                    try store.setProfileName(input["profileName"] as? String ?? "Me")
                }
                let home = input["chat"] as? String == "home"
                let conversation = home ? try store.openConversation(scope: .home) : try store.openConversation(ledgerId: try #require(existing))
                // A home card names its ledger; the harness resolved the name to the only ledger the chat could see.
                let id = try importCard(store, conversation: conversation.id, args, target: home && args["ledger"] != nil ? existing : nil)
                let ledgerId = try store.acceptImport(messageId: id)
                // What the user does after Import: the rates, so the balance is in one currency to compare.
                if let compare = input["compareIn"] as? String { try store.setSettlementCurrency(ledgerId: ledgerId, currency: compare) }
                let rates = (input["rates"] as? [String: Any] ?? [:]).compactMapValues { Decimal(string: "\($0)") }
                try store.setRates(ledgerId: ledgerId, rates, source: .manual)
                result = try snapshot(store, ledgerId)
            } catch {
                result["error"] = (error as? LocalizedError)?.errorDescription.map { "\($0) [\(error)]" } ?? String(describing: error)
            }
            try write(result, "applied", url.lastPathComponent)
        }
    }
}
