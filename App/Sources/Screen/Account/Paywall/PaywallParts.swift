import Foundation

enum PaywallPage: Hashable, Identifiable {
    case pro, points

    var id: Self { self }

    func crossSell(lobeHub: Bool) -> PaywallPage? {
        switch self {
        case .pro: lobeHub ? nil : .points
        case .points: .pro
        }
    }
}

enum ProPlan: Hashable, CaseIterable {
    case yearly, monthly, weekly, local, lifetime

    var isBuyout: Bool { self == .local || self == .lifetime }

    static func offered(subscribed: Bool, lifetime: Bool) -> [ProPlan] {
        allCases.filter { $0 == .lifetime || $0 == .local ? !lifetime : !subscribed }
    }

    var productId: String {
        switch self {
        case .yearly: BillingModel.yearlyProductId
        case .monthly: BillingModel.monthlyProductId
        case .weekly: BillingModel.weeklyProductId
        case .local: BillingModel.localProductId
        case .lifetime: BillingModel.lifetimeProductId
        }
    }
}

enum PointPack: Hashable, CaseIterable {
    case small, large

    var productId: String { self == .small ? BillingModel.smallPackProductId : BillingModel.largePackProductId }
    var points: Int { self == .small ? 500 : 1500 }
}

enum PaywallContext: Equatable {
    case settings(PaywallPage)
    case pointsQuota(subscribed: Bool, resetsAt: Date?)
    case ledgerLimit
    case export
    case trackExport
    case trailStyle
    case recapWatermark
    case backup
    case placeSearch
    case widgets
    case shareCard
    case mapStyle

    var page: PaywallPage {
        switch self {
        case .settings(let page): page
        case .pointsQuota: .points
        case .ledgerLimit, .export, .trackExport, .trailStyle, .recapWatermark, .backup, .placeSearch, .widgets, .shareCard, .mapStyle: .pro
        }
    }

    func unlocks(_ bought: PaywallPage) -> Bool { bought == page || bought == .pro }
}

enum PaywallLinks {
    static var terms: URL { url("terms", language: Bundle.main.preferredLocalizations.first ?? "en") }
    static var privacy: URL { url("privacy", language: Bundle.main.preferredLocalizations.first ?? "en") }

    static func url(_ page: String, language: String) -> URL {
        let prefix = language == "zh-Hans" ? "zh-Hans/" : language.hasPrefix("ja") ? "ja/" : ""
        guard let url = URL(string: "https://nyatabi.app/\(prefix)\(page)") else { preconditionFailure("invalid paywall page \(page)") }
        return url
    }
}

struct PaywallNotice: Equatable {
    var text: String
    var isError: Bool
    var blocksBuying = false
}

extension PaywallContext {
    var content: (symbol: String, title: String, detail: String)? {
        switch self {
        case .settings:
            return nil
        case .pointsQuota(let subscribed, let resetsAt):
            guard subscribed, let resetsAt else {
                return ("sparkles", String(localized: "Not enough AI points"),
                        String(localized: "Buy points to keep using AI now, or subscribe for recurring AI points. Anything you saved stays, and you can still record by hand."))
            }
            return ("sparkles", String(localized: "Your subscription AI points are used up"),
                    String(localized: "They refill on \(resetsAt.formatted(.dateTime.month().day())). Buy points to keep using AI now."))
        case .ledgerLimit:
            return ("book.closed", String(localized: "Ledger limit reached"),
                    String(localized: "The free plan allows 2 active ledgers you created. Upgrade to Pro to make room for the next trip."))
        case .export:
            return ("tablecells", String(localized: "Excel export needs Pro"), String(localized: "Export a ledger as a spreadsheet when the trip ends."))
        case .trackExport:
            return ("point.bottomleft.forward.to.point.topright.scurvepath", String(localized: "Track export needs Pro"),
                    String(localized: "Save this trip's route as GPX or CSV for maps and fitness apps."))
        case .trailStyle:
            return ("scribble.variable", String(localized: "More replay styles come with Pro"),
                    String(localized: "Time gradient, glow, comet trail and a camera that rides along."))
        case .recapWatermark:
            return ("film", String(localized: "Pro removes the recap watermark"),
                    String(localized: "Recap videos you make leave out the mascot badge."))
        case .backup:
            return ("icloud.and.arrow.up", String(localized: "iCloud Backup needs Pro"), String(localized: "Back up this iPhone and restore on a new one"))
        case .placeSearch:
            return ("mappin", String(localized: "Strict place filters need a subscription"),
                    String(localized: "A Pro subscription includes advanced online place filters. Filtered searches use AI points from your balance."))
        case .widgets:
            return ("house", String(localized: "Widgets need Pro"),
                    String(localized: "See today's spending and your next stop on the Home Screen and Lock Screen."))
        case .shareCard:
            return ("map", String(localized: "More share card maps come with Pro"),
                    String(localized: "Contours, dots and regions, and cards without the “Made with \(Brand.name)” line."))
        case .mapStyle:
            return ("map", String(localized: "More map styles come with Pro"),
                    String(localized: "See your footprint over contours, dots or regions."))
        }
    }
}
