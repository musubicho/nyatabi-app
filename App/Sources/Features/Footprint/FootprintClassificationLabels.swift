import Foundation
import LedgerDomain
import SwiftUI

extension FootprintScene {
    var title: String {
        switch self {
        case .everyday: String(localized: "Everyday")
        case .trip: String(localized: "Trip")
        case .uncertain: String(localized: "Not Yet Determined")
        }
    }
}

extension FootprintRole {
    var title: String {
        switch self {
        case .residence: String(localized: "place.kind.home", defaultValue: "Home")
        case .routine: String(localized: "Regular Place")
        case .temporary: String(localized: "Short Stay")
        case .visit: String(localized: "Short Visit")
        case .transit: String(localized: "Passing Through")
        case .uncertain: String(localized: "Not Yet Determined")
        }
    }
}

extension FootprintContext {
    var title: String {
        switch self {
        case .trip: String(localized: "A Trip or Business Trip")
        case .complete: String(localized: "Daily Activities and Trips")
        case .uncertain: String(localized: "Partial Records or Not Sure")
        }
    }
}

extension FootprintEvidence {
    var title: String {
        switch self {
        case .repeated: String(localized: "Repeated visits across several weeks")
        case .overnight: String(localized: "Repeated overnight stays across several weeks")
        case .nearby: String(localized: "Near regular activity during this period")
        case .away: String(localized: "An extended stay away from regular activity")
        case .extended: String(localized: "An extended or overnight stay")
        case .stopped: String(localized: "Recorded evidence of a stop")
        case .moving: String(localized: "Recorded movement through this area")
        case .insufficient: String(localized: "Not enough evidence to classify")
        case .declared: String(localized: "This record was identified as a trip")
        case .ledger: String(localized: "Within an existing trip's dates")
        case .manual: String(localized: "Your correction")
        case .conflict: String(localized: "Corrections conflict; adjust their dates or location")
        case .presence: String(localized: "Repeated activity in this area across several weeks")
        case .connection: String(localized: "Movement between classified activities")
        case .excursion: String(localized: "Activity away from a regular area, followed by a return")
        case .home: String(localized: "Your home during these dates")
        }
    }
}

extension FootprintScene {
    var dayTitle: String {
        switch self {
        case .everyday: String(localized: "Everyday")
        case .trip: String(localized: "Trip")
        case .uncertain: String(localized: "Not determined")
        }
    }

    var symbol: String {
        switch self {
        case .everyday: "figure.walk"
        case .trip: "airplane"
        case .uncertain: "info.circle"
        }
    }

    var tint: Color {
        switch self {
        case .everyday: .kin
        case .trip: .accentColor
        case .uncertain: .secondary
        }
    }
}

extension FootprintPreset {
    var title: String {
        switch self {
        case .home: String(localized: "place.kind.home", defaultValue: "Home")
        case .regularPlace: String(localized: "Regular Place")
        case .trip: String(localized: "Trip")
        case .passingThrough: String(localized: "Passing Through")
        }
    }

    static var automaticTitle: String { String(localized: "Let \(Brand.name) Decide") }
}

extension FootprintCorrection {
    var presetTitle: String {
        FootprintPreset(self)?.title ?? [scene?.title, role?.title].compactMap(\.self).joined(separator: " · ")
    }
}
