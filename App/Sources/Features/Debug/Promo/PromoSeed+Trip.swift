#if DEBUG
import Foundation
import LedgerDomain
import LedgerPersistence

extension PromoStage {
    var firstDayOffset: Int {
        switch self {
        case .upcoming: 9
        case .inProgress: -2
        case .finished: -9
        }
    }
}

extension PromoSeed {
    static var tripZone: TimeZone { TimeZone(identifier: PromoContent.current.tripZone) ?? .current }
    private static let todayAnchor = 11 * 60 + 20

    enum Traveler: CaseIterable {
        case me, alex, sam
    }

    static func tripDay(_ index: Int, stage: PromoStage, now: Date = Date()) -> String? {
        LocalClock.adding(days: stage.firstDayOffset + index, to: LocalClock.string(now, in: tripZone))
    }

    static func tripClock(_ time: String, day: Int, stage: PromoStage, now: Date = Date()) -> String {
        guard stage == .inProgress, day == 2, let minutes = LocalClock.minutes(time) else { return time }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tripZone
        let clock = calendar.dateComponents([.hour, .minute], from: now)
        let current = ((clock.hour ?? 0) * 60 + (clock.minute ?? 0)) / 5 * 5
        let shifted = min(max(minutes - todayAnchor + current, 0), 23 * 60 + 59)
        return String(format: "%02d:%02d", shifted / 60, shifted % 60)
    }

    static func seedTrip(_ store: LedgerStore, stage: PromoStage, now: Date = Date()) throws {
        func day(_ index: Int) throws -> String {
            guard let day = tripDay(index, stage: stage, now: now) else { throw Failure.clock }
            return day
        }
        let (trip, me) = try store.createLedger(name: tripName, currency: PromoContent.current.tripCurrency, startsOn: day(0), endsOn: day(4), myName: myName)
        try store.setLedgerTimeZone(id: trip.id, timeZone: tripZone.identifier)
        let alex = try addCompanion(store, ledgerId: trip.id, name: "Alex", avatar: "shiba", actor: alexActor)
        let sam = try addCompanion(store, ledgerId: trip.id, name: "Sam", avatar: "neko", actor: samActor)
        try share(store, ledgerId: trip.id)
        let people: [Traveler: Participant] = [.me: me, .alex: alex, .sam: sam]

        var plans: [String: (id: EntityID, place: Candidate?)] = [:]
        for stop in stops {
            let plan = try store.savePlan(id: nil, PlanDraft(
                ledgerId: trip.id, kind: stop.kind, title: stop.title, startDate: day(stop.day), startTime: tripClock(stop.time, day: stop.day, stage: stage, now: now),
                endDate: stop.endTime == nil ? nil : day(stop.endDay ?? stop.day), endTime: stop.endTime,
                timeZone: stop.zone ?? tripZone.identifier, endTimeZone: stop.endTime == nil ? nil : stop.endZone ?? tripZone.identifier,
                confirmation: stop.confirmation
            ), place: stop.place, endPlace: stop.to)
            plans[stop.title] = (plan.id, stop.place)
        }

        for spend in spends where spend.isIncluded(in: stage) {
            let date = try day(spend.day)
            guard let occurredAt = LocalClock.instant(date, tripClock(spend.time, day: spend.day, stage: stage, now: now), tripZone.identifier),
                  let payer = people[spend.payer] else { throw Failure.clock }
            let linked = spend.plan.flatMap { plans[$0] }
            let consumers = spend.consumers.compactMap { people[$0] }.map { ConsumerDraft($0.id) }
            let expense = try store.createExpense(ExpenseDraft(
                ledgerId: trip.id, merchant: spend.merchant, category: spend.category, occurredAt: occurredAt, timeZone: tripZone.identifier,
                currency: PromoContent.current.tripCurrency, lines: [LineDraft(name: spend.merchant, amountMinor: spend.amount, consumers: consumers)],
                payments: [PaymentDraft(payer.id, amountMinor: spend.amount)], planId: linked?.id
            ))
            if let place = spend.place ?? linked?.place { try store.setExpensePlace(expenseId: expense.id, candidate: place) }
        }
    }

    struct Stop {
        var day: Int
        var time: String
        var kind: PlanKind
        var title: String
        var place: Candidate?
        var to: Candidate?
        var endTime: String?
        var endDay: Int?
        var confirmation: String?
        var zone: String?
        var endZone: String?
    }

