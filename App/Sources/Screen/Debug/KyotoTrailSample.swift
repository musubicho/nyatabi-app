import Foundation
import LedgerDomain

enum KyotoTrailSample {
    static let trip = make()
    static let month = repeated(cycles: 10)

    private static func repeated(cycles: Int) -> TrailTrip {
        let base = trip
        let shift: (Int) -> TimeInterval = { TimeInterval($0 * 3 * 86_400) }
        let points = (0..<cycles).flatMap { cycle in
            base.points.map { TrackPoint(at: $0.at.addingTimeInterval(shift(cycle)), latitude: $0.latitude, longitude: $0.longitude, accuracy: $0.accuracy, source: $0.source) }
        }
        let expenses = (0..<cycles).flatMap { cycle in
            base.expenses.map { expense in
                var copy = expense
                copy.id = "\(expense.id)-\(cycle)"
                copy.at = expense.at.addingTimeInterval(shift(cycle))
                return copy
            }
        }
        return TrailTrip(title: String(localized: "A Month in Kyoto"), timeZone: base.timeZone, points: points, expenses: expenses,
                         places: base.places, checkIns: base.checkIns, countries: base.countries)
    }

    private static let zone = "Asia/Tokyo"

    private enum Step {
        case stay(String, String, Double, Double)
        case move(String, String, [(Double, Double)])
        case jump(String, String, (Double, Double), (Double, Double))

        var start: String {
            switch self {
            case .stay(let start, _, _, _), .move(let start, _, _), .jump(let start, _, _, _): start
            }
        }
    }

    private struct Noise {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15

