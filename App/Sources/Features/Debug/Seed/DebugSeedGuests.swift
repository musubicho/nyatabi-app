import Foundation
import LedgerDomain
import LedgerPersistence

enum DebugSeedGuests {
    private static func date(_ zone: String, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    static func seed(_ store: LedgerStore) throws {
        try seedOkinawa(store)
        try seedDinners(store)
        try seedSettledAndEmpty(store)
    }

    private static func seedSettledAndEmpty(_ store: LedgerStore) throws {
        let (settled, innei) = try store.createLedger(name: "Singapore reunion dinner", type: "group", currency: "SGD", myName: "innei")
        try store.setLedgerTimeZone(id: settled.id, timeZone: "Asia/Singapore")
        let cat = try store.addParticipant(ledgerId: settled.id, name: "阿猫")
        try store.createExpense(ExpenseDraft(
            ledgerId: settled.id, merchant: "Reunion dinner", category: "food", occurredAt: date("Asia/Singapore", 2, 16, 19), timeZone: "Asia/Singapore", currency: "SGD",
            lines: [LineDraft(name: "Reunion dinner", amountMinor: 12000, consumers: [ConsumerDraft(innei.id), ConsumerDraft(cat.id)])],
            payments: [PaymentDraft(innei.id, amountMinor: 12000)]
        ))
        try store.recordTransfer(ledgerId: settled.id, from: cat.id, to: innei.id, amount: Money(minor: 6000, currency: "SGD"), occurredAt: date("Asia/Singapore", 2, 17, 10))
        try store.archiveLedger(id: settled.id)
        let (business, _) = try store.createLedger(name: "Singapore business trip", currency: "SGD", myName: "innei")
        try store.setLedgerTimeZone(id: business.id, timeZone: "Asia/Singapore")
    }

    private static func seedHomeChat(_ store: LedgerStore, okinawa: EntityID) throws {
        let home = try store.openConversation(scope: .home)
        let base = Date().addingTimeInterval(-3600)
        let ledger = #"{"name":"京都 2026.11","note":"赏枫，住四条","currency":"JPY","settlementCurrency":"CNY","members":["百合","阿猫"],"startsOn":"2026-11-20","endsOn":"2026-11-23"}"#
        let expense = #"{"merchant":"Blue Seal 冰淇淋","amount":"1200","currency":"JPY","payer":"innei","ledger":"冲绳 2026.08"}"#
        let rows: [(String, String, String, String?, String?)] = [
            ("user", "text", "11 月想和百合、阿猫去京都看红叶，花日元，按人民币结", nil, nil),
            ("assistant", "text", "好呀～新账本看看对不对：", nil, nil),
            ("assistant", "ledgerProposal", "", ledger, nil),
            ("user", "text", "对了，冲绳那次最后吃的冰淇淋 1200 日元，我付的", nil, nil),
            ("assistant", "proposal", "", expense, okinawa.description),
            ("assistant", "proposal", "", #"{"merchant":"便利店","amount":"800","currency":"JPY","payer":"Momo","ledger":"冲绳 2026.08"}"#, okinawa.description),
        ]
        try store.writer.write { db in
            for (index, row) in rows.enumerated() {
                let at = base.addingTimeInterval(Double(index) * 10)
                try db.execute(sql: """
                    INSERT INTO message (id, conversationId, role, text, status, kind, payload, proposalState, targetLedgerId, createdAt, updatedAt)
                    VALUES (?, ?, ?, ?, 'complete', ?, ?, ?, ?, ?, ?)
                    """, arguments: [EntityID().description, home.id.description, row.0, row.2, row.1, row.3, row.3 == nil ? nil : "pending", row.4, at, at])
            }
            try db.execute(sql: "INSERT INTO conversation (id, ledgerId, scope, referenceConversationId, referenceUntil, createdAt, updatedAt) VALUES (?, ?, 'ledger', ?, ?, ?, ?)",
                           arguments: [EntityID().description, okinawa.description, home.id.description, base.addingTimeInterval(15), base, base])
        }
    }

    private static func seedOkinawa(_ store: LedgerStore) throws {
        let zone = "Asia/Tokyo"
        let (ledger, innei) = try store.createLedger(name: "冲绳 2026.08", currency: "JPY", settlementCurrency: "CNY", myName: "innei")
        let white = try store.addParticipant(ledgerId: ledger.id, name: "willow")
        let nuka = try store.addParticipant(ledgerId: ledger.id, name: "nuka")
        let core = [innei, white, nuka]

        func add(_ merchant: String, _ category: String?, _ at: Date, endsAt: Date? = nil, payer: Participant, _ amount: Int64, _ consumers: [Participant], lines: [LineDraft]? = nil) throws {
            try store.createExpense(ExpenseDraft(
                ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: at, endsAt: endsAt, timeZone: zone, currency: "JPY",
                lines: lines ?? [LineDraft(name: merchant, amountMinor: amount, consumers: consumers.map { ConsumerDraft($0.id) })],
                payments: [PaymentDraft(payer.id, amountMinor: amount)]
            ))
        }

        try add("国际通 冲绳料理", "food", date(zone, 8, 10, 19), payer: innei, 9000, core)
        try add("OTS 租车 3 天", "transit", date(zone, 8, 11, 9), payer: white, 24000, core)
        try add("美丽海水族馆", "tickets", date(zone, 8, 11, 14), payer: nuka, 6300, core)
        try add("Hotel Orion 3 晚", "lodging", date(zone, 8, 10, 15), endsAt: date(zone, 8, 13, 11), payer: white, 48000, core)

        let guest = try store.addParticipant(ledgerId: ledger.id, name: "小林", isGuest: true)
        let withGuest = core + [guest]
        try add("燒肉 琉球の牛", "food", date(zone, 8, 12, 19), payer: innei, 16000, withGuest)
        try add("Blue Seal 冰淇淋", "drinks", date(zone, 8, 12, 21), payer: guest, 2400, withGuest)
        try add("出租车 回酒店", "taxi", date(zone, 8, 12, 22), payer: guest, 1800, withGuest)
        try add("浮潜体验", "entertainment", date(zone, 8, 13, 10), payer: nuka, 22000, withGuest)
        try add("居酒屋 うりずん", "food", date(zone, 8, 13, 20), payer: guest, 12000, withGuest, lines: [
            LineDraft(name: "料理", amountMinor: 9000, consumers: withGuest.map { ConsumerDraft($0.id) }),
            LineDraft(name: "小林的泡盛", amountMinor: 3000, consumers: [ConsumerDraft(guest.id)]),
        ])
        try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.048")!], source: .manual)
        try store.recordTransfer(ledgerId: ledger.id, from: nuka.id, to: white.id, amount: Money(minor: 65280, currency: "CNY"), occurredAt: date(zone, 8, 14, 12))
        try seedHomeChat(store, okinawa: ledger.id)
    }

    private static func seedDinners(_ store: LedgerStore) throws {
        let zone = "Asia/Singapore"
        let (ledger, innei) = try store.createLedger(name: "Singapore weekend dinners", type: "group", currency: "SGD", myName: "innei")
        try store.setLedgerTimeZone(id: ledger.id, timeZone: zone)
        let cat = try store.addParticipant(ledgerId: ledger.id, name: "阿猫")
        let lin = try store.addParticipant(ledgerId: ledger.id, name: "小林")
        let white = try store.addParticipant(ledgerId: ledger.id, name: "百合")
        let regulars = [innei, cat, lin, white]

        func add(_ merchant: String, _ category: String, _ at: Date, payer: Participant, _ amount: Int64, _ consumers: [Participant]) throws {
            try store.createExpense(ExpenseDraft(
                ledgerId: ledger.id, merchant: merchant, category: category, occurredAt: at, timeZone: zone, currency: "SGD",
                lines: [LineDraft(name: merchant, amountMinor: amount, consumers: consumers.map { ConsumerDraft($0.id) })],
                payments: [PaymentDraft(payer.id, amountMinor: amount)]
            ))
        }

        try add("Hotpot Singapore", "food", date(zone, 9, 20, 19), payer: cat, 16800, regulars)
        let momo = try store.addParticipant(ledgerId: ledger.id, name: "Momo", isGuest: true)
        try add("Lau Pa Sat satay", "food", date(zone, 9, 26, 20), payer: innei, 15200, regulars + [momo])
        try add("Orchard Road tea", "drinks", date(zone, 9, 26, 22), payer: momo, 2500, regulars + [momo])
    }
}