    struct Spend {
        var day: Int
        var time: String
        var merchant: String
        var category: String
        var payer: Traveler
        var amount: Int64
        var consumers = Traveler.allCases
        var plan: String?
        var place: Candidate?

        func isIncluded(in stage: PromoStage) -> Bool {
            switch stage {
            case .upcoming: day < 0
            case .inProgress: day < 2 || (day == 2 && time < "12:00")
            case .finished: true
            }
        }
    }

    private static var stops: [Stop] { PromoWorld.current == .bangkok ? bangkokStops : kansaiStops }
    private static var spends: [Spend] { PromoWorld.current == .bangkok ? bangkokSpends : kansaiSpends }

    private static let kansaiStops: [Stop] = [
        Stop(day: 0, time: "09:20", kind: .flight, title: "Skyline Air · NRT → KIX", place: PromoSpot.narita, to: PromoSpot.kansaiAirport, endTime: "10:55", confirmation: "K7QM2D"),
        Stop(day: 0, time: "11:30", kind: .train, title: "Haruka to Kyoto", place: PromoSpot.kansaiStation, to: PromoSpot.kyotoStation, endTime: "12:50"),
        Stop(day: 0, time: "15:00", kind: .lodging, title: "Kamo River Inn", place: PromoSpot.inn, endTime: "10:00", endDay: 3, confirmation: "KR-2048"),
        Stop(day: 0, time: "17:30", kind: .sight, title: "Gion evening walk", place: PromoSpot.gion),
        Stop(day: 0, time: "19:30", kind: .meal, title: "Pontocho dinner", place: PromoSpot.pontocho),
        Stop(day: 1, time: "09:30", kind: .sight, title: "Kiyomizu-dera", place: PromoSpot.kiyomizu),
        Stop(day: 1, time: "11:00", kind: .sight, title: "Sannenzaka", place: PromoSpot.sannenzaka),
        Stop(day: 1, time: "12:30", kind: .meal, title: "Ramen Kazan", place: PromoSpot.ramen),
        Stop(day: 1, time: "14:30", kind: .sight, title: "Fushimi Inari Taisha", place: PromoSpot.fushimi),
        Stop(day: 1, time: "16:30", kind: .meal, title: "Matcha parfait", place: PromoSpot.parfait),
        Stop(day: 1, time: "19:00", kind: .meal, title: "Kaiseki Hanaya", place: PromoSpot.kaiseki),
        Stop(day: 2, time: "08:00", kind: .meal, title: "Morning Bakery", place: PromoSpot.bakery),
        Stop(day: 2, time: "09:00", kind: .sight, title: "Arashiyama Bamboo Grove", place: PromoSpot.bamboo),
        Stop(day: 2, time: "10:00", kind: .sight, title: "Tenryu-ji", place: PromoSpot.tenryuji),
        Stop(day: 2, time: "12:00", kind: .meal, title: "Tofu House Saga", place: PromoSpot.tofu),
        Stop(day: 2, time: "14:30", kind: .sight, title: "Kinkaku-ji", place: PromoSpot.kinkakuji),
        Stop(day: 2, time: "16:30", kind: .sight, title: "Nishiki Market", place: PromoSpot.nishiki),
        Stop(day: 2, time: "19:30", kind: .meal, title: "Izakaya Tori", place: PromoSpot.izakaya),
        Stop(day: 3, time: "09:00", kind: .sight, title: "Philosopher's Path", place: PromoSpot.philosophers),
        Stop(day: 3, time: "10:30", kind: .sight, title: "Ginkaku-ji", place: PromoSpot.ginkakuji),
        Stop(day: 3, time: "14:00", kind: .train, title: "JR to Osaka", place: PromoSpot.kyotoStation, to: PromoSpot.osakaStation, endTime: "14:30"),
        Stop(day: 3, time: "15:30", kind: .lodging, title: "Namba Lantern Hotel", place: PromoSpot.lantern, endTime: "11:00", endDay: 4, confirmation: "NL-3107"),
        Stop(day: 3, time: "19:00", kind: .meal, title: "Dotonbori street food", place: PromoSpot.dotonbori),
        Stop(day: 4, time: "09:30", kind: .sight, title: "Osaka Castle", place: PromoSpot.castle),
        Stop(day: 4, time: "12:00", kind: .meal, title: "Kuromon Market", place: PromoSpot.kuromon),
        Stop(day: 4, time: "18:20", kind: .flight, title: "Skyline Air · KIX → NRT", place: PromoSpot.kansaiAirport, to: PromoSpot.narita, endTime: "19:40", confirmation: "K7QR8F"),
    ]

