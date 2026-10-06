import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

// A trip that is always on day 3 of 5, so the in-progress hero stays checkable on any date.
enum DebugSeedLive {
    static let name = "大阪 · 在路上"
    private static let zone = TimeZone(identifier: "Asia/Tokyo")!
    private static let todayIndex = 2

    private static func day(_ offset: Int, now: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return LocalClock.string(calendar.date(byAdding: .day, value: offset - todayIndex, to: now)!, in: zone)
    }

    private static func at(_ offset: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        LocalClock.instant(day(offset), String(format: "%02d:%02d", hour, minute), zone.identifier)!
    }

    static func seed(_ store: LedgerStore) throws {
        let (ledger, innei) = try store.createLedger(name: name, currency: "JPY", settlementCurrency: "CNY", startsOn: day(0), endsOn: day(4), myName: "innei")
        try store.setLedgerTimeZone(id: ledger.id, timeZone: zone.identifier)
        let nuka = try store.addParticipant(ledgerId: ledger.id, name: "nuka")
        let razumi = try store.addParticipant(ledgerId: ledger.id, name: "razumi")
        let all = [innei, nuka, razumi].map { ConsumerDraft($0.id) }
        let rows: [(Date, Date?, String, Participant, Int64, String)] = [
            (at(0, 15), at(4, 10), "Hotel 難波 4晚", nuka, 128_000, "lodging"),
            (at(0, 19), nil, "道頓堀 たこ焼き", innei, 2_400, "food"),
            (at(1, 9, 30), nil, "大阪城 天守閣", razumi, 3_600, "tickets"),
            (at(1, 12, 30), nil, "黒門市場 海鮮丼", innei, 7_800, "food"),
            (at(1, 20), nil, "串カツ だるま", nuka, 9_600, "food"),
            (at(2, 8, 30), nil, "ICOCA 充值", innei, 3_000, "transit"),
            (at(2, 9), nil, "Lawson 早餐", razumi, 1_620, "convenience"),
            (at(2, 11), nil, "海遊館", innei, 8_100, "tickets"),
        ]
        var expenses: [String: EntityID] = [:]
        for (date, endsAt, merchant, payer, amount, category) in rows {
            expenses[merchant] = try store.createExpense(ExpenseDraft(
                ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: date, endsAt: endsAt, timeZone: zone.identifier,
                currency: "JPY", lines: [LineDraft(name: merchant, amountMinor: amount, consumers: all)],
                payments: [PaymentDraft(payer.id, amountMinor: amount)]
            )).id
        }
        try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.047")!], source: .manual)
        let plans: [(Int, String, PlanKind, String, String?)] = [
            (1, "09:30", .sight, "大阪城", "大阪城 天守閣"),
            (2, "11:00", .sight, "海遊館", "海遊館"),
            (2, "15:00", .sight, "梅田スカイビル 空中庭園", nil),
            (2, "19:00", .meal, "鶴橋 焼肉", nil),
            (2, "22:30", .sight, "道頓堀 夜景", nil),
            (3, "10:00", .sight, "奈良公園", nil),
            (4, "12:00", .train, "はるか 関西空港", nil),
        ]
        for (offset, time, kind, title, link) in plans {
            let plan = try store.savePlan(id: nil, PlanDraft(ledgerId: ledger.id, kind: kind, title: title, startDate: day(offset), startTime: time, timeZone: zone.identifier),
                                          place: nil, endPlace: nil)
            if let expense = link.flatMap({ expenses[$0] }) { try store.setExpensePlan(expenseId: expense, planId: plan.id) }
        }
    }

    static func keepCurrent(_ store: LedgerStore, now: Date = Date()) throws {
        if try store.writer.read({ try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchCount($0) }) == 0 {
            return try seed(store)
        }
        try store.writer.write { db in
            guard let ledger = try Ledger.filter(Column("name") == name && Column("deletedAt") == nil).fetchOne(db),
                  let start = ledger.startsOn, let shift = LocalClock.days(from: start, to: day(0, now: now)), shift != 0 else { return }
            let id = ledger.id.description
            let days = "\(shift > 0 ? "+" : "")\(shift) days"
            try db.execute(sql: "UPDATE ledger SET startsOn = date(startsOn, ?), endsOn = date(endsOn, ?) WHERE id = ?", arguments: [days, days, id])
            try db.execute(sql: """
                UPDATE expense SET occurredAt = strftime('%Y-%m-%d %H:%M:%f', occurredAt, ?),
                  endsAt = CASE WHEN endsAt IS NULL THEN NULL ELSE strftime('%Y-%m-%d %H:%M:%f', endsAt, ?) END
                WHERE ledgerId = ?
                """, arguments: [days, days, id])
            try db.execute(sql: "UPDATE journalTx SET occurredAt = strftime('%Y-%m-%d %H:%M:%f', occurredAt, ?) WHERE ledgerId = ?", arguments: [days, id])
            try db.execute(sql: "UPDATE plan SET startDate = date(startDate, ?), endDate = date(endDate, ?) WHERE ledgerId = ?", arguments: [days, days, id])
        }
    }
}
