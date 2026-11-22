#if DEBUG
import LedgerDomain
import UIKit

@MainActor
enum DebugTodayFootprint {
    private static let home = GeoPoint(latitude: 35.0036, longitude: 135.7681)

    static func open(_ id: String, from debug: UIViewController) -> Bool {
        guard id == "open-today-map" || id.hasPrefix("open-today-map:") || id.hasPrefix("open-home-footprint:") else { return false }
        try? FootprintRecorder.shared.debugSeed(walk(now: Date()))
        guard let navigation = debug.navigationController else { return true }
        if id.hasPrefix("open-home-footprint:") {
            if id.hasSuffix(":recording") { FootprintRecorder.shared.startOuting() }
            navigation.popToRootViewController(animated: false)
            return true
        }
        let map = FootprintBrowserViewController.day(LocalClock.string(Date(), in: .current))
        navigation.pushViewController(map, animated: false)
        Task {
            try? await Task.sleep(for: .seconds(3))
            let stay = map.dayTimeline.indices.last { map.dayTimeline[$0].kind == .stay }
            switch id.dropFirst("open-today-map".count) {
            case ":detail": if let stay { map.selectSegment(stay, toggles: false) }
            case ":replay":
                if let move = map.dayTimeline.indices.first(where: { map.dayTimeline[$0].kind == .move }) { map.selectSegment(move, toggles: false) }
                map.toggleReplay()
            default: break
            }
        }
        return true
    }

    static func walk(now: Date) -> [TrackPoint] {
        let start = max(Calendar.current.startOfDay(for: now).addingTimeInterval(60), now.addingTimeInterval(-4.5 * 3_600))
        let span = now.addingTimeInterval(-300).timeIntervalSince(start)
        guard span > 600 else { return [] }
        var points: [TrackPoint] = []
        func add(_ fraction: Double, _ point: GeoPoint, _ source: TrackSource) {
            points.append(TrackPoint(at: start.addingTimeInterval(span * fraction), latitude: point.latitude, longitude: point.longitude,
                                     accuracy: source == .coarse ? 300 : 8, source: source))
        }
        for step in 0..<12 { add(Double(step) / 12 * 0.3, jitter(home, step), .coarse) }
        let cafe = GeoPoint(latitude: 35.0094, longitude: 135.7745)
        let route = loop(from: home, to: cafe, bulge: 0.0025)
        for (index, point) in route.enumerated() { add(0.3 + Double(index) / Double(route.count) * 0.3, point, .fine) }
        for step in 0..<20 { add(0.6 + Double(step) / 20 * 0.22, jitter(cafe, step), .fine) }
        let back = loop(from: cafe, to: home, bulge: -0.002)
        for (index, point) in back.enumerated() { add(0.82 + Double(index) / Double(back.count) * 0.18, point, .fine) }
        return points
    }

    private static func loop(from: GeoPoint, to: GeoPoint, bulge: Double) -> [GeoPoint] {
        (0...80).map { index in
            let t = Double(index) / 80, arc = sin(t * .pi) * bulge
            return GeoPoint(latitude: from.latitude + (to.latitude - from.latitude) * t + arc,
                            longitude: from.longitude + (to.longitude - from.longitude) * t - arc * 0.6 + sin(t * 9) * 0.0002)
        }
    }

    private static func jitter(_ point: GeoPoint, _ step: Int) -> GeoPoint {
        GeoPoint(latitude: point.latitude + sin(Double(step) * 1.7) * 0.00004, longitude: point.longitude + cos(Double(step) * 2.3) * 0.00004)
    }
}
#endif
