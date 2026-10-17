import Foundation

public enum FootprintPreset: String, CaseIterable, Sendable {
    case home, regularPlace, trip, passingThrough

    public var scene: FootprintScene? {
        switch self {
        case .home, .regularPlace: .everyday
        case .trip: .trip
        case .passingThrough: nil
        }
    }

    public var role: FootprintRole? {
        switch self {
        case .home: .residence
        case .regularPlace: .routine
        case .trip: .temporary
        case .passingThrough: .transit
        }
    }

    public init?(_ correction: FootprintCorrection) {
        guard let preset = Self.allCases.first(where: { $0.scene == correction.scene && $0.role == correction.role }) else { return nil }
        self = preset
    }
}