    private static let kansaiSpends: [Spend] = [
        Spend(day: -30, time: "21:00", merchant: "Skyline Air · NRT → KIX ×3", category: "flights", payer: .me, amount: 18_900, plan: "Skyline Air · NRT → KIX"),
        Spend(day: -28, time: "22:10", merchant: "Kamo River Inn · 3 nights", category: "lodging", payer: .alex, amount: 35_700, plan: "Kamo River Inn"),
        Spend(day: -26, time: "20:40", merchant: "Namba Lantern Hotel · 1 night", category: "lodging", payer: .sam, amount: 15_000, plan: "Namba Lantern Hotel"),
        Spend(day: 0, time: "11:25", merchant: "Haruka ×3", category: "transit", payer: .me, amount: 5_400, plan: "Haruka to Kyoto"),
        Spend(day: 0, time: "13:00", merchant: "Station bento", category: "food", payer: .me, amount: 4_800, place: PromoSpot.kyotoStation),
        Spend(day: 0, time: "19:30", merchant: "Pontocho dinner", category: "food", payer: .sam, amount: 15_600, plan: "Pontocho dinner"),
        Spend(day: 0, time: "22:00", merchant: "Konbini snacks", category: "convenience", payer: .me, amount: 1_200, place: PromoSpot.konbini),
        Spend(day: 1, time: "09:00", merchant: "Bus day pass ×3", category: "transit", payer: .me, amount: 2_100),
        Spend(day: 1, time: "09:30", merchant: "Kiyomizu-dera ×3", category: "tickets", payer: .me, amount: 1_200, plan: "Kiyomizu-dera"),
        Spend(day: 1, time: "12:30", merchant: "Ramen Kazan", category: "food", payer: .sam, amount: 3_900, plan: "Ramen Kazan"),
        Spend(day: 1, time: "16:30", merchant: "Matcha parfait", category: "food", payer: .sam, amount: 3_600, plan: "Matcha parfait"),
        Spend(day: 1, time: "19:00", merchant: "Kaiseki Hanaya", category: "food", payer: .me, amount: 18_000, plan: "Kaiseki Hanaya"),
        Spend(day: 2, time: "08:00", merchant: "Morning Bakery", category: "food", payer: .me, amount: 2_700, plan: "Morning Bakery"),
        Spend(day: 2, time: "10:00", merchant: "Tenryu-ji ×3", category: "tickets", payer: .alex, amount: 1_500, plan: "Tenryu-ji"),
        Spend(day: 2, time: "12:00", merchant: "Tofu House Saga", category: "food", payer: .me, amount: 6_600, plan: "Tofu House Saga"),
        Spend(day: 2, time: "14:30", merchant: "Kinkaku-ji ×3", category: "tickets", payer: .alex, amount: 1_500, plan: "Kinkaku-ji"),
        Spend(day: 2, time: "16:30", merchant: "Nishiki Market snacks", category: "food", payer: .sam, amount: 3_300, plan: "Nishiki Market"),
        Spend(day: 2, time: "19:30", merchant: "Izakaya Tori", category: "food", payer: .sam, amount: 12_600, plan: "Izakaya Tori"),
        Spend(day: 3, time: "10:30", merchant: "Ginkaku-ji ×3", category: "tickets", payer: .alex, amount: 1_500, plan: "Ginkaku-ji"),
        Spend(day: 3, time: "12:30", merchant: "Soba Kawa", category: "food", payer: .me, amount: 4_200, place: PromoSpot.soba),
        Spend(day: 3, time: "14:00", merchant: "JR to Osaka ×3", category: "transit", payer: .me, amount: 1_740, plan: "JR to Osaka"),
        Spend(day: 3, time: "19:00", merchant: "Dotonbori street food", category: "food", payer: .sam, amount: 5_400, plan: "Dotonbori street food"),
        Spend(day: 3, time: "21:30", merchant: "Sake Bar Hotaru", category: "alcohol", payer: .me, amount: 4_400, consumers: [.me, .alex], place: PromoSpot.sakeBar),
        Spend(day: 4, time: "09:30", merchant: "Osaka Castle ×3", category: "tickets", payer: .alex, amount: 1_800, plan: "Osaka Castle"),
        Spend(day: 4, time: "12:00", merchant: "Kuromon Market", category: "food", payer: .alex, amount: 7_200, plan: "Kuromon Market"),
        Spend(day: 4, time: "15:00", merchant: "Matcha souvenirs", category: "souvenirs", payer: .sam, amount: 3_800, consumers: [.sam], place: PromoSpot.souvenirs),
        Spend(day: 4, time: "16:00", merchant: "Train to KIX ×3", category: "transit", payer: .me, amount: 2_760, place: PromoSpot.namba),
    ]
}

