#if DEBUG
import CoreLocation
import Foundation
import GRDB
import LedgerDomain
import LedgerPersistence

enum PromoTrail {
    typealias Spot = (latitude: Double, longitude: Double)

    enum Step {
        case stay(String, String, Candidate)
        case move(String, String, [Spot])

        var start: String {
            switch self {
            case .stay(let start, _, _), .move(let start, _, _): start
            }
        }
    }

    static let footprintFile = AppServices.dataRoot.appending(path: "Sandbox/Footprint/footprint.sqlite")
    static let nowCutoff = "11:15"
    static var live: [Spot] { PromoWorld.current == .bangkok ? bangkokLive : kansaiLive }
    static var liveAnchor: Candidate { PromoWorld.current == .bangkok ? PromoBangkokSpot.chatuchak : PromoSpot.bamboo }
    private static var visits: [CityVisit] { PromoWorld.current == .bangkok ? bangkokVisits : kansaiVisits }
    private static var days: [(Int, [Step])] { PromoWorld.current == .bangkok ? bangkokDays : kansaiDays }

    private static let kansaiLive: [Spot] = [(35.0158, 135.6737), (35.0149, 135.6745), (35.0141, 135.6758), (35.0136, 135.6772),
                                              (35.0130, 135.6785), (35.0137, 135.6792), (35.0145, 135.6787), (35.0150, 135.6780)]

    static func seed(_ store: LedgerStore, trip: Ledger, stage: PromoStage, now: Date = Date()) throws {
        let footprint = try FootprintStore.onDisk(at: footprintFile)
        try footprint.append(points(stage: stage, now: now))
        for (index, visit) in visits.enumerated() where stage == .finished || index == 0 {
            guard let date = PromoSeed.tripDay(visit.day, stage: stage, now: now),
                  let arrivedAt = LocalClock.instant(date, visit.time, PromoSeed.tripZone.identifier) else { throw PromoSeed.Failure.clock }
            _ = try store.recordVisit(VisitDraft(ledgerId: trip.id, countryCode: visit.country, region: nil, city: visit.city, latitude: visit.spot.latitude,
                                                 longitude: visit.spot.longitude, arrivedAt: arrivedAt, timeZone: PromoSeed.tripZone.identifier))
        }
    }

    static func checkIn(_ store: LedgerStore, trip: Ledger, at date: Date = Date()) throws -> Visit? {
        let city = PromoContent.current.checkIn
        return try store.recordVisit(VisitDraft(ledgerId: trip.id, countryCode: city.country, region: nil, city: city.city, latitude: live[0].latitude,
                                                longitude: live[0].longitude, arrivedAt: date, timeZone: PromoSeed.tripZone.identifier))
    }

    static func points(stage: PromoStage, now: Date = Date()) -> [TrackPoint] {
        var noise = Noise()
        var points: [TrackPoint] = []
        for (day, steps) in days {
            guard let date = PromoSeed.tripDay(day, stage: stage, now: now) else { continue }
            for step in steps where stage == .finished || day < 2 || (day == 2 && step.start < nowCutoff) {
                points += generate(step, date: date, day: day, stage: stage, now: now, noise: &noise)
            }
        }
        return points
    }

    static func walk(_ path: [Spot], spacing: Double) -> [Spot] {
        var spots: [Spot] = []
        for (a, b) in zip(path, path.dropFirst()) {
            let count = max(1, Int(meters(a, b) / spacing))
            for index in 0..<count {
                let t = Double(index) / Double(count)
                spots.append((a.latitude + (b.latitude - a.latitude) * t, a.longitude + (b.longitude - a.longitude) * t))
            }
        }
        return spots + path.suffix(1)
    }