        mutating func next(_ amplitude: Double) -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) / Double(1 << 53) * 2 - 1) * amplitude
        }
    }

    private static let places: [TrailPlace] = ([
        ("Kyoto Station", 34.9858, 135.7588), ("Fushimi Inari Taisha", 34.9671, 135.7727), ("Senbon Torii", 34.9652, 135.7790), ("Inari Mountain Trail", 34.9632, 135.7835),
        ("Kiyomizu-dera", 34.9949, 135.7850), ("Yasaka Shrine", 35.0037, 135.7788), ("Hanamikoji", 35.0025, 135.7752),
        ("Pontocho", 35.0055, 135.7712), ("Hotel · Shijo Karasuma", 35.0036, 135.7595), ("Arashiyama Bamboo Grove", 35.0170, 135.6713),
        ("Tenryu-ji", 35.0158, 135.6738), ("Togetsukyo Bridge", 35.0130, 135.6785), ("Kinkaku-ji", 35.0394, 135.7292),
        ("Nishiki Market", 35.0050, 135.7649), ("Ginkaku-ji", 35.0270, 135.7982), ("Eikan-do", 35.0147, 135.7943),
        ("Nanzen-ji", 35.0110, 135.7932), ("Heian Shrine", 35.0160, 135.7824), ("Nagoya Station", 35.1709, 136.8815),
    ] as [(String, Double, Double)]).map { TrailPlace(name: $0.0, latitude: $0.1, longitude: $0.2) }

    private static let days: [(date: String, fineUntil: String, steps: [Step])] = [
        ("2026-11-20", "24:00", [
            .jump("09:05", "09:38", (35.1709, 136.8815), (34.9858, 135.7588)),
            .stay("09:38", "10:05", 34.9858, 135.7588),
            .move("10:05", "10:25", [(34.9858, 135.7588), (34.9800, 135.7640), (34.9740, 135.7700), (34.9671, 135.7712)]),
            .move("10:25", "11:50", [(34.9671, 135.7727), (34.9668, 135.7752), (34.9660, 135.7775), (34.9652, 135.7790), (34.9640, 135.7810),
                                     (34.9631, 135.7833), (34.9622, 135.7848), (34.9640, 135.7822), (34.9655, 135.7795), (34.9668, 135.7745), (34.9675, 135.7722)]),
            .stay("11:55", "12:45", 34.9680, 135.7718),
            .move("12:45", "13:20", [(34.9680, 135.7718), (34.9760, 135.7700), (34.9870, 135.7690), (34.9930, 135.7710), (34.9950, 135.7760), (34.9958, 135.7810), (34.9949, 135.7850)]),
            .stay("13:20", "14:30", 34.9949, 135.7850),
            .move("14:30", "15:20", [(34.9949, 135.7850), (34.9965, 135.7815), (34.9985, 135.7805), (35.0005, 135.7795), (35.0025, 135.7790), (35.0037, 135.7788)]),
            .stay("15:20", "15:50", 35.0037, 135.7788),
            .move("15:50", "16:10", [(35.0037, 135.7788), (35.0036, 135.7765), (35.0025, 135.7752)]),
            .stay("16:10", "16:45", 35.0025, 135.7752),
            .move("16:45", "17:05", [(35.0025, 135.7752), (35.0040, 135.7730), (35.0055, 135.7712)]),
            .stay("17:05", "19:00", 35.0055, 135.7712),
            .move("19:00", "19:25", [(35.0055, 135.7712), (35.0040, 135.7680), (35.0037, 135.7640), (35.0036, 135.7595)]),
            .stay("19:25", "23:40", 35.0036, 135.7595),
        ]),
        ("2026-11-21", "12:20", [
            .stay("07:40", "08:20", 35.0036, 135.7595),
            .move("08:20", "08:55", [(35.0036, 135.7595), (35.0050, 135.7450), (35.0080, 135.7200), (35.0090, 135.7000), (35.0094, 135.6812)]),
            .move("08:55", "09:15", [(35.0094, 135.6812), (35.0120, 135.6770), (35.0150, 135.6740), (35.0170, 135.6713)]),
            .stay("09:15", "09:45", 35.0170, 135.6713),
            .move("09:45", "09:55", [(35.0170, 135.6713), (35.0162, 135.6728), (35.0158, 135.6738)]),
            .stay("09:55", "10:45", 35.0158, 135.6738),
            .move("10:45", "11:05", [(35.0158, 135.6738), (35.0140, 135.6760), (35.0130, 135.6785)]),
            .stay("11:05", "12:20", 35.0135, 135.6790),
            .move("12:20", "13:10", [(35.0135, 135.6790), (35.0200, 135.6950), (35.0280, 135.7100), (35.0350, 135.7200), (35.0394, 135.7292)]),
            .stay("13:10", "14:10", 35.0394, 135.7292),
            .move("14:10", "14:20", [(35.0394, 135.7292), (35.0360, 135.7330)]),
            .move("16:30", "16:40", [(35.0080, 135.7620), (35.0050, 135.7649)]),
            .stay("16:40", "17:40", 35.0050, 135.7649),
            .move("17:40", "18:00", [(35.0050, 135.7649), (35.0040, 135.7620), (35.0036, 135.7595)]),
            .stay("18:00", "23:30", 35.0036, 135.7595),
        ]),
        ("2026-11-22", "24:00", [
            .stay("07:50", "08:30", 35.0036, 135.7595),
            .move("08:30", "09:00", [(35.0036, 135.7595), (35.0100, 135.7700), (35.0200, 135.7850), (35.0260, 135.7950), (35.0270, 135.7982)]),
            .stay("09:00", "09:50", 35.0270, 135.7982),
            .move("09:50", "10:35", [(35.0270, 135.7982), (35.0268, 135.7950), (35.0240, 135.7948), (35.0210, 135.7944), (35.0180, 135.7942), (35.0147, 135.7943)]),
            .stay("10:35", "11:35", 35.0147, 135.7943),
            .move("11:35", "11:45", [(35.0147, 135.7943), (35.0125, 135.7938), (35.0110, 135.7932)]),
            .stay("11:45", "13:00", 35.0110, 135.7932),
            .move("13:00", "13:35", [(35.0110, 135.7932), (35.0130, 135.7880), (35.0160, 135.7824)]),
            .stay("13:35", "14:05", 35.0160, 135.7824),
            .move("14:05", "14:45", [(35.0160, 135.7824), (35.0110, 135.7790), (35.0090, 135.7720), (35.0089, 135.7714)]),
            .move("14:45", "15:15", [(35.0089, 135.7714), (35.0000, 135.7650), (34.9900, 135.7600), (34.9858, 135.7588)]),
            .stay("15:15", "16:00", 34.9858, 135.7588),
            .jump("16:00", "16:35", (34.9858, 135.7588), (35.1709, 136.8815)),
        ]),
    ]

    private static let expenses: [(String, String, String, String, String, String, Double, Double)] = [
        ("2026-11-20", "12:10", "Kitsune udon", "food", "¥2,800", "Aki", 34.9680, 135.7718),
        ("2026-11-20", "13:30", "Kiyomizu-dera tickets", "tickets", "¥1,600", "Ren", 34.9949, 135.7850),
        ("2026-11-20", "16:20", "Matcha and wagashi", "desserts", "¥1,900", "Aki", 35.0025, 135.7752),
        ("2026-11-20", "17:20", "Pontocho kaiseki", "food", "¥12,400", "Ren", 35.0055, 135.7712),
        ("2026-11-21", "10:00", "Tenryu-ji garden", "tickets", "¥1,000", "Aki", 35.0158, 135.6738),
        ("2026-11-21", "11:20", "Yudofu lunch", "food", "¥4,200", "Ren", 35.0135, 135.6790),
        ("2026-11-21", "12:25", "Taxi to Kinkaku-ji", "taxi", "¥3,900", "Aki", 35.0135, 135.6790),
        ("2026-11-21", "13:15", "Kinkaku-ji tickets", "tickets", "¥1,000", "Ren", 35.0394, 135.7292),
        ("2026-11-21", "16:50", "Tamagoyaki and fish cakes", "food", "¥2,400", "Aki", 35.0050, 135.7649),
        ("2026-11-22", "09:05", "Ginkaku-ji tickets", "tickets", "¥1,000", "Ren", 35.0270, 135.7982),
        ("2026-11-22", "10:40", "Eikan-do autumn leaves", "tickets", "¥2,000", "Aki", 35.0147, 135.7943),
        ("2026-11-22", "12:00", "Nanzen-ji yudofu", "food", "¥3,600", "Ren", 35.0110, 135.7932),
        ("2026-11-22", "15:30", "Yatsuhashi and pickles", "souvenirs", "¥5,800", "Aki", 34.9858, 135.7588),
    ]

    private static func make() -> TrailTrip {
        var noise = Noise()
        var points: [TrackPoint] = []
        for day in days {
            for step in day.steps { points += generate(step, date: day.date, fine: step.start < day.fineUntil, noise: &noise) }
        }
        let trailExpenses = expenses.enumerated().map { index, row in
            TrailExpense(id: "kyoto-\(index)", title: row.2, category: row.3, amount: row.4, payer: row.5,
                         at: instant(row.0, row.1), latitude: row.6, longitude: row.7, value: Int64(row.4.filter(\.isNumber)) ?? 0)
        }
        let checkIns = [
            TrackWaypoint(kind: .checkIn, name: "Nagoya", at: instant("2026-11-20", "09:05"), latitude: 35.1709, longitude: 136.8815),
            TrackWaypoint(kind: .checkIn, name: "Kyoto", at: instant("2026-11-20", "09:38"), latitude: 34.9858, longitude: 135.7588),
        ]
        return TrailTrip(title: String(localized: "Kyoto in Autumn"), timeZone: TimeZone(identifier: zone)!, points: points,
                         expenses: trailExpenses, places: places, checkIns: checkIns, countries: 1)
    }

    private static func instant(_ date: String, _ time: String) -> Date {
        LocalClock.instant(date, time, zone)!
    }

    private static func generate(_ step: Step, date: String, fine: Bool, noise: inout Noise) -> [TrackPoint] {
        switch step {
        case .jump(let from, let to, let a, let b):
            return [TrackPoint(at: instant(date, from), latitude: a.0, longitude: a.1, accuracy: 30, source: .fine),
                    TrackPoint(at: instant(date, to), latitude: b.0, longitude: b.1, accuracy: 30, source: .fine)]
        case .stay(let from, let to, let latitude, let longitude):
            let start = instant(date, from), end = instant(date, to)
            let stamps = fine ? Array(stride(from: start, through: end, by: 6 * 60)) : [start, end]
            return stamps.enumerated().map { index, at in
                TrackPoint(at: at, latitude: latitude + noise.next(0.00018), longitude: longitude + noise.next(0.00018),
                           accuracy: fine ? 15 : 90, source: index == 0 ? .visit : fine ? .fine : .coarse)
            }
        case .move(let from, let to, let path):
            let spacing = fine ? 70.0 : 500.0
            let legs = zip(path, path.dropFirst()).map { a, b in (a, b, meters(a, b)) }
            let total = legs.reduce(0) { $0 + $1.2 }
            let start = instant(date, from), duration = instant(date, to).timeIntervalSince(start)
            var points: [TrackPoint] = []
            var walked = 0.0
            for (a, b, length) in legs {
                let count = max(1, Int(length / spacing))
                for index in 0..<count {
                    let t = Double(index) / Double(count)
                    let at = start.addingTimeInterval(duration * (walked + length * t) / max(total, 1))
                    let jitter = fine ? 0.00004 : 0.0004
                    points.append(TrackPoint(at: at, latitude: a.0 + (b.0 - a.0) * t + noise.next(jitter), longitude: a.1 + (b.1 - a.1) * t + noise.next(jitter),
                                             accuracy: fine ? 12 + abs(noise.next(10)) : 80 + abs(noise.next(60)), source: fine ? .fine : .coarse))
                }
                walked += length
            }
            if let last = path.last {
                points.append(TrackPoint(at: instant(date, to), latitude: last.0, longitude: last.1, accuracy: fine ? 12 : 90, source: fine ? .fine : .coarse))
            }
            return points
        }
    }

    private static func meters(_ a: (Double, Double), _ b: (Double, Double)) -> Double {
        let date = Date(timeIntervalSince1970: 0)
        return TrailRecap.meters(TrackPoint(at: date, latitude: a.0, longitude: a.1, accuracy: 0, source: .fine),
                                 TrackPoint(at: date, latitude: b.0, longitude: b.1, accuracy: 0, source: .fine))
    }
}
