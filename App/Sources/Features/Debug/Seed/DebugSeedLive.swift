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

    private static func spot(_ name: String, _ lat: Double, _ lon: Double, _ category: String) -> Candidate {
        Candidate(name: name, latitude: lat, longitude: lon, providerId: "seed-live-\(name)", category: category)
    }

    private struct Spend {
        var day: Int, hour: Int, minute = 0
        var merchant: String
        var payer: Int
        var amount: Int64
        var category: String
        var currency = "JPY"
        var place: Candidate?
        var until: (day: Int, hour: Int)?
        var solo = false
    }

    private struct Stop {
        var day: Int?
        var time: String?
        var kind: PlanKind
        var title: String
        var place: Candidate?
        var to: Candidate?
        var endTime: String?
        var endDay: Int?
        var zone = "Asia/Tokyo"
        var endZone: String?
        var link: String?
        var confirmation: String?
    }

    static func seed(_ store: LedgerStore) throws {
        let (ledger, innei) = try store.createLedger(name: name, currency: "JPY", settlementCurrency: "CNY", startsOn: day(0), endsOn: day(4), myName: "innei")
        try store.setLedgerTimeZone(id: ledger.id, timeZone: zone.identifier)
        let people = [innei, try store.addParticipant(ledgerId: ledger.id, name: "nuka"), try store.addParticipant(ledgerId: ledger.id, name: "razumi")]
        try store.setProfileAvatar("tabibito")
        try store.writer.write { db in
            for (person, avatar) in zip(people.dropFirst(), ["neko", "usagi"]) {
                try db.execute(sql: "UPDATE participant SET avatar = ?, updatedAt = ?, version = version + 1 WHERE id = ?",
                               arguments: [avatar, Date(), person.id.description])
                try SyncLog.touch(db, .participant, person.id)
            }
        }
        let all = people.map { ConsumerDraft($0.id) }

        let incheon = spot("Incheon International Airport", 37.4602, 126.4407, "transit")
        let kix = spot("関西国際空港 第1ターミナル", 34.4347, 135.2440, "transit")
        let kansai = spot("関西空港駅", 34.4359, 135.2435, "transit")
        let namba = spot("難波駅", 34.6627, 135.5016, "transit")
        let hotel = spot("ホテル難波", 34.6652, 135.5013, "lodging")
        let dotonbori = spot("道頓堀", 34.6687, 135.5013, "tickets")
        let kuromon = spot("黒門市場", 34.6650, 135.5066, "food")
        let castle = spot("大阪城 天守閣", 34.6873, 135.5262, "tickets")
        let shinsaibashi = spot("心斎橋筋", 34.6731, 135.5013, "shopping")
        let shinsekai = spot("串カツだるま 新世界", 34.6524, 135.5063, "food")
        let kaiyukan = spot("海遊館", 34.6545, 135.4289, "tickets")
        let tempozan = spot("天保山マーケットプレース", 34.6555, 135.4302, "food")
        let umeda = spot("梅田スカイビル", 34.7053, 135.4903, "tickets")
        let tsuruhashi = spot("鶴橋 焼肉", 34.6656, 135.5303, "food")
        let kintetsuNara = spot("近鉄奈良駅", 34.6840, 135.8273, "transit")
        let naraPark = spot("奈良公園", 34.6851, 135.8430, "tickets")
        let todaiji = spot("東大寺", 34.6890, 135.8398, "tickets")
        let shizuka = spot("志津香 公園店", 34.6835, 135.8350, "food")

        let spends: [Spend] = [
            Spend(day: -21, hour: 21, merchant: "Flights Seoul–Kansai ×3", payer: 0, amount: 538_800, category: "flights", currency: "CNY"),
            Spend(day: -3, hour: 22, merchant: "大阪周游卡 ×3", payer: 1, amount: 9_600, category: "tickets"),
            Spend(day: 0, hour: 12, minute: 40, merchant: "机场 SIM 卡", payer: 0, amount: 3_000, category: "other", place: kix),
            Spend(day: 0, hour: 13, minute: 5, merchant: "ラピート 難波", payer: 2, amount: 4_350, category: "transit", place: kansai),
            Spend(day: 0, hour: 15, merchant: "Hotel 難波 4晚", payer: 1, amount: 128_000, category: "lodging", place: hotel, until: (4, 10)),
            Spend(day: 0, hour: 15, minute: 10, merchant: "宿泊税", payer: 1, amount: 1_200, category: "lodging", place: hotel),
            Spend(day: 0, hour: 15, minute: 40, merchant: "Lawson 飲み物", payer: 0, amount: 860, category: "convenience"),
            Spend(day: 0, hour: 19, merchant: "道頓堀 たこ焼き", payer: 0, amount: 2_400, category: "food", place: spot("たこ焼き わなか 道頓堀", 34.6686, 135.5029, "food")),
            Spend(day: 0, hour: 21, minute: 30, merchant: "金龍ラーメン", payer: 1, amount: 2_700, category: "food", place: spot("金龍ラーメン 道頓堀", 34.6688, 135.5034, "food")),
            Spend(day: 0, hour: 22, minute: 10, merchant: "ドン・キホーテ 道頓堀", payer: 2, amount: 6_480, category: "shopping", place: spot("ドン・キホーテ 道頓堀", 34.6689, 135.5036, "shopping"), solo: true),
            Spend(day: 1, hour: 8, minute: 40, merchant: "Metro 1日券 ×3", payer: 0, amount: 2_460, category: "transit", place: namba),
            Spend(day: 1, hour: 9, minute: 30, merchant: "大阪城 天守閣", payer: 2, amount: 3_600, category: "tickets", place: castle),
            Spend(day: 1, hour: 10, minute: 45, merchant: "スタバ 大阪城公園", payer: 1, amount: 1_950, category: "food", place: spot("スターバックス 大阪城公園", 34.6845, 135.5287, "food")),
            Spend(day: 1, hour: 12, minute: 30, merchant: "黒門市場 海鮮丼", payer: 0, amount: 7_800, category: "food", place: kuromon),
            Spend(day: 1, hour: 15, merchant: "心斎橋 UNIQLO", payer: 0, amount: 12_800, category: "shopping", place: shinsaibashi, solo: true),
            Spend(day: 1, hour: 16, minute: 30, merchant: "551蓬莱 豚まん", payer: 1, amount: 1_800, category: "food", place: spot("551蓬莱 本店", 34.6667, 135.5016, "food")),
            Spend(day: 1, hour: 17, merchant: "道頓堀 クルーズ", payer: 2, amount: 4_500, category: "tickets", place: dotonbori),
            Spend(day: 1, hour: 18, minute: 20, merchant: "コインロッカー", payer: 2, amount: 700, category: "other", place: namba),
            Spend(day: 1, hour: 20, merchant: "串カツ だるま", payer: 1, amount: 9_600, category: "food", place: shinsekai),
            Spend(day: 1, hour: 22, minute: 30, merchant: "FamilyMart 夜宵", payer: 2, amount: 1_240, category: "convenience"),
            Spend(day: 2, hour: 8, minute: 30, merchant: "ICOCA 充值", payer: 0, amount: 3_000, category: "transit", place: namba),
            Spend(day: 2, hour: 9, merchant: "Lawson 早餐", payer: 2, amount: 1_620, category: "convenience"),
            Spend(day: 2, hour: 11, merchant: "海遊館", payer: 0, amount: 8_100, category: "tickets", place: kaiyukan),
            Spend(day: 2, hour: 11, minute: 50, merchant: "海遊館 纪念品", payer: 1, amount: 2_200, category: "shopping", place: kaiyukan, solo: true),
        ]
        var expenses: [String: (id: EntityID, place: Candidate?)] = [:]
        for spend in spends {
            let payer = people[spend.payer]
            let expense = try store.createExpense(ExpenseDraft(
                ledgerId: ledger.id, merchant: spend.merchant, category: spend.category, occurredAt: at(spend.day, spend.hour, spend.minute),
                endsAt: spend.until.map { at($0.day, $0.hour) }, timeZone: zone.identifier, currency: spend.currency,
                lines: [LineDraft(name: spend.merchant, amountMinor: spend.amount, consumers: spend.solo ? [ConsumerDraft(payer.id)] : all)],
                payments: [PaymentDraft(payer.id, amountMinor: spend.amount)]
            ))
            if let place = spend.place { try store.setExpensePlace(expenseId: expense.id, candidate: place) }
            expenses[spend.merchant] = (expense.id, spend.place)
        }
        try store.setRates(ledgerId: ledger.id, ["JPY": Decimal(string: "0.047")!], source: .manual)

        let stops: [Stop] = [
            Stop(day: 0, time: "09:05", kind: .flight, title: "Outbound Seoul → Kansai", place: incheon, to: kix, endTime: "11:00", zone: "Asia/Seoul", endZone: "Asia/Tokyo", link: "Flights Seoul–Kansai ×3", confirmation: "DEMO-ICN-KIX"),
            Stop(day: 0, time: "13:10", kind: .train, title: "南海ラピート", place: kansai, to: namba, endTime: "13:50", link: "ラピート 難波"),
            Stop(day: 0, time: "15:00", kind: .lodging, title: "Hotel 難波", endTime: "10:00", endDay: 4, link: "Hotel 難波 4晚", confirmation: "BK-58821"),
            Stop(day: 0, time: "19:00", kind: .meal, title: "道頓堀 たこ焼き", link: "道頓堀 たこ焼き"),
            Stop(day: 0, time: "21:30", kind: .meal, title: "金龍ラーメン", link: "金龍ラーメン"),
            Stop(day: 1, time: "09:30", kind: .sight, title: "大阪城", link: "大阪城 天守閣"),
            Stop(day: 1, time: "12:30", kind: .meal, title: "黒門市場", link: "黒門市場 海鮮丼"),
            Stop(day: 1, time: "14:30", kind: .sight, title: "心斎橋 逛街", place: shinsaibashi),
            Stop(day: 1, time: "17:00", kind: .sight, title: "道頓堀 クルーズ", link: "道頓堀 クルーズ"),
            Stop(day: 1, time: "20:00", kind: .meal, title: "串カツ だるま", link: "串カツ だるま"),
            Stop(day: 2, time: "11:00", kind: .sight, title: "海遊館", link: "海遊館"),
            Stop(day: 2, time: "13:00", kind: .meal, title: "天保山 午饭", place: tempozan),
            Stop(day: 2, time: "15:00", kind: .sight, title: "梅田スカイビル 空中庭園", place: umeda),
            Stop(day: 2, time: "19:00", kind: .meal, title: "鶴橋 焼肉", place: tsuruhashi),
            Stop(day: 2, time: "22:30", kind: .sight, title: "道頓堀 夜景", place: dotonbori),
            Stop(day: 3, time: "09:00", kind: .train, title: "近鉄奈良線", place: namba, to: kintetsuNara, endTime: "09:40"),
            Stop(day: 3, time: "10:00", kind: .sight, title: "奈良公園", place: naraPark),
            Stop(day: 3, time: "11:00", kind: .sight, title: "東大寺", place: todaiji),
            Stop(day: 3, time: "12:30", kind: .meal, title: "志津香 釜飯", place: shizuka),
            Stop(day: 3, time: "16:00", kind: .train, title: "近鉄 回難波", place: kintetsuNara, to: namba, endTime: "16:40"),
            Stop(day: 4, time: "08:30", kind: .meal, title: "黒門市場 早饭", place: kuromon),
            Stop(day: 4, time: "11:30", kind: .train, title: "南海ラピート", place: namba, to: kansai, endTime: "12:10"),
            Stop(day: 4, time: "14:40", kind: .flight, title: "Return Kansai → Seoul", place: kix, to: incheon, endTime: "16:30", endZone: "Asia/Seoul", confirmation: "DEMO-KIX-ICN"),
            Stop(day: nil, kind: .sight, title: "USJ 环球影城", place: spot("ユニバーサル・スタジオ・ジャパン", 34.6654, 135.4323, "tickets")),
            Stop(day: nil, kind: .sight, title: "あべのハルカス", place: spot("あべのハルカス", 34.6459, 135.5137, "tickets")),
        ]
        for stop in stops {
            let linked = stop.link.flatMap { expenses[$0] }
            let plan = try store.savePlan(id: nil, PlanDraft(
                ledgerId: ledger.id, kind: stop.kind, title: stop.title, startDate: stop.day.map { day($0) }, startTime: stop.time,
                endDate: stop.endTime == nil ? nil : day(stop.endDay ?? stop.day ?? 0), endTime: stop.endTime,
                timeZone: stop.zone, endTimeZone: stop.endZone, confirmation: stop.confirmation
            ), place: stop.place ?? linked?.place, endPlace: stop.to)
            if let linked { try store.setExpensePlan(expenseId: linked.id, planId: plan.id) }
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
