import LedgerDomain

enum PlanStyle {
    static func label(for kind: PlanKind) -> String {
        switch kind {
        case .flight: String(localized: "Flight")
        case .train: String(localized: "Train")
        case .bus: String(localized: "Bus")
        case .lodging: String(localized: "Lodging")
        case .meal: String(localized: "Meal")
        case .sight: String(localized: "Sightseeing")
        case .other: String(localized: "Other")
        }
    }

    static func symbol(for kind: PlanKind) -> String {
        switch kind {
        case .flight: "airplane"
        case .train: "tram.fill"
        case .bus: "bus.fill"
        case .lodging: "bed.double.fill"
        case .meal: "fork.knife"
        case .sight: "building.columns.fill"
        case .other: "mappin"
        }
    }

}
