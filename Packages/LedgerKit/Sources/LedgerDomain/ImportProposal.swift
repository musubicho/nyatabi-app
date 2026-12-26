import Foundation

// A propose_import card: rows of an attached file to add to a new ledger or an existing one. Each expense is an expense
// card's payload with a source row, so it decodes and records exactly as an expense card does.
public struct ImportProposal: Sendable {
    public struct Entry<Value: Sendable>: Sendable {
        public var row: Int?
        public var value: Value
    }

    public struct Skipped: Hashable, Sendable {
        public var row: Int
        public var reason: String
    }

    public var file: String
    public var newLedger: LedgerProposal?
    public var ledgerName: String?
    public var expenses: [Entry<ExpenseProposal>]
    public var plans: [Entry<PlanProposal.Item>]
    public var unrecognized: [Skipped]

    // Each currency the expenses use, once, for the rates the ledger needs before its totals add up.
    public var currencies: [String] {
        Array(Set(expenses.map { $0.value.currency.trimmingCharacters(in: .whitespaces).uppercased() })).sorted()
    }

    public static func decode(_ json: String) throws -> ImportProposal {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any], let file = object["file"] as? String,
              let expenses = object["expenses"] as? [[String: Any]] else { throw ProposalError.malformed(.importJSON) }
        let plans = object["plans"] as? [[String: Any]] ?? []
        guard !expenses.isEmpty || !plans.isEmpty else { throw ProposalError.malformed(.importJSON) }
        var newLedger: LedgerProposal?
        if let ledger = object["new_ledger"] as? [String: Any] {
            newLedger = try LedgerProposal.decode(try text(ledger))
            // The file's name for the user names the owner, so its rows resolve to them.
            guard newLedger?.myName != nil else { throw ProposalError.malformed(.importJSON) }
        }
        return ImportProposal(
            file: file, newLedger: newLedger, ledgerName: object["ledger"] as? String,
            expenses: try expenses.map { Entry(row: $0["row"] as? Int, value: try ExpenseProposal.decode(text($0.filter { $0.key != "row" }))) },
            plans: try plans.map { item in
                guard var plan = try? JSONDecoder().decode(PlanProposal.Item.self, from: Data(text(item.filter { $0.key != "row" }).utf8)) else {
                    throw ProposalError.malformed(.importJSON)
                }
                plan.title = plan.title.trimmingCharacters(in: .whitespacesAndNewlines)
                return Entry(row: item["row"] as? Int, value: plan)
            },
            unrecognized: (object["unrecognized"] as? [[String: Any]] ?? []).compactMap { skipped in
                (skipped["row"] as? Int).map { Skipped(row: $0, reason: skipped["reason"] as? String ?? "") }
            })
    }

    private static func text(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
}
