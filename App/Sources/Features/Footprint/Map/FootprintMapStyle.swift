import Foundation

enum FootprintMapStyle: String, CaseIterable, Identifiable, Sendable {
    case coastline, standard, contours, dots, regions

    static let storageKey = "footprint.map.style"

    var id: String { rawValue }
    var isPro: Bool { self == .contours || self == .dots || self == .regions }
    var drawsTiles: Bool { self != .standard }

    var title: String {
        switch self {
        case .coastline: String(localized: "Coastline")
        case .standard: String(localized: "Standard")
        case .contours: String(localized: "Contours")
        case .dots: String(localized: "Dots")
        case .regions: String(localized: "Regions")
        }
    }

    var symbol: String {
        switch self {
        case .coastline: "water.waves"
        case .standard: "map"
        case .contours: "mountain.2"
        case .dots: "circle.grid.3x3"
        case .regions: "square.split.2x2"
        }
    }

    var alphaStops: [(zoom: Double, alpha: Double)] { [(10, 1), (12, 0.6), (14, 0.6), (16, 0)] }
    var shownAlpha: Double { 0.6 }
    var maximumZoom: Int { 16 }

    static var stored: FootprintMapStyle {
        get { UserDefaults.standard.string(forKey: storageKey).flatMap(FootprintMapStyle.init) ?? .coastline }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    func available(pro: Bool) -> FootprintMapStyle { isPro && !pro ? .coastline : self }
}
