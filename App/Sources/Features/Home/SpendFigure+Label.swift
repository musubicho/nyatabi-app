import LedgerDomain

extension SpendFigure.Period {
    var label: String {
        switch self {
        case .trip: String(localized: "Whole trip")
        case .month: String(localized: "This month")
        case .year: String(localized: "This year")
        case .all: String(localized: "All time")
        }
    }
}