enum PromoSpot {
    static func place(_ key: String, _ name: String, _ latitude: Double, _ longitude: Double, _ category: String) -> Candidate {
        Candidate(name: name, latitude: latitude, longitude: longitude, providerId: "promo-\(key)", category: category)
    }

    static let narita = place("narita", "Narita Airport Terminal 1", 35.7720, 140.3929, "transit")
    static let kansaiAirport = place("kix", "Kansai International Airport", 34.4347, 135.2440, "transit")
    static let kansaiStation = place("kix-station", "Kansai Airport Station", 34.4359, 135.2435, "transit")
    static let kyotoStation = place("kyoto-station", "Kyoto Station", 34.9858, 135.7588, "transit")
    static let inn = place("kamo-river-inn", "Kamo River Inn", 35.0046, 135.7712, "lodging")
    static let gion = place("gion", "Gion", 35.0037, 135.7751, "tickets")
    static let pontocho = place("pontocho", "Pontocho Alley", 35.0060, 135.7707, "food")
    static let konbini = place("konbini", "Sanjo Konbini", 35.0089, 135.7718, "convenience")
    static let kiyomizu = place("kiyomizu", "Kiyomizu-dera", 34.9949, 135.7850, "tickets")
    static let sannenzaka = place("sannenzaka", "Sannenzaka", 34.9965, 135.7810, "shopping")
    static let ramen = place("ramen-kazan", "Ramen Kazan", 35.0039, 135.7681, "food")
    static let fushimi = place("fushimi-inari", "Fushimi Inari Taisha", 34.9671, 135.7727, "tickets")
    static let parfait = place("matcha-house", "Uji Matcha House", 34.9990, 135.7800, "food")
    static let kaiseki = place("kaiseki-hanaya", "Kaiseki Hanaya", 35.0028, 135.7745, "food")
    static let bakery = place("morning-bakery", "Morning Bakery", 35.0052, 135.7700, "food")
    static let bamboo = place("bamboo-grove", "Arashiyama Bamboo Grove", 35.0170, 135.6713, "tickets")
    static let tenryuji = place("tenryuji", "Tenryu-ji", 35.0158, 135.6737, "tickets")
    static let tofu = place("tofu-house", "Tofu House Saga", 35.0150, 135.6780, "food")
    static let kinkakuji = place("kinkakuji", "Kinkaku-ji", 35.0394, 135.7292, "tickets")
    static let nishiki = place("nishiki", "Nishiki Market", 35.0050, 135.7649, "food")
    static let izakaya = place("izakaya-tori", "Izakaya Tori", 35.0040, 135.7690, "food")
    static let philosophers = place("philosophers-path", "Philosopher's Path", 35.0266, 135.7949, "tickets")
    static let ginkakuji = place("ginkakuji", "Ginkaku-ji", 35.0270, 135.7982, "tickets")
    static let soba = place("soba-kawa", "Soba Kawa", 35.0245, 135.7930, "food")
    static let osakaStation = place("osaka-station", "Osaka Station", 34.7025, 135.4959, "transit")
    static let lantern = place("namba-lantern", "Namba Lantern Hotel", 34.6652, 135.5013, "lodging")
    static let dotonbori = place("dotonbori", "Dotonbori", 34.6687, 135.5013, "food")
    static let sakeBar = place("sake-bar-hotaru", "Sake Bar Hotaru", 34.6690, 135.5030, "food")
    static let castle = place("osaka-castle", "Osaka Castle", 34.6873, 135.5262, "tickets")
    static let kuromon = place("kuromon", "Kuromon Market", 34.6650, 135.5066, "food")
    static let souvenirs = place("matcha-corner", "Matcha Corner Namba", 34.6662, 135.5010, "shopping")
    static let namba = place("namba-station", "Namba Station", 34.6627, 135.5016, "transit")
}
#endif