    static func cacheRoutes(_ store: LedgerStore, ledger: Ledger) throws {
        let (plans, places) = try store.writer.read { db in
            try (LedgerStore.fetchPlans(db, ledgerId: ledger.id), LedgerStore.fetchPlaces(db, ledgerId: ledger.id))
        }
        let byId = Dictionary(places.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let zone = ledger.timeZone ?? PromoSeed.tripZone.identifier
        var cache = JourneyRouteCache()
        var date = ledger.startsOn
        while let day = date, day <= (ledger.endsOn ?? day) {
            for leg in JourneyMapDay(date: day, plans: plans, places: byId, timeZone: zone).legs where leg.transport == nil {
                guard let from = leg.from.place, let to = leg.to.place else { continue }
                let distance = CLLocation(latitude: from.latitude, longitude: from.longitude).distance(from: CLLocation(latitude: to.latitude, longitude: to.longitude))
                var estimate = JourneyRouteCache.Estimate()
                for mode in TravelLeg.modesToRequest(distance: distance) { estimate.times[mode] = PromoChat.eta(mode, meters: distance) }
                cache.estimates[leg.cacheKey] = estimate
            }
            date = LocalClock.adding(days: 1, to: day)
        }
        try store.saveJourneyRouteCache(cache, ledgerId: ledger.id)
    }

    private static func generate(_ step: Step, date: String, day: Int, stage: PromoStage, now: Date, noise: inout Noise) -> [TrackPoint] {
        func instant(_ time: String) -> Date? {
            LocalClock.instant(date, PromoSeed.tripClock(time, day: day, stage: stage, now: now), PromoSeed.tripZone.identifier)
        }
        switch step {
        case .stay(let from, let to, let place):
            guard let start = instant(from), let end = instant(to), end > start else { return [] }
            return stride(from: start, through: end, by: 10 * 60).enumerated().map { index, at in
                TrackPoint(at: at, latitude: place.latitude + noise.next(0.00006), longitude: place.longitude + noise.next(0.00006),
                           accuracy: 15, source: index == 0 ? .visit : .fine)
            }
        case .move(let from, let to, let path):
            guard let start = instant(from), let end = instant(to), let first = path.first, let last = path.last else { return [] }
            let total = meters(first, last) > 20_000 ? 400.0 : 60.0
            let spots = walk(path, spacing: total)
            let step = end.timeIntervalSince(start) / Double(max(1, spots.count - 1))
            return spots.enumerated().map { index, spot in
                let edge = index == 0 || index == spots.count - 1
                return TrackPoint(at: start.addingTimeInterval(step * Double(index)), latitude: spot.latitude + (edge ? 0 : noise.next(0.00003)),
                                  longitude: spot.longitude + (edge ? 0 : noise.next(0.00003)), accuracy: 12, source: .fine)
            }
        }
    }

    private static func meters(_ a: Spot, _ b: Spot) -> Double {
        CLLocation(latitude: a.latitude, longitude: a.longitude).distance(from: CLLocation(latitude: b.latitude, longitude: b.longitude))
    }

    private struct Noise {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15

        mutating func next(_ amplitude: Double) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    typealias CityVisit = (day: Int, time: String, city: String, country: String, spot: Spot)

    private static let kansaiVisits: [CityVisit] = [
        (0, "08:10", "Tokyo", "JP", (35.7720, 140.3929)),
        (0, "12:50", "Kyoto", "JP", (34.9858, 135.7588)),
        (3, "14:30", "Osaka", "JP", (34.7025, 135.4959)),
    ]

    private static let kansaiDays: [(Int, [Step])] = [
        (0, [
            .stay("12:50", "13:10", PromoSpot.kyotoStation),
            .move("13:10", "13:35", [(34.9858, 135.7588), (34.9905, 135.7640), (34.9960, 135.7690), (35.0010, 135.7705), (35.0046, 135.7712)]),
            .stay("13:35", "17:20", PromoSpot.inn),
            .move("17:20", "17:30", [(35.0046, 135.7712), (35.0040, 135.7735), (35.0037, 135.7751)]),
            .stay("17:30", "19:10", PromoSpot.gion),
            .move("19:10", "19:25", [(35.0037, 135.7751), (35.0045, 135.7725), (35.0060, 135.7707)]),
            .stay("19:25", "21:30", PromoSpot.pontocho),
            .move("21:30", "21:45", [(35.0060, 135.7707), (35.0089, 135.7718), (35.0046, 135.7712)]),
            .stay("21:45", "23:30", PromoSpot.inn),
        ]),
        (1, [
            .stay("07:30", "08:50", PromoSpot.inn),
            .move("08:50", "09:25", [(35.0046, 135.7712), (35.0005, 135.7760), (34.9975, 135.7800), (34.9949, 135.7850)]),
            .stay("09:25", "10:50", PromoSpot.kiyomizu),
            .move("10:50", "11:00", [(34.9949, 135.7850), (34.9958, 135.7830), (34.9965, 135.7810)]),
            .stay("11:00", "12:10", PromoSpot.sannenzaka),
            .move("12:10", "12:30", [(34.9965, 135.7810), (35.0000, 135.7760), (35.0039, 135.7681)]),
            .stay("12:30", "13:40", PromoSpot.ramen),
            .move("13:40", "14:25", [(35.0039, 135.7681), (34.9950, 135.7700), (34.9850, 135.7710), (34.9750, 135.7715), (34.9671, 135.7727)]),
            .move("14:30", "15:50", [(34.9671, 135.7727), (34.9660, 135.7775), (34.9640, 135.7810), (34.9622, 135.7848), (34.9645, 135.7815), (34.9671, 135.7727)]),
            .move("15:55", "16:30", [(34.9671, 135.7727), (34.9800, 135.7730), (34.9900, 135.7770), (34.9990, 135.7800)]),
            .stay("16:30", "17:20", PromoSpot.parfait),
            .move("17:20", "18:00", [(34.9990, 135.7800), (35.0010, 135.7775), (35.0028, 135.7745)]),
            .stay("18:00", "20:40", PromoSpot.kaiseki),
            .move("20:40", "20:55", [(35.0028, 135.7745), (35.0040, 135.7725), (35.0046, 135.7712)]),
            .stay("20:55", "23:30", PromoSpot.inn),
        ]),
        (2, [
            .stay("07:30", "07:55", PromoSpot.inn),
            .move("07:55", "08:00", [(35.0046, 135.7712), (35.0052, 135.7700)]),
            .stay("08:00", "08:30", PromoSpot.bakery),
            .move("08:30", "09:00", [(35.0052, 135.7700), (35.0036, 135.7595), (35.0050, 135.7450), (35.0080, 135.7200), (35.0094, 135.6812),
                                     (35.0130, 135.6760), (35.0170, 135.6713)]),
            .stay("09:00", "09:45", PromoSpot.bamboo),
            .move("09:45", "09:55", [(35.0170, 135.6713), (35.0162, 135.6728), (35.0158, 135.6737)]),
            .stay("09:55", "11:10", PromoSpot.tenryuji),
            .move("11:20", "11:55", live),
            .stay("12:00", "13:20", PromoSpot.tofu),
            .move("13:20", "14:20", [(35.0150, 135.6780), (35.0200, 135.6950), (35.0280, 135.7100), (35.0350, 135.7200), (35.0394, 135.7292)]),
            .stay("14:25", "15:40", PromoSpot.kinkakuji),
            .move("15:40", "16:25", [(35.0394, 135.7292), (35.0300, 135.7420), (35.0150, 135.7560), (35.0080, 135.7620), (35.0050, 135.7649)]),
            .stay("16:30", "18:40", PromoSpot.nishiki),
            .move("18:40", "19:25", [(35.0050, 135.7649), (35.0045, 135.7670), (35.0040, 135.7690)]),
            .stay("19:30", "21:40", PromoSpot.izakaya),
            .move("21:40", "21:55", [(35.0040, 135.7690), (35.0046, 135.7712)]),
            .stay("21:55", "23:30", PromoSpot.inn),
        ]),
        (3, [
            .stay("07:40", "08:30", PromoSpot.inn),
            .move("08:30", "09:00", [(35.0046, 135.7712), (35.0100, 135.7760), (35.0200, 135.7880), (35.0266, 135.7949)]),
            .stay("09:00", "09:40", PromoSpot.philosophers),
            .move("09:40", "10:30", [(35.0266, 135.7949), (35.0268, 135.7965), (35.0270, 135.7982)]),
            .stay("10:30", "11:40", PromoSpot.ginkakuji),
            .move("11:40", "12:25", [(35.0270, 135.7982), (35.0258, 135.7955), (35.0245, 135.7930)]),
            .stay("12:25", "13:15", PromoSpot.soba),
            .move("13:15", "13:55", [(35.0245, 135.7930), (35.0100, 135.7800), (34.9950, 135.7680), (34.9858, 135.7588)]),
            .move("14:00", "14:30", [(34.9858, 135.7588), (34.9400, 135.7000), (34.8900, 135.6400), (34.8500, 135.6170), (34.8000, 135.5700),
                                     (34.7330, 135.5000), (34.7025, 135.4959)]),
            .move("14:35", "15:25", [(34.7025, 135.4959), (34.6930, 135.5000), (34.6800, 135.5010), (34.6652, 135.5013)]),
            .stay("15:30", "18:40", PromoSpot.lantern),
            .move("18:40", "18:55", [(34.6652, 135.5013), (34.6687, 135.5013)]),
            .stay("19:00", "21:20", PromoSpot.dotonbori),
            .move("21:20", "21:30", [(34.6687, 135.5013), (34.6690, 135.5030)]),
            .stay("21:30", "22:40", PromoSpot.sakeBar),
            .move("22:40", "22:55", [(34.6690, 135.5030), (34.6670, 135.5020), (34.6652, 135.5013)]),
            .stay("22:55", "23:40", PromoSpot.lantern),
        ]),
        (4, [
            .stay("07:50", "08:50", PromoSpot.lantern),
            .move("08:50", "09:30", [(34.6652, 135.5013), (34.6750, 135.5100), (34.6830, 135.5200), (34.6873, 135.5262)]),
            .stay("09:30", "11:15", PromoSpot.castle),
            .move("11:15", "11:55", [(34.6873, 135.5262), (34.6780, 135.5180), (34.6700, 135.5100), (34.6650, 135.5066)]),
            .stay("12:00", "14:30", PromoSpot.kuromon),
            .move("14:30", "14:50", [(34.6650, 135.5066), (34.6658, 135.5035), (34.6662, 135.5010)]),
            .stay("14:50", "15:40", PromoSpot.souvenirs),
            .move("15:40", "15:55", [(34.6662, 135.5010), (34.6627, 135.5016)]),
        ]),
    ]
}
#endif
