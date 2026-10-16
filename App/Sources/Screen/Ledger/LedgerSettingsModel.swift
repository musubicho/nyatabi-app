import AppDiagnostics
import GRDB
import LedgerDomain
import LedgerPersistence
import SwiftUI
import UIKit

@MainActor @Observable
final class LedgerSettingsModel {
    struct Snapshot: Equatable {
        var ledger: Ledger?
        var participants: [Participant] = []
        var rates: [ExchangeRate] = []
        var inUse: [String] = []
        var isReadOnly = false
        var isOwner = true
        var planCount = 0
        var balances: [SettlementRow] = []
        var missingRates: [String] = []
        var guestExpenseCounts: [EntityID: Int] = [:]
        var offersGroupChat = false
    }

    let ledgerId: EntityID
    private(set) var snapshot = Snapshot()
    private(set) var fetching = false
    var message: String?
    @ObservationIgnored private var observation: AnyDatabaseCancellable?

    init(ledgerId: EntityID) {
        self.ledgerId = ledgerId
        let store = AppServices.store
        let me = AppServices.actorId
        observation = ValueObservation.tracking { db in
            let balances = try LedgerStore.fetchSettlement(db, ledgerId: ledgerId)
            let counts = try Row.fetchAll(db, sql: """
                SELECT participantId, COUNT(DISTINCT expenseId) AS count FROM (
                    SELECT c.participantId, e.id AS expenseId FROM expense e
                    JOIN expenseLine l ON l.expenseId = e.id JOIN lineConsumer c ON c.lineId = l.id
                    WHERE e.ledgerId = ?1 AND e.deletedAt IS NULL
                    UNION ALL
                    SELECT p.participantId, e.id AS expenseId FROM expense e
                    JOIN expensePayment p ON p.expenseId = e.id WHERE e.ledgerId = ?1 AND e.deletedAt IS NULL
                ) GROUP BY participantId
                """, arguments: [ledgerId])
            return Snapshot(
                ledger: try Ledger.fetchOne(db, key: ledgerId),
                participants: try Participant.filter(Column("ledgerId") == ledgerId.description && Column("deletedAt") == nil).order(Column("createdAt")).fetchAll(db),
                rates: try LedgerStore.fetchRates(db, ledgerId: ledgerId),
                inUse: try LedgerStore.fetchCurrenciesInUse(db, ledgerId: ledgerId),
                isReadOnly: try LedgerStore.isLedgerReadOnly(db, ledgerId: ledgerId),
                isOwner: try LedgerStore.isOwner(db, ledgerId: ledgerId),
                planCount: try LedgerStore.fetchPlans(db, ledgerId: ledgerId).count,
                balances: balances.rows, missingRates: balances.missingRates,
                guestExpenseCounts: Dictionary(uniqueKeysWithValues: counts.map { row -> (EntityID, Int) in (row["participantId"], row["count"]) }),
                offersGroupChat: try LedgerViewController.offersGroupChat(db, ledgerId: ledgerId, me: me)
            )
        }.start(in: store.writer, scheduling: .immediate, onError: { _ in }) { [weak self] in self?.snapshot = $0 }
    }

    var settlement: String { snapshot.ledger?.settlementCurrency ?? "" }

    var foreignCurrencies: [String] {
        Set(snapshot.inUse + snapshot.rates.map(\.currency)).subtracting([settlement]).sorted()
    }

    func rate(for currency: String) -> ExchangeRate? {
        snapshot.rates.first { $0.currency == currency }
    }

    func setSettlement(_ currency: String) {
        guard currency != settlement else { return }
        do {
            try AppServices.store.setSettlementCurrency(ledgerId: ledgerId, currency: currency)
            message = nil
        } catch {
            Task { await NetworkDiagnostics.shared.record(.init("ledger.settlement"), phase: "failed", error: error) }
            message = NetworkFailure.message(error)
        }
    }

    var dates: (start: Date, end: Date)? {
        guard let start = snapshot.ledger?.startsOn.flatMap(Self.date), let end = snapshot.ledger?.endsOn.flatMap(Self.date) else { return nil }
        return (start, end)
    }

    func setDates(_ dates: (start: Date, end: Date)?) {
        do {
            try AppServices.store.setLedgerDates(id: ledgerId, startsOn: dates.map { Self.day($0.start) }, endsOn: dates.map { Self.day(max($0.start, $0.end)) })
            message = nil
        } catch {
            message = NetworkFailure.message(error)
        }
    }

    var cover: String {
        snapshot.ledger.map { LedgerCovers.cover(type: $0.type, name: $0.name) } ?? LedgerCovers.fallback
    }

    func setCover(_ cover: String) {
        guard cover != snapshot.ledger?.type else { return }
        do {
            try AppServices.store.setLedgerCover(id: ledgerId, cover: cover)
            message = nil
        } catch {
            message = NetworkFailure.message(error)
        }
    }

    var timeZone: String { snapshot.ledger?.timeZone ?? TimeZone.current.identifier }

    func setTimeZone(_ identifier: String) {
        do {
            try AppServices.store.setLedgerTimeZone(id: ledgerId, timeZone: identifier)
            message = nil
        } catch {
            message = NetworkFailure.message(error)
        }
    }

    private static func day(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    private static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    func setManualRate(_ currency: String, _ rate: Decimal?) {
        guard let rate, rate > 0, rate != self.rate(for: currency)?.rate else { return }
        do { try AppServices.store.setRates(ledgerId: ledgerId, [currency: rate], source: .manual) } catch {
            Task { await NetworkDiagnostics.shared.record(.init("ledger.rates.manual"), phase: "failed", error: error) }
            message = NetworkFailure.message(error)
        }
    }

    func fetchRates() async {
        let store = AppServices.store
        let wanted = foreignCurrencies
        guard !wanted.isEmpty else { return }
        fetching = true
        defer { fetching = false }
        do {
            let result = try await ExchangeRateFetcher.fetch(settlement: settlement, currencies: wanted)
            try store.setRates(ledgerId: ledgerId, result.rates, source: .fetched, asOf: result.asOf)
            let skipped = wanted.filter { result.rates[$0] == nil }
            message = skipped.isEmpty ? nil : String(localized: "The European Central Bank has no rate for \(skipped.formatted(.list(type: .and))). Please enter it manually.")
        } catch {
            message = NetworkFailure.message(error)
        }
    }
}
