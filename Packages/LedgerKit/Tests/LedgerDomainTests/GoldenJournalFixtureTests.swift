import Foundation
import LedgerDomain
import Testing

private struct FixtureEntry: Equatable, Comparable {
    var participantId: String
    var currency: String
    var amountMinor: Int64

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.participantId, lhs.currency, lhs.amountMinor) < (rhs.participantId, rhs.currency, rhs.amountMinor)
    }
}

private func fixturesDirectory() -> URL {
    URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/journal")
}

private func string(_ row: [String: Any], _ key: String) -> String? {
    row[key] as? String
}

private func int64(_ row: [String: Any], _ key: String) -> Int64? {
    switch row[key] {
    case let value as String: Int64(value)
    case let value as NSNumber: value.int64Value
    default: nil
    }
}

private func entityID(_ row: [String: Any], _ key: String) -> EntityID {
    EntityID(string(row, key)!)!
}

private func decodeExpense(_ row: [String: Any]) -> Expense {
    Expense(
        id: entityID(row, "id"),
        ledgerId: entityID(row, "ledgerId"),
        merchant: string(row, "merchant") ?? "",
        occurredAt: Date(),
        timeZone: string(row, "timeZone") ?? "UTC",
        currency: string(row, "currency")!,
        source: .manual,
        createdAt: Date(),
        updatedAt: Date(),
        version: int64(row, "version") ?? 1,
        createdBy: entityID(row, "createdBy"),
        updatedBy: entityID(row, "updatedBy")
    )
}

private func decodeLine(_ row: [String: Any]) -> ExpenseLine {
    ExpenseLine(
        id: entityID(row, "id"),
        expenseId: entityID(row, "expenseId"),
        kind: LineKind(rawValue: string(row, "kind")!)!,
        name: string(row, "name") ?? "",
        quantity: int64(row, "quantity") ?? 1,
        unitMinor: int64(row, "unitMinor"),
        amountMinor: int64(row, "amountMinor")!,
        splitRule: SplitRule(rawValue: string(row, "splitRule")!)!,
        sortOrder: int64(row, "sortOrder") ?? 0
    )
}

private func decodeConsumer(_ row: [String: Any]) -> LineConsumer {
    LineConsumer(
        lineId: entityID(row, "lineId"),
        participantId: entityID(row, "participantId"),
        weight: int64(row, "weight") ?? 1,
        exactMinor: int64(row, "exactMinor")
    )
}

private func decodePayment(_ row: [String: Any]) -> ExpensePayment {
    ExpensePayment(
        expenseId: entityID(row, "expenseId"),
        participantId: entityID(row, "participantId"),
        amountMinor: int64(row, "amountMinor")!,
        method: string(row, "method")
    )
}

private func caseName(_ error: DomainError) -> String {
    switch error {
    case .noLines: "noLines"
    case .noItemLine: "noItemLine"
    case .noConsumers: "noConsumers"
    case .exactSharesMismatch: "exactSharesMismatch"
    case .noPayments: "noPayments"
    case .paymentsMismatch: "paymentsMismatch"
    case .participantNotInLedger: "participantNotInLedger"
    case .invalidAmount: "invalidAmount"
    case .invalidDateRange: "invalidDateRange"
    case .sameParticipant: "sameParticipant"
    case .invalidCard: "invalidCard"
    }
}

@Test func goldenJournalFixturesMatchSwiftDomain() throws {
    let files = try FileManager.default.contentsOfDirectory(at: fixturesDirectory(), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    #expect(!files.isEmpty)

    for file in files {
        let fixture = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        let name = fixture["name"] as? String ?? file.lastPathComponent
        let input = fixture["input"] as! [String: [[String: Any]]]
        guard input["transfer"] == nil else { continue }
        let expected = fixture["expected"] as! [String: Any]

        let expense = decodeExpense(input["expense"]!.first!)
        let lines = input["expenseLine"]!.map(decodeLine)
        let consumers = (input["lineConsumer"] ?? []).map(decodeConsumer)
        let payments = input["expensePayment"]!.map(decodePayment)

        do {
            let (_, entries) = try ExpenseBuilder.journal(for: expense, lines: lines, consumers: consumers, payments: payments)
            let actual = entries.map { FixtureEntry(participantId: $0.participantId.description, currency: $0.currency, amountMinor: $0.amountMinor) }.sorted()
            let expectedEntries = (expected["entries"] as! [[String: String]]).map {
                FixtureEntry(participantId: $0["participantId"]!, currency: $0["currency"]!, amountMinor: Int64($0["amountMinor"]!)!)
            }.sorted()
            #expect(actual == expectedEntries, "\(name)")
        } catch let error as DomainError {
            #expect(caseName(error) == expected["error"] as? String, "\(name)")
        }
    }
}
